import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import '../core/engine.dart';
import '../core/store.dart';

/// Records voice messages and plays them, one at a time.
class VoiceMessages extends ChangeNotifier {
  VoiceMessages(this._store);
  final Store _store;

  AudioRecorder? _mic;
  final _clock = Stopwatch();
  Timer? _ticker;
  bool get recording => _mic != null;
  int get seconds => _clock.elapsed.inSeconds;

  Future<void> start() async {
    if (recording) return;
    await _stopPlaying();
    final mic = _mic = AudioRecorder();
    notifyListeners();
    try {
      await mic.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 32000,
          sampleRate: 22050,
          numChannels: 1,
        ),
        path: _store.mediaPath('${Engine.newId()}_voice.m4a'),
      );
      _clock
        ..reset()
        ..start();
      _ticker = Timer.periodic(
        const Duration(seconds: 1),
        (_) => notifyListeners(),
      );
    } catch (e) {
      debugPrint('voice: $e');
      _mic = null;
      await mic.dispose();
      notifyListeners();
    }
  }

  /// The finished file and its length, or null when dropped or too short.
  Future<(String, int)?> finish({bool keep = true}) async {
    final mic = _mic;
    if (mic == null) return null;
    _mic = null;
    _ticker?.cancel();
    _clock.stop();
    final long = _clock.elapsedMilliseconds;
    notifyListeners();
    final path = await mic.stop();
    await mic.dispose();
    if (path == null) return null;
    if (keep && long >= 700) return (path, (long / 1000).ceil());
    _store.dropMedia(path);
    return null;
  }

  AudioPlayer? _player;
  String? _path;
  bool _running = false;
  Duration _at = Duration.zero, _total = Duration.zero;

  bool isPlaying(String path) => _running && _path == path;
  double progressOf(String path) => _path != path || _total == Duration.zero
      ? 0
      : (_at.inMilliseconds / _total.inMilliseconds).clamp(0, 1);

  Future<void> toggle(String path) async {
    if (recording) return;
    final p = _player ??= _make();
    if (_path == path && _running) {
      _running = false;
      await p.pause();
    } else if (_path == path && _at > Duration.zero) {
      _running = true;
      await p.resume();
    } else {
      _path = path;
      _at = _total = Duration.zero;
      _running = true;
      await p.play(DeviceFileSource(path));
    }
    notifyListeners();
  }

  AudioPlayer _make() => AudioPlayer(playerId: 'voice')
    ..onPositionChanged.listen((d) {
      _at = d;
      notifyListeners();
    })
    ..onDurationChanged.listen((d) => _total = d)
    ..onPlayerComplete.listen((_) {
      _running = false;
      _at = Duration.zero;
      _path = null;
      notifyListeners();
    });

  Future<void> _stopPlaying() async {
    _running = false;
    _path = null;
    await _player?.stop();
  }

  /// A call needs the microphone and the speaker.
  Future<void> hush() async {
    await finish(keep: false);
    await _stopPlaying();
    notifyListeners();
  }
}
