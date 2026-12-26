import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluvia/core/engine.dart';
import 'package:bluvia/core/models.dart';
import 'package:bluvia/core/store.dart';
import 'package:bluvia/services/far_radio.dart';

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

  @override
  Future<void> cancel(int payload) async {}

  @override
  Future<bool> saveIncoming(String uri, String dest) async {
    File(uri).copySync(dest);
    return true;
  }
}

/// The long range radio of several phones, without the phones.
class FarAir {
  final links = <FakeFarLink>[];
}

class FakeFarLink extends FarLink {
  FakeFarLink(this.air, this.address);
  final FarAir air;
  final String address;
  Uint8List? shown;
  bool looking = false;
  final linked = <String>{};
  Future<void> _wire = Future.value();

  void _tell(String what, String ep, [Uint8List? data]) =>
      onEvent({'method': 'long.$what', 'ep': ep, 'data': data});

  FakeFarLink? _at(String ep) =>
      air.links.where((l) => l.address == ep).firstOrNull;

  @override
  Future<bool> call(String what, [Map<String, dynamic>? args]) async {
    final ep = args?['ep'] as String?;
    if (!air.links.contains(this)) air.links.add(this);
    switch (what) {
      case 'start':
        shown = args!['data'];
        for (final l in air.links) {
          if (l != this && l.looking) l._tell('found', address, shown);
        }
      case 'look':
        looking = args!['on'];
        for (final l in air.links.toList()) {
          if (looking && l != this && l.shown != null) {
            _tell('found', l.address, l.shown);
          }
        }
      case 'connect':
        final o = _at(ep!);
        if (o == null) return false;
        linked.add(ep);
        o.linked.add(address);
        Timer.run(() {
          _tell('up', ep);
          o._tell('up', address);
        });
      case 'disconnect':
        if (linked.remove(ep)) {
          _at(ep!)?.linked.remove(address);
          _at(ep)?._tell('down', address);
        }
      case 'stop':
        air.links.remove(this);
        shown = null;
        looking = false;
        for (final l in air.links) {
          if (l.linked.remove(address)) l._tell('down', address);
          l._tell('lost', address);
        }
        linked.clear();
      case 'send':
        final Uint8List data = args!['bytes'];
        final sent = _wire.then((_) => Future<void>.delayed(Duration.zero));
        _wire = sent;
        await sent;
        if (!linked.contains(ep)) return false;
        _at(ep!)?._tell('data', address, data);
    }
    return true;
  }
}

class Phone {
  Phone(this.air, this.ep, String name, this.dir, {this.farAir}) {
    boot();
    if (name.isNotEmpty) e.claimName(name);
  }
  final Air air;
  final FarAir? farAir;
  final String ep;
  final Directory dir;
  late Engine e;
  final calls = <CallState?>[];
  final heard = <int>[];
  final alerts = <Msg>[];

  void boot() {
    final near = FakeRadio(air, ep), f = farAir;
    e = Engine(
      Store(dir),
      f == null ? near : BothRadios(near, FarRadio(FakeFarLink(f, ep))),
    );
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
