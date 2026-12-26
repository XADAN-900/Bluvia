import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';
import 'package:record/record.dart';

import '../core/adpcm.dart';

/// Microphone to radio and radio to earpiece, in 40 ms frames.
class CallAudio {
  CallAudio(this.send, {required this.narrow});

  /// Whether the link only has room for half the sound quality.
  final bool Function() narrow;
  final void Function(Uint8List frame) send;

  static const _rate = 16000, _frame = 640;
  final _clock = Stopwatch()..start();
  AudioRecorder? _mic;
  StreamSubscription<Uint8List>? _sub;
  PlayoutGate _gate = PlayoutGate();
  Adpcm _encoder = Adpcm();
  final _pending = BytesBuilder();
  bool _playing = false;
  bool muted = false;
  bool speaker = false;

  Future<void> start() async {
    muted = speaker = false;
    _gate = PlayoutGate();
    _encoder = Adpcm();
    await FlutterPcmSound.setLogLevel(LogLevel.none);
    await _openMic();
    await FlutterPcmSound.setup(
      sampleRate: _rate,
      channelCount: 1,
      androidAudioUsage: AndroidAudioUsage.voiceCommunication,
      androidAudioContentType: AndroidAudioContentType.speech,
      androidLegacyStreamType: AndroidLegacyStreamType.voiceCall,
    );
    _playing = true;
  }

  Future<void> _openMic() async {
    final mic = _mic = AudioRecorder();
    final stream = await mic.startStream(
      RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _rate,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
        audioInterruption: AudioInterruptionMode.none,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceCommunication,
          audioManagerMode: AudioManagerMode.modeInCommunication,
          speakerphone: speaker,
        ),
      ),
    );
    _sub = stream.listen(_onMic);
  }

  Future<void> _closeMic() async {
    await _sub?.cancel();
    _sub = null;
    final mic = _mic;
    _mic = null;
    _pending.clear();
    await mic?.stop();
    await mic?.dispose();
  }

  void _onMic(Uint8List chunk) {
    _pending.add(chunk);
    if (_pending.length < _frame * 2) return;
    final all = _pending.takeBytes();
    var at = 0;
    for (; at + _frame * 2 <= all.length; at += _frame * 2) {
      if (muted) continue;
      final pcm = Int16List(_frame);
      pcm.buffer.asUint8List().setRange(0, _frame * 2, all, at);
      send(_encoder.encode(narrow() ? halfRate(pcm) : pcm));
    }
    _pending.add(Uint8List.sublistView(all, at));
  }

  void play(Uint8List frame) {
    if (!_playing) return;
    var pcm = Adpcm.decode(frame);
    if (pcm.length == _frame ~/ 2) pcm = fullRate(pcm);
    final lead = _gate.admit(pcm.length, _clock.elapsedMilliseconds);
    if (lead == null) return;
    final out = Int16List(lead + pcm.length)..setAll(lead, pcm);
    FlutterPcmSound.feed(
      PcmArrayInt16(bytes: out.buffer.asByteData()),
    ).catchError((_) {});
  }

  /// The audio route is chosen when the microphone opens, so switching
  /// means reopening it.
  Future<void> setSpeaker(bool on) async {
    speaker = on;
    await _closeMic();
    await _openMic();
  }

  Future<void> stop() async {
    _playing = false;
    await _closeMic();
    await FlutterPcmSound.release();
  }
}
