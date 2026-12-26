import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluvia/core/engine.dart';
import 'package:bluvia/core/models.dart';
import 'package:bluvia/core/store.dart';

/// Two or more phones in one room, without the phones.
class Air {
  final radios = <FakeRadio>[];
  int nextPayload = 1;

  /// Cuts a file transfer half way through, once.
  bool cutNextFile = false;
}

class FakeRadio extends PeerRadio {
  FakeRadio(this.air, this.ep);
  final Air air;
  final String ep;
  String? name;
  final linked = <String, FakeRadio>{};
  Future<void> _wire = Future.value();

  bool looking = false;

  @override
  Future<void> start(String n) async {
    name = n;
    if (!air.radios.contains(this)) air.radios.add(this);
    for (final r in air.radios) {
      if (r != this && r.looking) r.events.found(ep, n);
    }
  }

  @override
  Future<void> look(bool on) async {
    looking = on;
    if (!on) return;
    if (!air.radios.contains(this)) air.radios.add(this);
    for (final r in air.radios.toList()) {
      if (r != this && r.name != null) events.found(r.ep, r.name!);
    }
  }

  @override
  Future<void> stop() async {
    for (final e in linked.keys.toList()) {
      await disconnect(e);
    }
    air.radios.remove(this);
    name = null;
    looking = false;
    for (final r in air.radios) {
      r.events.lost(ep);
    }
  }

  @override
  Future<void> connect(String other) async {
    await Future.delayed(const Duration(milliseconds: 5));
    final r = air.radios.where((r) => r.ep == other).firstOrNull;
    if (r == null || name == null) throw StateError('gone');
    if (linked.containsKey(other)) return;
    linked[other] = r;
    r.linked[ep] = this;
    events.linkUp(other);
    r.events.linkUp(ep);
  }

  @override
  Future<void> disconnect(String other) async {
    final r = linked.remove(other);
    events.linkDown(other);
    if (r?.linked.remove(ep) != null) r!.events.linkDown(ep);
  }

  @override
  Future<void> send(String to, Uint8List data, {bool droppable = false}) {
    final r = linked[to];
    return _wire = _wire.then((_) async {
      await Future.delayed(Duration.zero);
      if (r != null && linked[to] == r) r.events.received(ep, data);
    });
  }

  @override
  Future<int> sendFile(String to, String path) async {
    final f = File(path);
    if (!f.existsSync()) throw const FileSystemException('missing');
    final id = air.nextPayload++, r = linked[to]!, total = f.lengthSync();
    final cut = air.cutNextFile;
    air.cutNextFile = false;
    unawaited(() async {
      await Future.delayed(const Duration(milliseconds: 5));
      r.events.incomingFile(ep, id, path);
      for (var i = 1; i <= 4; i++) {
        await Future.delayed(const Duration(milliseconds: 3));
        if (cut && i == 2) return disconnect(to);
        if (linked[to] != r) return;
        final s = i == 4 ? Transfer.done : Transfer.running;
        r.events.transfer(ep, id, s, total * i ~/ 4, total);
        events.transfer(to, id, s, total * i ~/ 4, total);
      }
    }());
    return id;
  }

  Uint8List? sosData;

  @override
  Future<bool> beacon(Uint8List? data) async {
    sosData = data;
    return true;
  }

  @override
  Future<void> cancel(int payload) async {}

  @override
  Future<bool> saveIncoming(String uri, String dest) async {
    File(uri).copySync(dest);
    return true;
  }
}

class Phone {
  Phone(this.air, this.ep, String name, this.dir) {
    boot();
    if (name.isNotEmpty) e.claimName(name);
  }
  final Air air;
  final String ep;
  final Directory dir;
  late Engine e;
  final calls = <CallState?>[];
  final heard = <int>[];
  final alerts = <Msg>[];

  void boot() {
    e = Engine(Store(dir), FakeRadio(air, ep));
    e.onCall = (c) => calls.add(c?.state);
    e.onSpeech = (b) => heard.addAll(b);
    e.onMessage = (_, m) => alerts.add(m);
  }

  Future<void> reboot() async {
    await e.stop();
    e.dispose();
    boot();
    await e.start();
  }
}
