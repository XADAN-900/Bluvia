import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/engine.dart';

/// The phone's side of the long range link; tests put a fake one here.
abstract class FarLink {
  late void Function(Map<dynamic, dynamic> event) onEvent;
  Future<bool> call(String what, [Map<String, dynamic>? args]);
}

/// Bluetooth 5's long range mode at full power. Slower than the usual link,
/// but it reaches on where that one has given up. Phones without it are
/// simply not seen here.
class FarRadio extends PeerRadio {
  FarRadio(this._link) {
    _link.onEvent = _onEvent;
  }
  final FarLink _link;

  static const _begin = 0x42, _part = 0x46, _chunk = 1800;
  static const _biggest = 0x7fffffff;
  final _waiting = <String, int>{};
  final _up = <String>{};
  final _receiving = <String, _Receiving>{};
  final _cancelled = <int>{};
  static int _next = -1; // Nearby's own payload numbers are never negative

  String _mark(Object? address) => '${PeerRadio.farMark}$address';
  String _address(String ep) => ep.substring(PeerRadio.farMark.length);

  @override
  Future<void> start(String name) async {
    final cut = name.indexOf('|');
    final id = name.substring(0, cut);
    await _link.call('start', {
      'data': Uint8List.fromList([
        for (var i = 0; i < 24; i += 2)
          int.parse(id.substring(i, i + 2), radix: 16),
        ...utf8.encode(name.substring(cut + 1)),
      ]),
    });
  }

  @override
  Future<void> look(bool on) => _link.call('look', {'on': on});

  @override
  Future<void> stop() async {
    await _link.call('stop');
    for (final ep in _up.toList()) {
      _gone(ep);
    }
  }

  @override
  Future<void> connect(String ep) async {
    if (!await _link.call('connect', {'ep': _address(ep)})) {
      throw StateError('not reachable');
    }
  }

  @override
  Future<void> disconnect(String ep) async {
    _forget(ep);
    await _link.call('disconnect', {'ep': _address(ep)});
  }

  void _forget(String ep) {
    _up.remove(ep);
    _waiting.remove(ep);
    _receiving.remove(ep)?.drop();
  }

  void _gone(String ep) {
    _forget(ep);
    events.linkDown(ep);
  }

  void _onEvent(Map<dynamic, dynamic> e) {
    final ep = _mark(e['ep']);
    switch (e['method']) {
      case 'long.found':
        final d = e['data'] as Uint8List;
        if (d.length < 12) return;
        final id = [
          for (final b in d.take(12)) b.toRadixString(16).padLeft(2, '0'),
        ].join();
        final name = utf8.decode(d.sublist(12), allowMalformed: true);
        events.found(ep, '$id|$name');
      case 'long.lost':
        events.lost(ep);
      case 'long.up':
        _up.add(ep);
        events.linkUp(ep);
      case 'long.down':
        _up.contains(ep) ? _gone(ep) : events.connectFailed(ep);
      case 'long.data':
        _onData(ep, e['data'] as Uint8List);
    }
  }

  Future<bool> _send(String ep, Uint8List data) async {
    if (!_up.contains(ep)) return false;
    _waiting[ep] = (_waiting[ep] ?? 0) + 1;
    final ok = await _link.call('send', {'ep': _address(ep), 'bytes': data});
    final left = _waiting[ep];
    if (left != null && left > 0) _waiting[ep] = left - 1;
    return ok;
  }

  @override
  Future<void> send(String ep, Uint8List data, {bool droppable = false}) async {
    // Late speech is worse than missing speech.
    if (droppable && (_waiting[ep] ?? 0) > 2) return;
    await _send(ep, data);
  }

  // ---- files: numbered pieces, with room for messages in between ----

  @override
  Future<int> sendFile(String ep, String path) async {
    final file = await File(path).open();
    final id = _next--, total = await file.length();
    unawaited(_stream(ep, file, id, total));
    return id;
  }

  Future<void> _stream(
    String ep,
    RandomAccessFile file,
    int id,
    int total,
  ) async {
    var done = 0, ok = true;
    try {
      ok = await _send(
        ep,
        _head(_begin, id, 4)..buffer.asByteData().setUint32(5, total),
      );
      while (ok && done < total) {
        if (_cancelled.remove(id)) {
          ok = false;
          break;
        }
        if (events.call != null) {
          // A conversation needs the whole link.
          await Future<void>.delayed(const Duration(milliseconds: 500));
          ok = _up.contains(ep);
          continue;
        }
        final piece = await file.read(_chunk);
        if (piece.isEmpty) break;
        ok = await _send(ep, _head(_part, id, piece.length)..setAll(5, piece));
        done += piece.length;
        if (ok) events.transfer(ep, id, Transfer.running, done, total);
      }
    } on FileSystemException {
      ok = false;
    } finally {
      await file.close();
    }
    events.transfer(
      ep,
      id,
      ok && done == total ? Transfer.done : Transfer.failed,
      done,
      total,
    );
  }

  static Uint8List _head(int kind, int id, int room) => Uint8List(5 + room)
    ..[0] = kind
    ..buffer.asByteData().setInt32(1, id);

  @override
  Future<void> cancel(int payload) async => _cancelled.add(payload);

  void _onData(String ep, Uint8List data) {
    if (data.isEmpty) return;
    if (data[0] != _begin && data[0] != _part) {
      return events.received(ep, data);
    }
    if (data.length < 5) return;
    final head = ByteData.sublistView(data);
    // The sender counts too, so its number is made ours before use.
    final theirs = head.getInt32(1);
    if (data[0] == _begin) {
      if (data.length != 9) return;
      final total = head.getUint32(5);
      if (total > _biggest) return;
      _receiving.remove(ep)?.drop();
      final path = events.store.mediaPath('in_${Engine.newId()}');
      final r = _receiving[ep] = _Receiving(theirs, total, path);
      events.incomingFile(ep, theirs, path);
      if (total == 0) _finish(ep, r);
      return;
    }
    final r = _receiving[ep];
    if (r == null || r.id != theirs) return;
    r.add(Uint8List.sublistView(data, 5));
    if (r.done > r.total) {
      _receiving.remove(ep)?.drop();
      events.transfer(ep, theirs, Transfer.failed, 0, 0);
    } else if (r.done == r.total) {
      _finish(ep, r);
    } else {
      events.transfer(ep, theirs, Transfer.running, r.done, r.total);
    }
  }

  void _finish(String ep, _Receiving r) {
    _receiving.remove(ep);
    r.close();
    events.transfer(ep, r.id, Transfer.done, r.total, r.total);
  }

  @override
  Future<bool> saveIncoming(String uri, String dest) async {
    try {
      await File(uri).rename(dest);
      return true;
    } on FileSystemException {
      return false;
    }
  }
}

class _Receiving {
  _Receiving(this.id, this.total, this.path)
    : _file = File(path).openSync(mode: FileMode.write);
  final int id, total;
  final String path;
  final RandomAccessFile _file;
  int done = 0;

  void add(Uint8List piece) {
    _file.writeFromSync(piece);
    done += piece.length;
  }

  void close() => _file.closeSync();

  void drop() {
    close();
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
  }
}

/// The usual radio and the far one side by side; the engine sees one.
class BothRadios extends PeerRadio {
  BothRadios(this.near, this.far);
  final PeerRadio near, far;

  @override
  set events(Engine e) {
    super.events = e;
    near.events = e;
    far.events = e;
  }

  PeerRadio _of(String ep) => PeerRadio.isFar(ep) ? far : near;

  @override
  Future<void> start(String name) async {
    await near.start(name);
    await far.start(name);
  }

  @override
  Future<void> look(bool on) async {
    await near.look(on);
    await far.look(on);
  }

  @override
  Future<void> stop() async {
    await near.stop();
    await far.stop();
  }

  @override
  Future<void> connect(String ep) => _of(ep).connect(ep);
  @override
  Future<void> disconnect(String ep) => _of(ep).disconnect(ep);
  @override
  Future<void> send(String ep, Uint8List data, {bool droppable = false}) =>
      _of(ep).send(ep, data, droppable: droppable);
  @override
  Future<int> sendFile(String ep, String path) => _of(ep).sendFile(ep, path);
  @override
  Future<void> cancel(int payload) =>
      payload < 0 ? far.cancel(payload) : near.cancel(payload);

  /// Files from the far radio are already ours; the others have an address.
  @override
  Future<bool> saveIncoming(String uri, String dest) =>
      (uri.startsWith('/') ? far : near).saveIncoming(uri, dest);
}
