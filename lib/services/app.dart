import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:nearby_connections/nearby_connections.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/engine.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../l10n/s.dart';
import 'background.dart';
import 'call_audio.dart';
import 'far_radio.dart';
import 'keepsake.dart';
import 'nearby_radio.dart';
import 'sounds.dart';
import 'voice.dart';

enum Ready { checking, needsPermission, bluetoothOff, locationOff, failed, on }

/// Glue between the engine, the phone and the screens.
class App extends ChangeNotifier with WidgetsBindingObserver {
  App(this.engine) {
    engine.onChange = notifyListeners;
  }

  static Future<App> create() async {
    final dir = await getApplicationSupportDirectory();
    final app = App(
      Engine(
        Store(Directory('${dir.path}/bluvia')),
        BothRadios(NearbyRadio(), FarRadio(PhoneFarLink())),
      ),
    );
    await app._comeBack();
    await app._wire();
    return app;
  }

  final _keepsake = Keepsake();
  Timer? _keepSoon;

  /// After a new install: the same person as before, if this phone remembers.
  Future<void> _comeBack() async {
    if (engine.name.isEmpty) {
      final old = await _keepsake.load();
      if (old != null && engine.adopt(old.$1) && old.$2 != null) {
        engine.setFace(old.$2!);
      }
    }
    engine.onSaved = () {
      _keepSoon ??= Timer(const Duration(seconds: 2), _keep);
    };
    if (engine.name.isNotEmpty) engine.onSaved();
  }

  Future<void> _keep() async {
    _keepSoon = null;
    if (engine.name.isEmpty) return;
    Uint8List? photo;
    final mine = engine.myFace;
    if (mine != null) {
      try {
        photo = await squareFace(await File(mine).readAsBytes(), side: 112);
      } catch (e) {
        debugPrint('keepsake photo: $e');
      }
    }
    await _keepsake.save(engine.passport(), photo);
  }

  final Engine engine;
  Background? _bg; // these two only on a real phone
  Sounds? _sounds;
  late final audio = CallAudio(
    engine.sendSpeech,
    narrow: () => engine.call != null && engine.isFar(engine.call!.peer),
  );
  late final voice = VoiceMessages(engine.store);
  Ready ready = Ready.checking;
  bool _visible = true;
  bool _talking = false;
  void Function(String peer) onOpenChat = (_) {};

  Future<void> _wire() async {
    WidgetsBinding.instance.addObserver(this);
    engine.onSpeech = audio.play;
    _sounds = Sounds();
    engine.onMessage = (p, m) {
      if (p.muted) return;
      // During a call the sound would disturb the conversation.
      if (engine.isOn(Option.messageSound) && engine.call == null) {
        _sounds?.message();
      }
      if (_visible && engine.openChat == p.id) return;
      final s = S.current;
      _bg?.message(p.id, engine.nameOf(p.id), switch (m.kind) {
        Kind.text => m.text,
        Kind.photo => s.photo,
        Kind.video => s.video,
        Kind.file => m.text,
        Kind.voice => s.voiceMessage,
        Kind.call => s.missedCall,
      }, vibrate: engine.isOn(Option.vibration));
    };
    engine.onCall = _onCall;
    final bg = Background();
    try {
      await bg.init((peer) => onOpenChat(peer));
      _bg = bg;
      await bg.dropOldChannels();
    } catch (e) {
      debugPrint('notifications: $e'); // chatting still works without them
    }
  }

  Future<void> _onCall(Call? c) async {
    if (c != null) voice.hush();
    if (c?.state == CallState.incoming) {
      if (engine.isOn(Option.ringtone)) _sounds?.ring();
      await _bg?.ring(
        c!.peer,
        engine.nameOf(c.peer),
        vibrate: engine.isOn(Option.vibration),
      );
      return;
    }
    if (c?.state == CallState.outgoing) {
      await _sounds?.ringback();
      return;
    }
    await _sounds?.stop();
    await _bg?.stopRing();
    final talk = c?.state == CallState.active;
    if (talk == _talking) return;
    _talking = talk;
    try {
      if (talk) {
        await _bg?.keepAlive(inCall: true);
        await audio.start();
        if (!_talking) await audio.stop(); // hung up while starting
      } else {
        await audio.stop();
        await _bg?.keepAlive();
      }
    } catch (e) {
      debugPrint('call audio: $e');
      if (talk) engine.endCall();
    }
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (!_visible || ready == Ready.checking) return;
    ready == Ready.on ? _noticeBluetooth() : check();
  }

  /// Bluetooth can be switched off while the app is running.
  Future<void> _noticeBluetooth() async {
    if (await Permission.bluetooth.serviceStatus.isEnabled) return;
    await engine.stop();
    ready = Ready.bluetoothOff;
    notifyListeners();
  }

  bool _waiting = false;

  /// Android asks the user; then wait for Bluetooth to come up.
  Future<void> turnOnBluetooth() async {
    await Nearby().enableBluetooth();
    if (_waiting) return;
    _waiting = true;
    for (var i = 0; i < 30 && ready == Ready.bluetoothOff; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (await Permission.bluetooth.serviceStatus.isEnabled) await check();
    }
    _waiting = false;
  }

  Future<void> toggleScan() async {
    if (engine.scanning) return engine.setScanning(false);
    if (ready == Ready.on) await _noticeBluetooth();
    if (ready == Ready.needsPermission) await askPermissions();
    if (ready == Ready.bluetoothOff) return turnOnBluetooth();
    if (ready != Ready.on) await check();
    if (ready != Ready.on) return;
    try {
      await engine.setScanning(true);
    } catch (e) {
      debugPrint('scan: $e');
      ready = Ready.failed;
      notifyListeners();
    }
  }

  static const _bluetooth = [
    Permission.bluetoothScan,
    Permission.bluetoothAdvertise,
    Permission.bluetoothConnect,
  ];

  Future<Permission> _finder() async => await Nearby().sdkInt() >= 33
      ? Permission.nearbyWifiDevices
      : Permission.locationWhenInUse;

  Future<void> askPermissions() async {
    final needed = [..._bluetooth, await _finder()];
    final got = await [
      ...needed,
      Permission.microphone,
      Permission.notification,
    ].request();
    if (needed.any((p) => got[p]?.isPermanentlyDenied ?? false)) {
      await openAppSettings();
      return;
    }
    await check();
  }

  Future<bool> askMicrophone() async =>
      (await Permission.microphone.request()).isGranted;

  bool _checking = false;
  Future<void> check() async {
    if (_checking) return;
    _checking = true;
    ready = await _check();
    _checking = false;
    notifyListeners();
  }

  Future<Ready> _check() async {
    final finder = await _finder();
    for (final p in [..._bluetooth, finder]) {
      if (!await p.isGranted) return Ready.needsPermission;
    }
    if (!await Permission.bluetooth.serviceStatus.isEnabled) {
      return Ready.bluetoothOff;
    }
    if (finder == Permission.locationWhenInUse &&
        !await Permission.location.serviceStatus.isEnabled) {
      return Ready.locationOff;
    }
    try {
      await engine.start();
      if (engine.name.isEmpty) {
        _listening = Stopwatch()..start();
      } else {
        await _bg?.keepAlive();
      }
      return Ready.on;
    } catch (e) {
      debugPrint('radio: $e');
      return Ready.failed;
    }
  }

  void openChat(String peer, String name) {
    engine.open(peer, name);
    _bg?.clear(peer);
  }

  Stopwatch? _listening;

  /// Listens for the names in use nearby before giving this one away.
  /// Null means it could not look yet; [ready] says why.
  Future<bool?> claimName(String name) async {
    if (ready != Ready.on) await askPermissions();
    if (ready != Ready.on) return null;
    const wait = Duration(seconds: 6);
    final left = wait - (_listening?.elapsed ?? wait);
    if (left > Duration.zero) await Future<void>.delayed(left);
    if (!engine.claimName(name)) return false;
    await check();
    return true;
  }

  Future<void> pickFace() async {
    final png = await choosePhoto();
    if (png != null) engine.setFace(png);
  }

  /// Lets the user choose a photo and hands it back ready for a profile.
  Future<Uint8List?> Function() choosePhoto = _fromGallery;

  static Future<Uint8List?> _fromGallery() async {
    final f = await FilePicker.pickFile(type: FileType.image);
    if (f?.path == null) return null;
    try {
      return await squareFace(await File(f!.path!).readAsBytes());
    } catch (e) {
      debugPrint('photo: $e'); // not a picture this phone can read
      return null;
    } finally {
      await FilePicker.clearTemporaryFiles();
    }
  }

  /// The middle of the picture, small enough to send over Bluetooth.
  static Future<Uint8List> squareFace(
    Uint8List data, {
    double side = 224,
  }) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(data);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) => w < h
          ? ui.TargetImageSize(width: side.toInt())
          : ui.TargetImageSize(height: side.toInt()),
    );
    final image = (await codec.getNextFrame()).image;
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawImage(
      image,
      ui.Offset((side - image.width) / 2, (side - image.height) / 2),
      ui.Paint(),
    );
    final small = await rec.endRecording().toImage(side.toInt(), side.toInt());
    final png = await small.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    small.dispose();
    return png!.buffer.asUint8List();
  }
}
