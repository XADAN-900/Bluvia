enum Kind { text, photo, video, file, call }

/// How far one of my messages has got.
enum Tick { waiting, sent, delivered, read }

class Msg {
  Msg({
    required this.id,
    required this.mine,
    required this.kind,
    required this.at,
    this.text = '',
    this.size = 0,
    this.path = '',
    this.tick = Tick.waiting,
    this.seconds = 0,
    this.missed = false,
  });

  final String id;
  final bool mine;
  final Kind kind;
  final DateTime at;

  /// The message, or the file's name.
  final String text;
  final int size;
  String path;
  Tick tick;
  final int seconds;
  final bool missed;

  bool get isFile =>
      kind == Kind.photo || kind == Kind.video || kind == Kind.file;

  Map<String, dynamic> toJson() => {
    'id': id,
    'm': mine,
    'k': kind.name,
    'at': at.millisecondsSinceEpoch,
    'x': text,
    's': size,
    'p': path,
    't': tick.index,
    'd': seconds,
    'mi': missed,
  };

  factory Msg.fromJson(Map<String, dynamic> j) => Msg(
    id: j['id'],
    mine: j['m'],
    kind: Kind.values.byName(j['k']),
    at: DateTime.fromMillisecondsSinceEpoch(j['at']),
    text: j['x'],
    size: j['s'],
    path: j['p'],
    tick: Tick.values[j['t']],
    seconds: j['d'],
    missed: j['mi'],
  );
}

class Peer {
  Peer({
    required this.id,
    required this.name,
    this.key = '',
    this.face = '',
    this.keyConfirmed = false,
    this.unread = 0,
    this.last,
  });

  final String id;
  String name;

  /// Shared secret from the first meeting; proves it is the same phone later.
  String key;

  /// Fingerprint of the profile photo we hold for them; empty for none.
  String face;
  bool keyConfirmed;
  int unread;
  Msg? last;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'key': key,
    'f': face,
    'ok': keyConfirmed,
    'u': unread,
    'l': last?.toJson(),
  };

  factory Peer.fromJson(Map<String, dynamic> j) => Peer(
    id: j['id'],
    name: j['name'],
    key: j['key'],
    face: j['f'] ?? '',
    keyConfirmed: j['ok'],
    unread: j['u'],
    last: j['l'] == null ? null : Msg.fromJson(j['l']),
  );
}

enum CallState { outgoing, incoming, active }

class Call {
  Call(this.peer, this.id, this.state, {required this.mine});
  final String peer;
  String id;
  final bool mine;
  CallState state;
  DateTime? since;
}
