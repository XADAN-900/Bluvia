enum Kind { text, photo, video, file, call, voice }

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
    this.quote = '',
    this.quoteMine = false,
    this.gone = false,
  });

  final String id;
  final bool mine;
  final Kind kind;
  final DateTime at;

  /// The message, or the file's name.
  String text;
  final int size;
  String path;
  Tick tick;
  final int seconds;
  final bool missed;

  /// The start of the message this one replies to, and whose it was.
  final String quote;
  final bool quoteMine;

  /// Deleted for everyone; only the fact that it existed remains.
  bool gone;

  bool get isFile => kind != Kind.text && kind != Kind.call;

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
    if (quote.isNotEmpty) 'q': quote,
    if (quoteMine) 'qm': true,
    if (gone) 'g': true,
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
    quote: j['q'] ?? '',
    quoteMine: j['qm'] ?? false,
    gone: j['g'] ?? false,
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
    this.kept = false,
    this.blocked = false,
    this.muted = false,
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

  /// Emptied, but still in the list.
  bool kept;
  bool blocked, muted;

  bool get listed => last != null || kept || blocked;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'key': key,
    'f': face,
    'ok': keyConfirmed,
    'u': unread,
    'l': last?.toJson(),
    'kept': kept,
    'block': blocked,
    'mute': muted,
  };

  factory Peer.fromJson(Map<String, dynamic> j) => Peer(
    id: j['id'],
    name: j['name'],
    key: j['key'],
    face: j['f'] ?? '',
    keyConfirmed: j['ok'],
    unread: j['u'],
    last: j['l'] == null ? null : Msg.fromJson(j['l']),
    kept: j['kept'] ?? false,
    blocked: j['block'] ?? false,
    muted: j['mute'] ?? false,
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

/// Someone whose SOS signal this phone picks up.
class Distress {
  Distress(this.idStart, this.name, this.rssi, this.at);
  final String idStart;
  final String name;

  /// Smoothed signal strength in dBm; closer to zero is closer by.
  double rssi;
  DateTime at;

  /// 1 to 5 bars.
  int get bars => ((rssi + 105) / 12).ceil().clamp(1, 5);
}
