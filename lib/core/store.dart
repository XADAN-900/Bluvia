import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Everything stays on the phone: one small state file plus an append-only
/// log per chat, so saving a message never rewrites the whole history.
class Store {
  Store(this.dir) {
    Directory('${dir.path}/chats').createSync(recursive: true);
    Directory('${dir.path}/faces').createSync(recursive: true);
    Directory('${dir.path}/media').createSync(recursive: true);
  }

  final Directory dir;
  File get _state => File('${dir.path}/state.json');
  File _log(String peer) => File('${dir.path}/chats/$peer.log');
  String facePath(String who, String hash) =>
      '${dir.path}/faces/${who}_${hash.substring(0, 12)}.png';
  String mediaPath(String name) => '${dir.path}/media/$name';

  Map<String, dynamic>? readState() {
    try {
      return jsonDecode(_state.readAsStringSync()) as Map<String, dynamic>;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Replacing the file in one move keeps it whole; forcing it to the disk
  /// each time would make the screen stutter.
  void writeState(Map<String, dynamic> state) {
    final tmp = File('${_state.path}.tmp')
      ..writeAsStringSync(jsonEncode(state));
    tmp.renameSync(_state.path);
  }

  List<Msg> readChat(String peer) {
    final file = _log(peer);
    if (!file.existsSync()) return [];
    final byId = <String, Msg>{};
    var lines = 0;
    for (final line in file.readAsLinesSync()) {
      lines++;
      try {
        final m = Msg.fromJson(jsonDecode(line));
        byId[m.id] = m;
      } on FormatException {
        continue; // a line cut short when the phone died
      }
    }
    final all = byId.values.toList();
    if (lines > all.length * 2 + 50) {
      final tmp = File('${file.path}.tmp')
        ..writeAsStringSync(all.map((m) => '${jsonEncode(m)}\n').join());
      tmp.renameSync(file.path);
    }
    return all;
  }

  void saveMsg(String peer, Msg m) => _log(peer).writeAsStringSync(
    '${jsonEncode(m)}\n',
    mode: FileMode.append,
  );
}
