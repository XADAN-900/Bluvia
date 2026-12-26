import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:nearby_connections/nearby_connections.dart';

/// What outlives the app being removed: who I am, kept by Google's Block
/// Store on this phone. It holds 16 pieces of 4 KB, so only the essentials
/// go in; chats do not.
class Keepsake {
  static const _piece = 4000, _identity = 6, _photo = 9;
  List<int> _saved = const [];

  Future<(Uint8List identity, Uint8List? photo)?> load() async {
    try {
      final all = await Nearby().keepLoad().timeout(const Duration(seconds: 6));
      final identity = _join(all, 'id', _identity);
      if (identity == null) return null;
      return (identity, _join(all, 'photo', _photo));
    } catch (e) {
      debugPrint('keepsake: $e');
      return null;
    }
  }

  Future<void> save(Uint8List identity, Uint8List? photo) async {
    final all = {
      ..._split(identity, 'id', _identity),
      if (photo != null) ..._split(photo, 'photo', _photo),
    };
    final now = [for (final v in all.values) ...v];
    if (all.isEmpty || listEquals(now, _saved)) return;
    try {
      if (await Nearby().keepSave(all)) _saved = now;
    } catch (e) {
      debugPrint('keepsake: $e');
    }
  }

  /// Each piece starts with how many there are; too much is left out whole.
  static Map<String, Uint8List> _split(Uint8List d, String key, int most) {
    final n = (d.length / _piece).ceil();
    if (n == 0 || n > most) return const {};
    return {
      for (var i = 0; i < n; i++)
        '$key$i': Uint8List.fromList([
          n,
          ...d.sublist(
            i * _piece,
            d.length < (i + 1) * _piece ? d.length : (i + 1) * _piece,
          ),
        ]),
    };
  }

  static Uint8List? _join(Map<String, Uint8List> all, String key, int most) {
    final n = all['${key}0']?.firstOrNull ?? 0;
    if (n == 0 || n > most) return null;
    final out = BytesBuilder();
    for (var i = 0; i < n; i++) {
      final p = all['$key$i'];
      if (p == null || p.isEmpty || p.first != n) return null;
      out.add(Uint8List.sublistView(p, 1));
    }
    return out.takeBytes();
  }

  @visibleForTesting
  static Uint8List? roundTrip(Uint8List d) =>
      _join(_split(d, 'x', _photo), 'x', _photo);
}
