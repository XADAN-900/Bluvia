import 'dart:typed_data';

/// IMA ADPCM: 16-bit mono speech at a quarter of the size, with no codec delay.
/// Every frame carries its own start state, so a dropped frame never breaks
/// the ones after it.
class Adpcm {
  static const _index = [-1, -1, -1, -1, 2, 4, 6, 8];
  static const _step = [
    7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, //
    45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190,
    209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796,
    876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499,
    2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845,
    8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385,
    24623, 27086, 29794, 32767,
  ];

  int _pred = 0, _idx = 0;

  static (int, int) _next(int pred, int idx, int code) {
    final step = _step[idx];
    var diff = step >> 3;
    if (code & 4 != 0) diff += step;
    if (code & 2 != 0) diff += step >> 1;
    if (code & 1 != 0) diff += step >> 2;
    final p = (code & 8 != 0 ? pred - diff : pred + diff).clamp(-32768, 32767);
    return (p, (idx + _index[code & 7]).clamp(0, 88));
  }

  Uint8List encode(Int16List pcm) {
    final out = Uint8List(3 + (pcm.length + 1) ~/ 2);
    ByteData.sublistView(out)
      ..setInt16(0, _pred, Endian.little)
      ..setUint8(2, _idx);
    for (var i = 0; i < pcm.length; i++) {
      var diff = pcm[i] - _pred;
      var code = 0;
      if (diff < 0) {
        code = 8;
        diff = -diff;
      }
      var step = _step[_idx];
      for (var bit = 4; bit > 0; bit >>= 1) {
        if (diff >= step) {
          code |= bit;
          diff -= step;
        }
        step >>= 1;
      }
      final (pred, idx) = _next(_pred, _idx, code);
      _pred = pred;
      _idx = idx;
      out[3 + (i >> 1)] |= i.isEven ? code : code << 4;
    }
    return out;
  }

  static Int16List decode(Uint8List data) {
    if (data.length < 4) return Int16List(0);
    final head = ByteData.sublistView(data);
    var pred = head.getInt16(0, Endian.little);
    var idx = head.getUint8(2).clamp(0, 88);
    final out = Int16List((data.length - 3) * 2);
    for (var i = 0; i < out.length; i++) {
      final b = data[3 + (i >> 1)];
      (pred, idx) = _next(pred, idx, i.isEven ? b & 15 : b >> 4);
      out[i] = pred;
    }
    return out;
  }
}

/// Half the sample rate for the long range link, which has room for no more.
Int16List halfRate(Int16List pcm) => Int16List.fromList([
  for (var i = 0; i + 1 < pcm.length; i += 2) (pcm[i] + pcm[i + 1]) ~/ 2,
]);

Int16List fullRate(Int16List pcm) {
  final out = Int16List(pcm.length * 2);
  for (var i = 0; i < pcm.length; i++) {
    final next = i + 1 < pcm.length ? pcm[i + 1] : pcm[i];
    out[i * 2] = pcm[i];
    out[i * 2 + 1] = (pcm[i] + next) ~/ 2;
  }
  return out;
}

/// Decides how much of the incoming speech to play so that a call neither
/// stutters nor drifts further and further behind the speaker.
class PlayoutGate {
  PlayoutGate({this.rate = 16000, this.primeMs = 80, this.maxMs = 320});
  final int rate, primeMs, maxMs;
  double _bufferedMs = 0;
  int _last = 0;

  /// Returns null to drop the frame, otherwise the silence (in samples) to
  /// play in front of it.
  int? admit(int samples, int nowMs) {
    _bufferedMs -= nowMs - _last;
    _last = nowMs;
    var lead = 0;
    if (_bufferedMs <= 0) {
      _bufferedMs = primeMs.toDouble();
      lead = rate * primeMs ~/ 1000;
    }
    if (_bufferedMs > maxMs) return null;
    _bufferedMs += samples * 1000 / rate;
    return lead;
  }
}
