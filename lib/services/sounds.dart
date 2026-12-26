import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// Bluvia's own sounds. They follow the phone's ring and notification volume,
/// and stay quiet when the phone is on silent.
class Sounds {
  final _call = AudioPlayer(playerId: 'call');
  final _message = AudioPlayer(playerId: 'message');
  Future<void> _queue = Future.value();
  DateTime _lastMessage = DateTime(0);

  static AudioContext _as(AndroidUsageType usage, AndroidAudioFocus focus) =>
      AudioContext(
        android: AudioContextAndroid(
          usageType: usage,
          contentType: AndroidContentType.sonification,
          audioFocus: focus,
        ),
      );

  /// One after another: a call that ends while its sound is still loading
  /// must not keep ringing.
  Future<void> _next(Future<void> Function() step) =>
      _queue = _queue.then((_) => step()).catchError((Object e) {
        debugPrint('sound: $e');
      });

  Future<void> _loop(String name, AndroidUsageType usage) => _next(() async {
    await _call.stop();
    await _call.setAudioContext(
      _as(usage, AndroidAudioFocus.gainTransient),
    );
    await _call.setReleaseMode(ReleaseMode.loop);
    await _call.play(AssetSource('sounds/$name.ogg'));
  });

  Future<void> ring() => _loop('ring', AndroidUsageType.notificationRingtone);

  /// What the caller hears until someone answers.
  Future<void> ringback() =>
      _loop('ringback', AndroidUsageType.voiceCommunicationSignalling);

  Future<void> stop() => _next(_call.stop);

  Future<void> message() => _next(() async {
    final now = DateTime.now();
    if (now.difference(_lastMessage).inMilliseconds < 1000) return;
    _lastMessage = now;
    await _message.stop();
    await _message.setAudioContext(
      _as(AndroidUsageType.notification, AndroidAudioFocus.none),
    );
    await _message.setReleaseMode(ReleaseMode.stop);
    await _message.play(AssetSource('sounds/message.ogg'));
  });
}
