import 'dart:io';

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
import 'nearby_radio.dart';

enum Ready { checking, needsPermission, bluetoothOff, locationOff, failed, on }

/// Glue between the engine, the phone and the screens.
class App extends ChangeNotifier with WidgetsBindingObserver {
  App(this.engine) {
    engine.onChange = notifyListeners;
  }

  static Future<App> create() async {
    final dir = await getApplicationSupportDirectory();
    final app = App(Engine(Store(Directory('${dir.path}/bluvia')), NearbyRadio()));
    await app._wire();
    return app;
  }

  final Engine engine;
  Background? _bg; // only on a real phone
  late final audio = CallAudio(engine.sendSpeech);
  Ready ready = Ready.checking;
  bool _visible = true;
  bool _talking = false;
  void Function(String peer) onOpenChat = (_) {};

  Future<void> _wire() async {
    WidgetsBinding.instance.addObserver(this);
    engine.onSpeech = audio.play;
    engine.onMessage = (p, m) {
      if (_visible && engine.openChat == p.id) return;
      final s = S.current;
      _bg?.message(p.id, p.name, switch (m.kind) {
        Kind.text => m.text,
        Kind.photo => s.photo,
        Kind.video => s.video,
        Kind.file => m.text,
        Kind.call => s.missedCall,
      });
    };
    engine.onCall = _onCall;
    final bg = Background();
    try {
      await bg.init((peer) => onOpenChat(peer));
      _bg = bg;
    } catch (e) {
      debugPrint('notifications: $e'); // chatting still works without them
    }
  }

  Future<void> _onCall(Call? c) async {
    if (c?.state == CallState.incoming) {
      await _bg?.ring(c!.peer, engine.peers[c.peer]!.name);
      return;
    }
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
    if (_visible && ready != Ready.on && ready != Ready.checking) check();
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
    if (engine.name.isEmpty || _checking) return;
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
      await _bg?.keepAlive();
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

  Future<void> rename(String name) async {
    final first = engine.name.isEmpty;
    engine.setName(name);
    if (first) return askPermissions();
    await check();
  }
}
