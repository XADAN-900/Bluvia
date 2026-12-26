import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'models.dart';
import 'store.dart';

enum Option { messageSound, ringtone, vibration }

enum Transfer { running, done, failed }

/// The wireless link. The app uses Nearby Connections; tests use a fake one.
abstract class PeerRadio {
  late Engine events;

  /// Endpoints of the long range radio carry this mark.
  static const farMark = 'far:';
  static bool isFar(String ep) => ep.startsWith(farMark);

  /// Makes this phone visible under [name].
  Future<void> start(String name);

  /// Looks for others, or stops looking. Being visible is separate.
  Future<void> look(bool on);
  Future<void> stop();
  Future<void> connect(String ep);
  Future<void> disconnect(String ep);

  /// [droppable] data (speech) is skipped when the link is backed up.
  Future<void> send(String ep, Uint8List data, {bool droppable = false});
  Future<int> sendFile(String ep, String path);
  Future<void> cancel(int payload);
  Future<bool> saveIncoming(String uri, String dest);
}

class Person {
  Person(this.id, this.name, this.ep);
  final String id;
  String name, ep;

  /// The same person on the long range radio, when [ep] is the faster one.
  String? farEp;
  int tries = 0;
  DateTime? connectingSince;
}

class _Link {
  _Link(this.ep);
  final String ep;
  bool get far => PeerRadio.isFar(ep);
  final nonce = Engine.newId(), half = Engine.newId();
  String? peer;
  int keyState = 0; // what I told the other side: 0 none, 1 tentative, 2 sure
  bool ready = false;
  String? sending; // message id of the file on its way
  int? payload;
  final attempts = <String, int>{};
  String faceHash = '';
  List<String?> faceParts = const [];
}

class _Incoming {
  String? ep, uri, msgId;
  bool done = false;
}

class Engine {
  Engine(this.store, this.radio) {
    radio.events = this;
    final s = store.readState();
    id = s?['id'] ?? newId();
    name = s?['name'] ?? '';
    face = s?['face'] ?? '';
    _off.addAll((s?['off'] as List? ?? const []).cast<String>());
    for (final p in (s?['peers'] as List? ?? const [])) {
      final peer = Peer.fromJson(p);
      peers[peer.id] = peer;
    }
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _tick());
  }

  final Store store;
  final PeerRadio radio;
  late String id;
  late String name;
  late String face;
  final _off = <String>{}; // everything is on until switched off

  bool isOn(Option o) => !_off.contains(o.name);
  void setOption(Option o, bool on) {
    on ? _off.remove(o.name) : _off.add(o.name);
    _save();
    onChange();
  }

  late final Timer _timer;

  final peers = <String, Peer>{};
  final nearby = <String, Person>{};
  final progress = <String, double>{};
  final _chats = <String, List<Msg>>{};
  final _links = <String, _Link>{};
  final _incoming = <int, _Incoming>{};

  Call? call;
  Timer? _ringTimer;
  String? openChat;

  void Function() onChange = () {};
  void Function() onSaved = () {};
  void Function(Peer, Msg) onMessage = (_, _) {};
  void Function(Call?) onCall = (_) {};
  void Function(Uint8List) onSpeech = (_) {};

  static final _rng = Random.secure();
  static String newId() => List.generate(
    16,
    (_) => _rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join().substring(0, 24);
  static final _idShape = RegExp(r'^[0-9a-f]{24}$');

  // ---- what the screens use ----

  List<Peer> get chats =>
      peers.values.where((p) => p.listed).toList()
        ..sort((a, b) => _when(b).compareTo(_when(a)));
  static DateTime _when(Peer p) => p.last?.at ?? DateTime(0);

  List<Person> get people =>
      nearby.values.where((p) => !isBlocked(p.id)).toList()
        ..sort((a, b) => nameOf(a.id).compareTo(nameOf(b.id)));

  List<Msg> messages(String peer) =>
      _chats.putIfAbsent(peer, () => store.readChat(peer));

  bool isConnected(String peer) => _linkOf(peer) != null;

  /// On the slow link that reaches furthest.
  bool isFar(String peer) => _linkOf(peer)?.far ?? false;
  bool isConnecting(String peer) =>
      !isConnected(peer) && nearby.containsKey(peer);

  Future<void> start() async {
    await radio.look(false);
    _looking = false;
    if (name.isNotEmpty) await radio.start('$id|$name');
    await _syncLook();
  }

  /// True while the user has the scan running.
  bool scanning = false;
  bool _looking = false;
  int _ticks = 0;

  /// A scan that meets nobody for this long stops by itself.
  Duration scanLimit = const Duration(minutes: 1);
  bool nobodyFound = false;
  Timer? _scanTimer;

  Future<void> setScanning(bool on) async {
    scanning = on;
    nobodyFound = false;
    _scanTimer?.cancel();
    if (on) {
      nearby.removeWhere((pid, _) => !isConnected(pid));
      _scanTimer = Timer(scanLimit, () {
        if (nearby.isNotEmpty) return;
        setScanning(false).catchError((_) {});
        nobodyFound = true;
        onChange();
      });
    }
    onChange();
    if (on && _looking) {
      // Begin afresh, so people found before are reported again.
      await radio.look(false);
      _looking = false;
    }
    await _syncLook();
  }

  /// Looking is up to the user, with two exceptions: finding out which names
  /// are taken, and reaching the person whose chat is open.
  Future<void> _syncLook() async {
    final chat = openChat;
    // On a long range link, look for the faster one now and then; looking all
    // the time would take air time from the link itself.
    final want =
        scanning ||
        name.isEmpty ||
        (chat != null &&
            (!isConnected(chat) ||
                (isFar(chat) && call == null && _ticks % 10 < 3)));
    if (want == _looking) return;
    _looking = want;
    try {
      await radio.look(want);
    } catch (_) {
      _looking = false;
      scanning = false;
      onChange();
      if (want) rethrow;
    }
  }

  void _followChat() => _syncLook().catchError((_) {});

  Future<void> stop() async {
    nearby.clear();
    for (final l in _links.values.toList()) {
      linkDown(l.ep);
    }
    await radio.stop();
    _scanTimer?.cancel();
    _looking = scanning = nobodyFound = false;
    onChange();
  }

  /// A name is chosen once and stays. Says no to one somebody else has.
  bool claimName(String value) {
    final n = _cleanName(value);
    if (name.isNotEmpty || nameTaken(n)) return false;
    name = n;
    _save();
    onChange();
    return true;
  }

  /// Who I am and who knows me, small enough to outlive the app. The keys
  /// have to come along: without them friends would take me for an impostor.
  Uint8List passport() {
    final known = peers.values.where((p) => p.keyConfirmed).toList()
      ..sort((a, b) => _when(b).compareTo(_when(a)));
    return utf8.encode(
      jsonEncode({
        'id': id,
        'name': name,
        'p': [
          for (final p in known.take(120))
            [p.id, p.name, p.key, p.listed ? 1 : 0, p.blocked ? 1 : 0],
        ],
      }),
    );
  }

  /// Becomes that person again; only on a phone where nobody has begun yet.
  bool adopt(Uint8List passport) {
    if (name.isNotEmpty || peers.isNotEmpty) return false;
    try {
      final j = jsonDecode(utf8.decode(passport)) as Map<String, dynamic>;
      final who = j['id'] as String, called = _cleanName(j['name'] as String);
      if (!_idShape.hasMatch(who) || (j['name'] as String).isEmpty) {
        return false;
      }
      final back = [
        for (final p in j['p'] as List)
          if (_idShape.hasMatch(p[0] as String))
            Peer(
              id: p[0],
              name: _cleanName(p[1] as String),
              key: p[2] as String,
              keyConfirmed: true,
              kept: p[3] == 1,
              blocked: p[4] == 1,
            ),
      ];
      id = who;
      name = called;
      for (final p in back) {
        peers[p.id] = p;
      }
    } on FormatException {
      return false;
    } on TypeError {
      return false;
    }
    _save();
    return true;
  }

  bool nameTaken(String value) {
    final n = _sameName(value);
    return nearby.values.any((p) => _sameName(p.name) == n) ||
        peers.values.any((p) => _sameName(p.name) == n);
  }

  /// "ALİ", "Ali" and " ali " are one name.
  static String _sameName(String raw) => raw
      .replaceAll(RegExp('[İIı]'), 'i')
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\u200b-\u200f\u2060\ufeff]+'), '');

  /// Two people can still pick one name while out of range of each other.
  /// When they meet, a short code tells them apart.
  String nameOf(String peer, [String fallback = '']) {
    final known = peers[peer], seen = nearby[peer];
    final n = known != null && known.keyConfirmed
        ? known.name
        : seen?.name ?? known?.name ?? fallback;
    final same = _sameName(n);
    final clash =
        same == _sameName(name) ||
        nearby.values.any((p) => p.id != peer && _sameName(p.name) == same) ||
        peers.values.any(
          (p) => p.id != peer && p.listed && _sameName(p.name) == same,
        );
    return clash ? '$n #${peer.substring(0, 4).toUpperCase()}' : n;
  }

  // ---- profile photos ----

  String? get myFace => face.isEmpty ? null : store.facePath(id, face);
  String? faceOf(String peer) {
    final f = peers[peer]?.face ?? '';
    return f.isEmpty ? null : store.facePath(peer, f);
  }

  void setFace(Uint8List png) {
    final old = myFace;
    final hash = sha256.convert(png).toString();
    if (hash == face) return;
    File(store.facePath(id, hash)).writeAsBytesSync(png);
    face = hash;
    _save();
    if (old != null) _discard(old);
    for (final l in _links.values) {
      if (l.ready && !l.far) _json(l, {'t': 'face', 'h': face});
    }
    onChange();
  }

  static void _discard(String path) {
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
  }

  static final _hashShape = RegExp(r'^[0-9a-f]{64}$');
  static const _facePart = 16000, _faceMax = 40;

  void _sendFace(_Link l) {
    final f = myFace;
    if (f == null) return;
    final data = base64Encode(File(f).readAsBytesSync());
    final n = (data.length / _facePart).ceil();
    for (var i = 0; i < n; i++) {
      _json(l, {
        't': 'facePart',
        'h': face,
        'i': i,
        'n': n,
        'd': data.substring(
          i * _facePart,
          min(data.length, (i + 1) * _facePart),
        ),
      });
    }
  }

  void _onFace(_Link l, String hash) {
    if (!_hashShape.hasMatch(hash) || peers[l.peer!]!.face == hash) return;
    l.faceHash = hash;
    l.faceParts = const [];
    _json(l, {'t': 'faceAsk'});
  }

  void _onFacePart(_Link l, Map<String, dynamic> j) {
    final i = j['i'] as int, n = j['n'] as int, d = j['d'] as String;
    if (j['h'] != l.faceHash ||
        n < 1 ||
        n > _faceMax ||
        i < 0 ||
        i >= n ||
        d.length > _facePart) {
      return;
    }
    if (l.faceParts.length != n) l.faceParts = List.filled(n, null);
    l.faceParts[i] = d;
    if (l.faceParts.contains(null)) return;
    final png = base64Decode(l.faceParts.join());
    l.faceParts = const [];
    if (sha256.convert(png).toString() != l.faceHash || !_smallPng(png)) return;
    final old = faceOf(l.peer!);
    File(store.facePath(l.peer!, l.faceHash)).writeAsBytesSync(png);
    peers[l.peer!]!.face = l.faceHash;
    _save();
    if (old != null) _discard(old);
  }

  /// A tiny file can unpack into a gigantic picture; check before showing it.
  static bool _smallPng(Uint8List b) {
    if (b.length < 24 || b[0] != 0x89 || b[1] != 0x50 || b[12] != 0x49) {
      return false;
    }
    final d = ByteData.sublistView(b);
    return d.getUint32(16) <= 512 && d.getUint32(20) <= 512;
  }

  void open(String peer, String peerName) {
    peers.putIfAbsent(peer, () => Peer(id: peer, name: peerName));
    openChat = peer;
    _markRead(peer);
    _tryConnect(peer, now: true);
    _followChat();
    onChange();
  }

  void close(String peer) {
    if (openChat != peer) return;
    openChat = null;
    _followChat();
  }

  void dispose() {
    _timer.cancel();
    _scanTimer?.cancel();
    _ringTimer?.cancel();
    for (final t in _typing.values) {
      t.cancel();
    }
  }

  void sendText(String peer, String text, {Msg? replyTo}) {
    _typingSent = DateTime(0);
    _add(
      peer,
      Msg(
        id: newId(),
        mine: true,
        kind: Kind.text,
        at: DateTime.now(),
        text: text,
        quote: replyTo == null ? '' : _snippet(replyTo),
        quoteMine: replyTo?.mine ?? false,
      ),
    );
  }

  /// Files without words are quoted by their kind; the screen names it.
  static String _snippet(Msg m) => switch (m.kind) {
    Kind.text || Kind.file => String.fromCharCodes(m.text.runes.take(120)),
    _ => '\u0001${m.kind.name}',
  };

  void sendFile(
    String peer,
    String path,
    String fileName,
    Kind kind, {
    int seconds = 0,
  }) => _add(
    peer,
    Msg(
      id: newId(),
      mine: true,
      kind: kind,
      at: DateTime.now(),
      text: fileName,
      path: path,
      size: File(path).lengthSync(),
      seconds: seconds,
    ),
  );

  void forward(Msg m, String peer) {
    if (m.gone || isBlocked(peer)) return;
    peers.putIfAbsent(peer, () => Peer(id: peer, name: nameOf(peer)));
    if (!m.isFile) return sendText(peer, m.text);
    if (m.path.isEmpty || !File(m.path).existsSync()) return;
    final own = store.mediaPath('${newId()}_${safeName(m.text)}');
    File(m.path).copySync(own);
    sendFile(peer, own, m.text, m.kind, seconds: m.seconds);
  }

  // ---- tidying up ----

  void _forget(String peer, Iterable<Msg> msgs) {
    final l = _linkOf(peer);
    for (final m in msgs) {
      if (l != null && l.sending == m.id) {
        if (l.payload != null) radio.cancel(l.payload!);
        l.sending = l.payload = null;
      }
      progress.remove(m.id);
      if (m.path.isNotEmpty) store.dropMedia(m.path);
    }
  }

  /// Empties a chat on this phone; with [remove] it leaves the list too.
  void clearChat(String peer, {bool remove = false}) {
    final p = peers[peer];
    if (p == null) return;
    _forget(peer, messages(peer));
    messages(peer).clear();
    store.dropChat(peer);
    p
      ..last = null
      ..unread = 0
      ..kept = !remove;
    _save();
    onChange();
  }

  void deleteMessage(String peer, Msg m, {bool forEveryone = false}) {
    _forget(peer, [m]);
    if (forEveryone && m.mine && m.kind != Kind.call) {
      m
        ..gone = true
        ..text = ''
        ..path = ''
        ..tick = Tick.waiting;
      _update(peer, m);
      final l = _linkOf(peer);
      if (l != null) _deliver(l, m);
    } else {
      final all = messages(peer)..remove(m);
      store.dropMsg(peer, m.id);
      final p = peers[peer]!;
      if (p.last?.id == m.id) {
        p.last = all.lastOrNull;
        p.kept = true;
      }
      _save();
    }
    onChange();
  }

  bool isBlocked(String peer) => peers[peer]?.blocked ?? false;

  void setBlocked(String peer, bool on) {
    final p = peers[peer];
    if (p == null) return;
    p.blocked = on;
    if (!on) p.kept = true;
    _save();
    if (on) {
      if (call?.peer == peer) endCall();
      for (final l in _links.values.toList()) {
        if (l.peer == peer) _drop(l);
      }
    } else {
      _tryConnect(peer, now: true);
    }
    _followChat();
    onChange();
  }

  void setMuted(String peer, bool on) {
    peers[peer]?.muted = on;
    _save();
    onChange();
  }

  // ---- typing ----

  DateTime _typingSent = DateTime(0);
  final _typing = <String, Timer>{};
  bool isTyping(String peer) => _typing.containsKey(peer);

  void typing(String peer) {
    final l = _linkOf(peer), now = DateTime.now();
    if (l == null || now.difference(_typingSent).inSeconds < 3) return;
    _typingSent = now;
    _json(l, {'t': 'typing'});
  }

  void _stopTyping(String peer) => _typing.remove(peer)?.cancel();

  // ---- calls ----

  bool startCall(String peer) {
    if (call != null || !isConnected(peer)) return false;
    _setCall(Call(peer, newId(), CallState.outgoing, mine: true));
    _json(_linkOf(peer)!, {'t': 'call', 'a': 'invite', 'id': call!.id});
    _armRing();
    return true;
  }

  void acceptCall() {
    final c = call, l = c == null ? null : _linkOf(c.peer);
    if (c == null || l == null || c.state != CallState.incoming) return;
    _json(l, {'t': 'call', 'a': 'accept', 'id': c.id});
    _activate(c);
  }

  void endCall() {
    final c = call;
    if (c == null) return;
    final l = _linkOf(c.peer);
    if (l != null) _json(l, {'t': 'call', 'a': 'end', 'id': c.id});
    _finishCall(missed: false);
  }

  void sendSpeech(Uint8List frame) {
    final c = call;
    if (c?.state != CallState.active) return;
    final l = _linkOf(c!.peer);
    if (l == null) return;
    final out = Uint8List(frame.length + 1)
      ..[0] = 0x41
      ..setAll(1, frame);
    radio.send(l.ep, out, droppable: true);
  }

  void _setCall(Call? c) {
    call = c;
    onCall(c);
    _followChat();
    onChange();
  }

  void _armRing() {
    _ringTimer?.cancel();
    _ringTimer = Timer(const Duration(seconds: 40), () {
      if (call?.state == CallState.outgoing) endCall();
      if (call?.state == CallState.incoming) _finishCall(missed: true);
    });
  }

  void _activate(Call c) {
    _ringTimer?.cancel();
    c.state = CallState.active;
    c.since = DateTime.now();
    _setCall(c);
  }

  void _finishCall({required bool missed}) {
    final c = call;
    if (c == null) return;
    _ringTimer?.cancel();
    final s = c.since;
    final m = Msg(
      id: newId(),
      mine: c.mine,
      kind: Kind.call,
      at: DateTime.now(),
      tick: Tick.read,
      missed: missed && !c.mine,
      seconds: s == null ? 0 : DateTime.now().difference(s).inSeconds,
    );
    call = null;
    _add(c.peer, m);
    if (m.missed) _notify(c.peer, m);
    _setCall(null);
  }

  void _onCall(_Link l, String action, String callId) {
    final peer = l.peer!, c = call;
    switch (action) {
      case 'invite':
        if (c == null) {
          _setCall(Call(peer, callId, CallState.incoming, mine: false));
          _armRing();
        } else if (c.peer == peer && c.state == CallState.outgoing) {
          // Both dialled at once: settle on one call instead of "busy".
          if (id.compareTo(peer) > 0) {
            c.id = callId;
            _json(l, {'t': 'call', 'a': 'accept', 'id': callId});
            _activate(c);
          }
        } else if (c.id != callId) {
          _json(l, {'t': 'call', 'a': 'end', 'id': callId});
          final m = Msg(
            id: newId(),
            mine: false,
            kind: Kind.call,
            at: DateTime.now(),
            tick: Tick.read,
            missed: true,
          );
          _add(peer, m);
          _notify(peer, m);
        }
      case 'accept':
        if (c != null && c.id == callId && c.state == CallState.outgoing) {
          _activate(c);
        }
      case 'end':
        if (c != null && c.id == callId) {
          _finishCall(missed: c.state == CallState.incoming);
        }
    }
  }

  // ---- finding and connecting ----

  void found(String ep, String advertised) {
    final cut = advertised.indexOf('|');
    if (cut < 0) return;
    final pid = advertised.substring(0, cut);
    if (!_idShape.hasMatch(pid) || pid == id) return;
    final n = _cleanName(advertised.substring(cut + 1));
    final p = nearby.putIfAbsent(pid, () => Person(pid, n, ep))..name = n;
    if (PeerRadio.isFar(ep)) {
      p.farEp = ep;
      if (PeerRadio.isFar(p.ep)) p.ep = ep;
    } else {
      p.ep = ep;
    }
    if (_links.values.any((l) => l.ep == ep)) p.connectingSince = null;
    _tryConnect(pid);
    onChange();
  }

  void lost(String ep) {
    nearby.removeWhere((_, p) {
      if (p.farEp == ep) p.farEp = null;
      if (p.ep != ep) return false;
      final far = p.farEp;
      if (far == null) return true;
      p.ep = far;
      return false;
    });
    onChange();
  }

  void _tick() {
    _ticks++;
    _followChat();
    for (final pid in _looking ? nearby.keys.toList() : const <String>[]) {
      _tryConnect(pid);
    }
    for (final l in _links.values.toList()) {
      if (l.ready) _pumpFiles(l);
    }
  }

  void _tryConnect(String pid, {bool now = false}) {
    final p = nearby[pid];
    if (p == null) return;
    final has = _linkOf(pid);
    if (has != null && (!has.far || PeerRadio.isFar(p.ep) || call != null)) {
      return;
    }
    if (isBlocked(pid)) return;
    if (!(peers[pid]?.listed ?? false) && openChat != pid) return;
    final since = p.connectingSince;
    if (since != null && DateTime.now().difference(since).inSeconds < 15) {
      return;
    }
    // One side starts, the other only steps in if that did not work; two
    // requests crossing in the air would cancel each other out.
    p.tries++;
    if (p.tries == 1 && openChat == pid) now = true; // the user is waiting
    if (!now && id.compareTo(pid) > 0 && p.tries.isOdd) return;
    // Where the fast radio keeps failing, the far one may still get through.
    final far = p.farEp;
    final ep = has == null && far != null && p.tries % 3 == 0 ? far : p.ep;
    if (_links.containsKey(ep)) return;
    p.connectingSince = DateTime.now();
    radio.connect(ep).catchError((_) => connectFailed(ep));
  }

  void connectFailed(String ep) {
    for (final p in nearby.values) {
      if (p.ep == ep || p.farEp == ep) p.connectingSince = null;
    }
    onChange();
  }

  _Link? _linkOf(String peer) {
    for (final l in _links.values) {
      if (l.peer == peer && l.ready) return l;
    }
    return null;
  }

  void linkUp(String ep) {
    final l = _links[ep] = _Link(ep);
    // The key state is only known once the other side says who it is, so the
    // introduction goes first and the key check follows.
    _json(l, {
      't': 'hello',
      'v': 1,
      'id': id,
      'name': name,
      'n': l.nonce,
      'h': l.half,
    });
    Timer(Duration(seconds: l.far ? 40 : 15), () {
      if (_links[ep] == l && !l.ready) _drop(l);
    });
  }

  void linkDown(String ep) {
    final l = _links.remove(ep);
    connectFailed(ep);
    if (l == null) return;
    if (l.peer != null) _stopTyping(l.peer!);
    if (l.sending != null) progress.remove(l.sending);
    _incoming.removeWhere((_, f) {
      if (f.ep != ep || f.done) return false;
      progress.remove(f.msgId);
      return true;
    });
    if (l.peer != null && call?.peer == l.peer && _linkOf(l.peer!) == null) {
      _finishCall(missed: call!.state == CallState.incoming);
    }
    _followChat();
    onChange();
  }

  void _drop(_Link l) {
    radio.disconnect(l.ep);
    linkDown(l.ep);
  }

  // ---- messages ----

  void _add(String peer, Msg m) {
    messages(peer).add(m);
    store.saveMsg(peer, m);
    peers[peer]!.last = m;
    _save();
    final l = _linkOf(peer);
    if (l != null) _deliver(l, m);
    onChange();
  }

  void _save() {
    store.writeState({
      'id': id,
      'name': name,
      'face': face,
      'off': _off.toList(),
      'peers': peers.values.toList(),
    });
    onSaved();
  }

  void _update(String peer, Msg m, {Tick? tick}) {
    if (tick != null) {
      if (tick.index <= m.tick.index) return;
      m.tick = tick;
    }
    store.saveMsg(peer, m);
    if (peers[peer]?.last?.id == m.id) {
      peers[peer]!.last = m;
      _save();
    }
  }

  void _notify(String peer, Msg m) {
    final p = peers[peer]!;
    if (openChat != peer) {
      p.unread++;
      _save();
    }
    onMessage(p, m);
  }

  void _deliver(_Link l, Msg m) {
    if (!m.mine || m.kind == Kind.call || m.tick.index >= 2) return;
    if (m.gone) {
      _json(l, {'t': 'del', 'id': m.id});
      return;
    }
    if (m.isFile) {
      _pumpFiles(l);
      return;
    }
    _json(l, _wire(m));
    _update(l.peer!, m, tick: Tick.sent);
  }

  Map<String, dynamic> _wire(Msg m) => {
    't': 'msg',
    'id': m.id,
    'k': m.kind.name,
    'x': m.text,
    's': m.size,
    if (m.seconds > 0) 'd': m.seconds,
    if (m.quote.isNotEmpty) 'q': m.quote,
    if (m.quoteMine) 'qm': true,
  };

  /// Sends files one after another, leaving room for messages in between.
  Future<void> _pumpFiles(_Link l) async {
    if (l.sending != null || !l.ready) return;
    final peer = l.peer!;
    final m = messages(peer)
        .where(
          (m) =>
              m.mine &&
              m.isFile &&
              !m.gone &&
              m.tick.index < 2 &&
              (l.attempts[m.id] ?? 0) < 3,
        )
        .firstOrNull;
    if (m == null) return;
    l.sending = m.id;
    l.attempts[m.id] = (l.attempts[m.id] ?? 0) + 1;
    _json(l, _wire(m));
    try {
      final payload = await radio.sendFile(l.ep, m.path);
      l.payload = payload;
      _json(l, {'t': 'file', 'id': m.id, 'p': payload});
      progress[m.id] = 0;
      onChange();
    } catch (_) {
      l.attempts[m.id] = 3; // the file is gone; do not block the others
      l.sending = null;
      _pumpFiles(l);
    }
  }

  void _markRead(String peer) {
    final p = peers[peer];
    if (p == null) return;
    if (p.unread > 0) {
      p.unread = 0;
      _save();
    }
    final l = _linkOf(peer);
    final last = messages(
      peer,
    ).where((m) => !m.mine && m.kind != Kind.call).lastOrNull;
    if (l != null && last != null) _json(l, {'t': 'read', 'id': last.id});
  }

  // ---- incoming data ----

  void _json(_Link l, Map<String, dynamic> j) {
    final body = utf8.encode(jsonEncode(j));
    radio.send(
      l.ep,
      Uint8List(body.length + 1)
        ..[0] = 0x4a
        ..setAll(1, body),
    );
  }

  void received(String ep, Uint8List data) {
    final l = _links[ep];
    if (l == null || data.isEmpty) return;
    if (data[0] == 0x41) {
      if (l.ready && call?.peer == l.peer && call?.state == CallState.active) {
        onSpeech(Uint8List.sublistView(data, 1));
      }
      return;
    }
    if (data[0] != 0x4a) return;
    try {
      final j = jsonDecode(utf8.decode(Uint8List.sublistView(data, 1)));
      if (j is Map<String, dynamic>) _onJson(l, j);
    } on FormatException {
      return; // not ours, or damaged
    } on TypeError {
      return;
    } on ArgumentError {
      return;
    }
  }

  void _onJson(_Link l, Map<String, dynamic> j) {
    final type = j['t'] as String;
    if (type == 'hello') return _onHello(l, j);
    if (l.peer == null) return;
    if (type == 'key') return _onKeyState(l, j);
    if (type == 'proof') return _onProof(l, j);
    if (!l.ready) return;
    final peer = l.peer!;
    switch (type) {
      case 'msg':
        _onMsg(l, j);
      case 'file':
        final f = _incoming.putIfAbsent(j['p'] as int, _Incoming.new);
        f.ep = l.ep;
        f.msgId = j['id'] as String;
        progress[f.msgId!] = 0;
        _finishIncoming(l, j['p'] as int);
      case 'ack':
        final m = messages(
          peer,
        ).where((m) => m.mine && m.id == j['id']).firstOrNull;
        if (m == null) return;
        _update(peer, m, tick: Tick.delivered);
        progress.remove(m.id);
        if (l.sending == m.id) {
          final p = l.payload;
          l.sending = null;
          l.payload = null;
          if (p != null) radio.cancel(p);
          _pumpFiles(l);
        }
      case 'read':
        final all = messages(peer);
        final upTo = all.indexWhere((m) => m.mine && m.id == j['id']);
        for (final m in all.take(upTo + 1)) {
          if (m.mine && m.tick == Tick.delivered) {
            _update(peer, m, tick: Tick.read);
          }
        }
      case 'typing':
        _stopTyping(peer);
        _typing[peer] = Timer(const Duration(seconds: 5), () {
          _stopTyping(peer);
          onChange();
        });
      case 'del':
        final m = messages(
          peer,
        ).where((m) => !m.mine && m.id == j['id']).firstOrNull;
        if (m != null) {
          _forget(peer, [m]);
          m
            ..gone = true
            ..text = ''
            ..path = '';
          _update(peer, m);
        }
        _json(l, {'t': 'ack', 'id': j['id'] as String});
      case 'face':
        _onFace(l, j['h'] as String);
      case 'faceAsk':
        _sendFace(l);
      case 'facePart':
        _onFacePart(l, j);
      case 'call':
        _onCall(l, j['a'] as String, j['id'] as String);
    }
    onChange();
  }

  void _onMsg(_Link l, Map<String, dynamic> j) {
    final peer = l.peer!, mid = j['id'] as String;
    if (!_idShape.hasMatch(mid)) return;
    final known = messages(peer).where((m) => m.id == mid).firstOrNull;
    if (known != null) {
      if (!known.mine &&
          (!known.isFile || known.path.isNotEmpty || known.gone)) {
        _json(l, {'t': 'ack', 'id': mid});
      }
      return;
    }
    final kind = Kind.values.byName(j['k'] as String);
    if (kind == Kind.call) return;
    final m = Msg(
      id: mid,
      mine: false,
      kind: kind,
      at: DateTime.now(),
      text: kind == Kind.text ? j['x'] as String : safeName(j['x'] as String),
      size: j['s'] as int,
      seconds: j['d'] as int? ?? 0,
      quote: String.fromCharCodes((j['q'] as String? ?? '').runes.take(120)),
      quoteMine: j.containsKey('q') && j['qm'] != true,
    );
    _stopTyping(peer);
    _add(peer, m);
    if (!m.isFile) {
      _json(l, {'t': 'ack', 'id': mid});
      if (openChat == peer) _markRead(peer);
    }
    _notify(peer, m);
  }

  // ---- making sure it is the same phone as last time ----

  void _onHello(_Link l, Map<String, dynamic> j) {
    final pid = j['id'] as String;
    if (l.peer != null || !_idShape.hasMatch(pid) || pid == id) return;
    if (isBlocked(pid)) return _drop(l);
    final n = _cleanName(j['name'] as String);
    l.peer = pid;
    final p = peers.putIfAbsent(pid, () => Peer(id: pid, name: n));
    l.keyState = p.key.isEmpty ? 0 : (p.keyConfirmed ? 2 : 1);
    _json(l, {'t': 'key', 's': l.keyState});
    _peerHello[l.ep] = (n, j['n'] as String, j['h'] as String);
  }

  final _peerHello = <String, (String, String, String)>{};

  void _onKeyState(_Link l, Map<String, dynamic> j) {
    final theirs = j['s'] as int, p = peers[l.peer!]!;
    final (_, nonce, half) = _peerHello[l.ep]!;
    if (l.keyState == 0 || theirs == 0) {
      if (l.keyState == 2 || theirs == 2) return _drop(l); // someone else
      final parts = [l.half, half]..sort();
      p.key = sha256.convert(utf8.encode(parts.join())).toString();
      p.keyConfirmed = false;
      _save();
    }
    _json(l, {'t': 'proof', 'p': _proof(p.key, nonce, id)});
  }

  static String _proof(String key, String nonce, String who) => Hmac(
    sha256,
    utf8.encode(key),
  ).convert(utf8.encode('$nonce$who')).toString();

  void _onProof(_Link l, Map<String, dynamic> j) {
    final p = peers[l.peer!]!;
    if (l.ready || p.key.isEmpty) return;
    if (j['p'] != _proof(p.key, l.nonce, p.id)) {
      if (!p.keyConfirmed) p.key = '';
      _save();
      return _drop(l);
    }
    final said = _peerHello.remove(l.ep)!.$1;
    if (!p.keyConfirmed) p.name = said; // names never change afterwards
    p.keyConfirmed = true;
    _save();
    for (final old in _links.values.toList()) {
      if (old != l && old.peer == p.id) _drop(old);
    }
    l.ready = true;
    // A photo would hold up messages for half a minute on the slow link.
    if (face.isNotEmpty && !l.far) _json(l, {'t': 'face', 'h': face});
    nearby[p.id]
      ?..connectingSince = null
      ..tries = 0;
    for (final m in messages(p.id).toList()) {
      _deliver(l, m);
    }
    if (openChat == p.id || p.unread == 0) _markRead(p.id);
    _followChat();
    onChange();
  }

  // ---- files ----

  void incomingFile(String ep, int payload, String uri) {
    _incoming.putIfAbsent(payload, _Incoming.new)
      ..ep = ep
      ..uri = uri;
    final l = _links[ep];
    if (l != null) _finishIncoming(l, payload);
  }

  void transfer(String ep, int payload, Transfer state, int done, int total) {
    final l = _links[ep];
    if (l == null) return;
    if (l.payload == payload) {
      final mid = l.sending!;
      if (state == Transfer.running) {
        progress[mid] = total > 0 ? done / total : 0;
      } else {
        progress.remove(mid);
        l.payload = null;
        l.sending = null;
        if (state == Transfer.done) {
          l.attempts[mid] = 3; // now only the "delivered" reply is missing
          final m = messages(l.peer!).where((m) => m.id == mid).firstOrNull;
          if (m != null) _update(l.peer!, m, tick: Tick.sent);
          _pumpFiles(l);
        }
      }
      onChange();
      return;
    }
    final f = _incoming[payload];
    if (f == null) return;
    if (state == Transfer.running) {
      if (f.msgId != null && total > 0) progress[f.msgId!] = done / total;
    } else if (state == Transfer.done) {
      f.done = true;
      _finishIncoming(l, payload);
    } else {
      _incoming.remove(payload);
      progress.remove(f.msgId);
    }
    onChange();
  }

  Future<void> _finishIncoming(_Link l, int payload) async {
    final f = _incoming[payload];
    if (f == null || !f.done || f.uri == null || f.msgId == null) return;
    _incoming.remove(payload);
    final peer = l.peer!;
    final m = messages(
      peer,
    ).where((m) => !m.mine && m.id == f.msgId).firstOrNull;
    if (m == null || m.path.isNotEmpty || m.gone) return;
    final dest = store.mediaPath('${m.id}_${m.text}');
    final ok = await radio.saveIncoming(f.uri!, dest);
    progress.remove(m.id);
    if (ok && (m.gone || !messages(peer).contains(m))) {
      store.dropMedia(dest); // deleted while it was being copied
    } else if (ok) {
      m.path = dest;
      _update(peer, m);
      final now = _linkOf(peer);
      if (now != null) _json(now, {'t': 'ack', 'id': m.id});
      if (openChat == peer) _markRead(peer);
    }
    onChange();
  }

  /// A name from another phone must never be able to point outside our folder.
  static String safeName(String raw) {
    var n = raw.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');
    n = n.replaceFirst(RegExp(r'^\.+'), '').trim();
    if (n.isEmpty) n = 'file';
    if (n.length <= 60) return n;
    final dot = n.lastIndexOf('.');
    final ext = dot > 0 && n.length - dot <= 10 ? n.substring(dot) : '';
    return String.fromCharCodes(n.runes.take(40)) + ext;
  }

  static String _cleanName(String raw) {
    final n = raw.replaceAll(RegExp(r'[\x00-\x1f]'), ' ').trim();
    return n.isEmpty ? '?' : String.fromCharCodes(n.runes.take(24));
  }
}
