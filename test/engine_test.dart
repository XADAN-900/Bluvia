import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:bluvia/core/adpcm.dart';
import 'package:bluvia/core/engine.dart';
import 'package:bluvia/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sim.dart';

Future<void> settle([int ms = 400]) =>
    Future.delayed(Duration(milliseconds: ms));

void main() {
  late Directory root;
  late Air air;
  late Phone a, b;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('bluvia');
    air = Air();
    a = Phone(air, 'A', 'Ada', Directory('${root.path}/a'));
    b = Phone(air, 'B', 'Bora', Directory('${root.path}/b'));
    await a.e.start();
    await b.e.start();
    await a.e.setScanning(true);
    await b.e.setScanning(true);
  });

  test(
    'nobody is looked for until the scan is started, and stop stops it',
    () async {
      final c = Phone(air, 'C', 'Cem', Directory('${root.path}/c'));
      await c.e.start();
      await settle();
      expect(c.e.people, isEmpty);
      await c.e.setScanning(true);
      expect(c.e.people.length, 2);
      await c.e.setScanning(false);
      final d = Phone(air, 'D', 'Duru', Directory('${root.path}/d'));
      await d.e.start();
      await settle();
      expect(c.e.people.length, 2);
      expect(a.e.people.length, 3);
      c.e.dispose();
      d.e.dispose();
    },
  );

  test(
    'a scan that meets nobody stops by itself, one that does goes on',
    () async {
      final alone = Phone(Air(), 'C', 'Cem', Directory('${root.path}/c'));
      alone.e.scanLimit = const Duration(milliseconds: 200);
      await alone.e.start();
      await alone.e.setScanning(true);
      expect(alone.e.nobodyFound, false);
      await settle();
      expect(alone.e.scanning, false);
      expect(alone.e.nobodyFound, true);
      await alone.e.setScanning(true);
      expect(alone.e.nobodyFound, false);
      await alone.e.setScanning(false);
      await settle();
      expect(alone.e.nobodyFound, false);
      alone.e.dispose();
      a.e.scanLimit = const Duration(milliseconds: 200);
      await a.e.setScanning(true);
      await settle();
      expect(a.e.scanning, true);
      expect(a.e.people.length, 1);
    },
  );

  test('opening a chat finds that person again without a scan', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.sendText(b.e.id, 'one');
    await settle();
    await a.reboot();
    await b.reboot();
    a.e.sendText(b.e.id, 'two');
    await settle();
    expect(a.e.isConnected(b.e.id), false);
    a.e.open(b.e.id, 'Bora');
    await settle();
    expect(a.e.scanning, false);
    expect(b.e.messages(a.e.id).last.text, 'two');
  });
  tearDown(() async {
    await a.e.stop();
    await b.e.stop();
    await settle(60);
    a.e.dispose();
    b.e.dispose();
    root.deleteSync(recursive: true);
  });

  test(
    'strangers see each other but do not connect until someone taps',
    () async {
      await settle();
      expect(a.e.people.single.name, 'Bora');
      expect(b.e.people.single.name, 'Ada');
      expect(a.e.isConnected(b.e.id), false);
    },
  );

  test('text goes through, both ways, with ticks', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.sendText(b.e.id, 'Merhaba 👋 שלום');
    await settle();
    expect(b.e.messages(a.e.id).single.text, 'Merhaba 👋 שלום');
    expect(b.e.peers[a.e.id]!.unread, 1);
    expect(b.alerts.length, 1);
    expect(a.e.messages(b.e.id).single.tick, Tick.delivered);
    b.e.open(a.e.id, 'Ada');
    await settle();
    expect(a.e.messages(b.e.id).single.tick, Tick.read);
    expect(b.e.peers[a.e.id]!.unread, 0);
  });

  test('messages written out of range arrive once, after a restart', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.sendText(b.e.id, 'one');
    await settle();
    await b.e.stop();
    a.e.sendText(b.e.id, 'two');
    expect(a.e.messages(b.e.id).last.tick, Tick.waiting);
    await a.reboot();
    await b.reboot();
    a.e.open(b.e.id, 'Bora');
    await settle();
    expect(b.e.messages(a.e.id).map((m) => m.text), ['one', 'two']);
    expect(a.e.messages(b.e.id).last.tick, Tick.delivered);
  });

  test('files arrive intact, also when the link drops half way', () async {
    final src = File('${root.path}/pic.jpg')
      ..writeAsBytesSync(List.generate(200000, (i) => i * 7 & 255));
    a.e.open(b.e.id, 'Bora');
    await settle();
    air.cutNextFile = true;
    a.e.sendFile(b.e.id, src.path, '../../evil/pic.jpg', Kind.photo);
    a.e.sendFile(b.e.id, src.path, 'second.pdf', Kind.file);
    a.e.sendText(b.e.id, 'after');
    await settle(200);
    a.e.open(b.e.id, 'Bora');
    await settle(400);
    final got = b.e.messages(a.e.id);
    expect(got.length, 3);
    final files = got.where((m) => m.isFile).toList();
    expect(files.length, 2);
    for (final f in files) {
      expect(File(f.path).readAsBytesSync(), src.readAsBytesSync());
      expect(File(f.path).parent.path, '${root.path}/b/media');
    }
    expect(a.e.messages(b.e.id).every((m) => m.tick == Tick.delivered), true);
    expect(a.e.progress, isEmpty);
    expect(b.e.progress, isEmpty);
  });

  test('a missing file does not block the queue', () async {
    final src = File('${root.path}/x.bin')..writeAsBytesSync([1, 2, 3]);
    final gone = File('${root.path}/gone.bin')..writeAsBytesSync([1]);
    await b.e.stop();
    a.e.open(b.e.id, 'Bora');
    a.e.sendFile(b.e.id, gone.path, 'gone.bin', Kind.file);
    a.e.sendFile(b.e.id, src.path, 'x.bin', Kind.file);
    gone.deleteSync();
    await b.e.start();
    a.e.open(b.e.id, 'Bora');
    await settle(300);
    expect(b.e.messages(a.e.id).last.path, isNotEmpty);
  });

  test('call: ring, talk, hang up, log', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    expect(a.e.startCall(b.e.id), true);
    await settle(50);
    expect(b.e.call!.state, CallState.incoming);
    b.e.acceptCall();
    await settle(50);
    expect(a.e.call!.state, CallState.active);
    a.e.sendSpeech(Uint8List.fromList([1, 2, 3]));
    await settle(50);
    expect(b.heard, [1, 2, 3]);
    b.e.endCall();
    await settle(50);
    expect(a.e.call, null);
    expect(a.e.messages(b.e.id).single.kind, Kind.call);
    expect(b.e.messages(a.e.id).single.missed, false);
  });

  test(
    'call: cancelled is missed, crossed calls meet, lost link ends it',
    () async {
      a.e.open(b.e.id, 'Bora');
      await settle();
      a.e.startCall(b.e.id);
      await settle(50);
      a.e.endCall();
      await settle(50);
      expect(b.e.messages(a.e.id).single.missed, true);
      a.e.startCall(b.e.id);
      b.e.startCall(a.e.id);
      await settle(80);
      expect(a.e.call!.state, CallState.active);
      expect(b.e.call!.state, CallState.active);
      expect(a.e.call!.id, b.e.call!.id);
      await a.e.stop();
      await settle(50);
      expect(a.e.call, null);
      expect(b.e.call, null);
    },
  );

  test('a third phone calling meets a busy line', () async {
    final c = Phone(air, 'C', 'Cem', Directory('${root.path}/c'));
    await c.e.start();
    a.e.open(b.e.id, 'Bora');
    c.e.open(b.e.id, 'Bora');
    await settle();
    a.e.startCall(b.e.id);
    await settle(50);
    b.e.acceptCall();
    c.e.startCall(b.e.id);
    await settle(80);
    expect(c.e.call, null);
    expect(b.e.call!.peer, a.e.id);
    c.e.dispose();
  });

  test('someone pretending to be a known phone is turned away', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.sendText(b.e.id, 'hi');
    await settle();
    final bobsId = b.e.id;
    await b.e.stop();
    final dir = Directory('${root.path}/m')..createSync();
    File(
      '${dir.path}/state.json',
    ).writeAsStringSync('{"id":"$bobsId","name":"Bora","peers":[]}');
    final m = Phone(air, 'M', 'Bora', dir);
    await m.e.start();
    a.e.sendText(bobsId, 'secret');
    a.e.open(bobsId, 'Bora');
    await settle(300);
    expect(a.e.isConnected(bobsId), false);
    expect(m.e.messages(a.e.id), isEmpty);
    m.e.dispose();
  });

  test('a name is chosen once and nobody nearby can take it again', () async {
    final c = Phone(air, 'C', '', Directory('${root.path}/c'));
    await c.e.start();
    expect(c.e.claimName(' ADA '), false);
    expect(c.e.claimName('bora'), false);
    expect(c.e.claimName('Işıl'), true);
    expect(c.e.claimName('Other'), false);
    expect(c.e.name, 'Işıl');
    await c.reboot();
    expect(c.e.name, 'Işıl');
    expect(c.e.nameTaken('ışıl'), false);
    expect(a.e.nameTaken('IŞIL'), true);
    c.e.dispose();
  });

  test('two people who picked one name apart are told apart', () async {
    final far = Phone(Air(), 'C', 'Bora', Directory('${root.path}/c'));
    a.e.found('F', '${far.e.id}|Bora');
    final names = a.e.people.map((p) => a.e.nameOf(p.id)).toSet();
    expect(names.length, 2);
    expect(names.every((n) => n.startsWith('Bora #')), true);
    far.e.dispose();
  });

  test('a known person cannot come back under another name', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.sendText(b.e.id, 'hi');
    await settle();
    await b.e.stop();
    b.e.name = 'Ada';
    await b.e.start();
    a.e.open(b.e.id, 'Bora');
    await settle();
    expect(a.e.isConnected(b.e.id), true);
    expect(a.e.nameOf(b.e.id), 'Bora');
  });

  test('profile photos reach the other phone and follow changes', () async {
    Uint8List png(int seed, {int side = 224}) {
      final d = Uint8List.fromList(
        List.generate(90000, (i) => (i * seed + (i >> 5)) & 255),
      );
      d.setAll(0, [
        0x89,
        0x50,
        0x4e,
        0x47,
        13,
        10,
        26,
        10,
        0,
        0,
        0,
        13,
        0x49,
        0x48,
        0x44,
        0x52,
      ]);
      ByteData.sublistView(d)
        ..setUint32(16, side)
        ..setUint32(20, side);
      return d;
    }

    final one = png(3), two = png(7);
    a.e.setFace(one);
    a.e.open(b.e.id, 'Bora');
    await settle();
    expect(File(b.e.faceOf(a.e.id)!).readAsBytesSync(), one);
    final old = b.e.faceOf(a.e.id)!;
    a.e.setFace(two);
    await settle();
    expect(File(b.e.faceOf(a.e.id)!).readAsBytesSync(), two);
    expect(File(old).existsSync(), false);
    a.e.setFace(png(9, side: 60000));
    await settle();
    expect(File(b.e.faceOf(a.e.id)!).readAsBytesSync(), two);
  });

  test('clearing empties a chat but keeps it, deleting removes it', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.sendText(b.e.id, 'one');
    b.e.sendText(a.e.id, 'two');
    await settle();
    a.e.clearChat(b.e.id);
    expect(a.e.messages(b.e.id), isEmpty);
    expect(a.e.chats.length, 1);
    expect(b.e.messages(a.e.id).length, 2);
    a.e.sendText(b.e.id, 'three');
    await a.reboot();
    expect(a.e.messages(b.e.id).single.text, 'three');
    a.e.clearChat(b.e.id, remove: true);
    expect(a.e.chats, isEmpty);
  });

  test('clearing while a file is on its way is safe', () async {
    final src = File('${root.path}/a/media/x.bin')
      ..writeAsBytesSync(List.filled(5000, 1));
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.sendFile(b.e.id, src.path, 'x.bin', Kind.file);
    await settle(8);
    a.e.clearChat(b.e.id);
    b.e.clearChat(a.e.id);
    await settle();
    a.e.sendText(b.e.id, 'fine');
    await settle();
    expect(b.e.messages(a.e.id).last.text, 'fine');
    expect(src.existsSync(), false);
    expect(a.e.progress, isEmpty);
  });

  test('deleting for me and for everyone, also out of range', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.sendText(b.e.id, 'mine only');
    a.e.sendText(b.e.id, 'secret');
    a.e.sendText(b.e.id, 'late');
    await settle();
    final m = a.e.messages(b.e.id);
    a.e.deleteMessage(b.e.id, m[0]);
    a.e.deleteMessage(
      b.e.id,
      m.firstWhere((x) => x.text == 'secret'),
      forEveryone: true,
    );
    await settle();
    var got = b.e.messages(a.e.id);
    expect(got.length, 3);
    expect(got[0].text, 'mine only');
    expect(got[1].gone, true);
    expect(got[1].text, '');
    await b.e.stop();
    a.e.deleteMessage(b.e.id, a.e.messages(b.e.id).last, forEveryone: true);
    await a.reboot();
    await b.reboot();
    a.e.open(b.e.id, 'Bora');
    await settle();
    got = b.e.messages(a.e.id);
    expect(got[2].gone, true);
    expect(File('${root.path}/b/chats/${a.e.id}.log').existsSync(), true);
    expect(a.e.messages(b.e.id).length, 2);
    expect(a.e.messages(b.e.id).every((m) => m.tick != Tick.waiting), true);
  });

  test('a blocked person cannot reach me until unblocked', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.sendText(b.e.id, 'hi');
    await settle();
    b.e.setBlocked(a.e.id, true);
    await settle();
    expect(b.e.isConnected(a.e.id), false);
    a.e.sendText(b.e.id, 'still there?');
    a.e.open(b.e.id, 'Bora');
    await settle(800);
    expect(b.e.messages(a.e.id).length, 1);
    expect(b.e.people, isEmpty);
    await b.reboot();
    expect(b.e.isBlocked(a.e.id), true);
    b.e.setBlocked(a.e.id, false);
    b.e.open(a.e.id, 'Ada');
    await settle(800);
    expect(b.e.messages(a.e.id).last.text, 'still there?');
  });

  test('replies, forwarding, voice messages and typing', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    a.e.typing(b.e.id);
    await settle(100);
    expect(b.e.isTyping(a.e.id), true);
    a.e.sendText(b.e.id, 'question?');
    await settle();
    expect(b.e.isTyping(a.e.id), false);
    b.e.sendText(a.e.id, 'answer', replyTo: b.e.messages(a.e.id).last);
    await settle();
    final r = a.e.messages(b.e.id).last;
    expect(r.quote, 'question?');
    expect(r.quoteMine, true);
    expect(b.e.messages(a.e.id).last.quoteMine, false);
    final voice = File('${root.path}/a/media/v.m4a')
      ..writeAsBytesSync(List.filled(900, 7));
    a.e.sendFile(b.e.id, voice.path, 'v.m4a', Kind.voice, seconds: 12);
    await settle();
    final v = b.e.messages(a.e.id).last;
    expect(v.kind, Kind.voice);
    expect(v.seconds, 12);
    a.e.forward(a.e.messages(b.e.id).last, b.e.id);
    await settle();
    expect(b.e.messages(a.e.id).last.path != v.path, true);
    expect(File(b.e.messages(a.e.id).last.path).lengthSync(), 900);
  });

  test(
    'out of reach of the usual radio, everything still works far away',
    () async {
      final far = FarAir(), airA = Air(), airB = Air();
      final x = Phone(
        airA,
        'X',
        'Xan',
        Directory('${root.path}/x'),
        farAir: far,
      );
      final y = Phone(
        airB,
        'Y',
        'Yaz',
        Directory('${root.path}/y'),
        farAir: far,
      );
      await x.e.start();
      await y.e.start();
      await x.e.setScanning(true);
      expect(x.e.people.single.name, 'Yaz');
      x.e.open(y.e.id, 'Yaz');
      await settle();
      expect(x.e.isFar(y.e.id), true);
      x.e.sendText(y.e.id, 'can you hear me? çğş');
      final src = File('${root.path}/big.jpg')
        ..writeAsBytesSync(List.generate(60001, (i) => i * 11 & 255));
      x.e.sendFile(y.e.id, src.path, 'big.jpg', Kind.photo);
      x.e.sendText(y.e.id, 'between');
      await settle(900);
      final got = y.e.messages(x.e.id);
      expect(got.where((m) => m.kind == Kind.text).length, 2);
      final photo = got.firstWhere((m) => m.isFile);
      expect(File(photo.path).readAsBytesSync(), src.readAsBytesSync());
      expect(
        x.e.messages(y.e.id).every((m) => m.tick.index >= Tick.delivered.index),
        true,
      );
      expect(Directory('${root.path}/y/media').listSync().length, 1);
      x.e.startCall(y.e.id);
      await settle(60);
      y.e.acceptCall();
      await settle(60);
      x.e.sendSpeech(Uint8List.fromList([9, 8, 7]));
      await settle(60);
      expect(y.heard, [9, 8, 7]);
      y.e.endCall();
      await settle(60);
      expect(x.e.call, null);
      // Back in reach: the faster link takes over without losing anything.
      final closer = Phone(
        airA,
        'Y',
        '',
        Directory('${root.path}/y'),
        farAir: far,
      );
      await y.e.stop();
      await closer.e.start();
      await settle(900);
      await x.e.setScanning(true);
      await settle(900);
      expect(x.e.isConnected(y.e.id), true);
      expect(x.e.isFar(y.e.id), false);
      x.e.sendText(y.e.id, 'closer now');
      await settle();
      expect(closer.e.messages(x.e.id).last.text, 'closer now');
      for (final p in [x, closer]) {
        await p.e.stop();
        p.e.dispose();
      }
      y.e.dispose();
    },
  );

  test('the faster way to someone is preferred while it lasts', () {
    final who = Engine.newId();
    a.e.found('far:Z', '$who|Zed');
    expect(a.e.nearby[who]!.ep, 'far:Z');
    a.e.found('Z1', '$who|Zed');
    expect(a.e.nearby[who]!.ep, 'Z1');
    a.e.found('far:Z2', '$who|Zed');
    expect(a.e.nearby[who]!.ep, 'Z1');
    a.e.lost('Z1');
    expect(a.e.nearby[who]!.ep, 'far:Z2');
    a.e.lost('far:Z2');
    expect(a.e.nearby.containsKey(who), false);
  });

  test('half rate speech for the far link is still speech', () {
    final pcm = Int16List.fromList(
      List.generate(640, (i) => (8000 * sin(2 * pi * 300 * i / 16000)).round()),
    );
    final data = Adpcm().encode(halfRate(pcm));
    expect(data.length, 163);
    final back = fullRate(Adpcm.decode(data));
    expect(back.length, 640);
    double noise = 0, power = 0;
    for (var i = 60; i < 640; i++) {
      noise += pow(pcm[i] - back[i], 2);
      power += pow(pcm[i], 2);
    }
    expect(power / noise, greaterThan(30));
  });

  test(
    'after removing and installing again I am still the same person',
    () async {
      a.e.open(b.e.id, 'Bora');
      await settle();
      a.e.sendText(b.e.id, 'hi');
      await settle();
      final kept = b.e.passport(), id = b.e.id;
      expect(kept.length, lessThan(4000));
      await b.e.stop();
      b.dir.deleteSync(recursive: true);
      b.boot();
      expect(b.e.name, '');
      expect(b.e.adopt(kept), true);
      expect(b.e.adopt(kept), false);
      expect(b.e.id, id);
      expect(b.e.name, 'Bora');
      expect(b.e.claimName('Else'), false);
      expect(b.e.chats.single.name, 'Ada');
      await b.e.start();
      a.e.open(id, 'Bora');
      await settle(800);
      a.e.sendText(id, 'welcome back');
      await settle();
      expect(b.e.messages(a.e.id).single.text, 'welcome back');
      final c = Phone(air, 'C', '', Directory('${root.path}/c'));
      for (final junk in [
        '',
        '{}',
        '[]',
        '{"id":"x","name":"y","p":[]}',
        '{"id":"$id","name":"y","p":[[1]]}',
      ]) {
        expect(c.e.adopt(Uint8List.fromList(junk.codeUnits)), false);
      }
      expect(c.e.name, '');
      expect(c.e.id == id, false);
      c.e.dispose();
    },
  );

  test('garbage from the air is ignored', () async {
    a.e.open(b.e.id, 'Bora');
    await settle();
    final rng = Random(1);
    for (var i = 0; i < 500; i++) {
      b.e.received(
        'A',
        Uint8List.fromList([
          0x4a,
          ...List.generate(20, (_) => rng.nextInt(256)),
        ]),
      );
    }
    for (final s in [
      '{}',
      '[]',
      '{"t":5}',
      '{"t":"msg"}',
      '{"t":"file","p":"x"}',
      '{"t":"msg","id":"${Engine.newId()}","k":"nope","x":"","s":0}',
    ]) {
      b.e.received('A', Uint8List.fromList([0x4a, ...s.codeUnits]));
    }
    expect(b.e.messages(a.e.id), isEmpty);
    a.e.sendText(b.e.id, 'still here');
    await settle();
    expect(b.e.messages(a.e.id).single.text, 'still here');
  });

  test('speech survives the codec', () {
    final enc = Adpcm();
    double noise = 0, power = 0;
    for (var f = 0; f < 50; f++) {
      final pcm = Int16List.fromList(
        List.generate(640, (i) {
          final t = (f * 640 + i) / 16000;
          return (6000 * sin(2 * pi * 220 * t) + 3000 * sin(2 * pi * 900 * t))
              .round();
        }),
      );
      final data = enc.encode(pcm);
      expect(data.length, 323);
      final back = Adpcm.decode(data);
      for (var i = 0; i < 640; i++) {
        noise += pow(pcm[i] - back[i], 2);
        power += pow(pcm[i], 2);
      }
    }
    expect(10 * log(power / noise) / ln10, greaterThan(20));
  });

  test('a burst of late speech never builds up a long delay', () {
    final g = PlayoutGate();
    expect(g.admit(640, 0), 1280);
    for (var t = 40; t < 2000; t += 40) {
      expect(g.admit(640, t), 0);
    }
    final kept = List.generate(50, (_) => g.admit(640, 2000)).nonNulls.length;
    expect(kept, lessThan(9));
    expect(g.admit(640, 5000), 1280);
  });
}
