import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:open_filex/open_filex.dart';

import '../core/models.dart';
import '../l10n/s.dart';
import '../services/app.dart';
import 'home.dart' show clock, confirm;
import 'theme.dart';

String kindIcon(Msg m) => m.gone
    ? 'block'
    : switch (m.kind) {
        Kind.voice => 'mic',
        Kind.photo => 'photo',
        Kind.video => 'video',
        Kind.call => m.missed ? 'missed' : 'call',
        _ => 'file',
      };

String kindText(S s, Msg m) => m.gone
    ? s.messageDeleted
    : switch (m.kind) {
        Kind.voice => s.voiceMessage,
        Kind.text || Kind.file => m.text,
        Kind.photo => s.photo,
        Kind.video => s.video,
        Kind.call => m.missed ? s.missedCall : s.voiceCall,
      };

String quoteText(S s, String quote) => switch (quote) {
  '\u0001photo' => s.photo,
  '\u0001video' => s.video,
  '\u0001voice' => s.voiceMessage,
  _ => quote,
};

String sizeText(int bytes) => bytes < 1024 * 1024
    ? '${(bytes / 1024).ceil()} KB'
    : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

String duration(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

class TickMark extends StatelessWidget {
  const TickMark(this.tick, {super.key, this.color = C.soft});
  final Tick tick;
  final Color color;

  @override
  Widget build(BuildContext context) => Pic(
    switch (tick) {
      Tick.waiting => 'wait',
      Tick.sent => 'sent',
      _ => 'delivered',
    },
    size: 15,
    color: tick == Tick.read ? C.mint : color,
  );
}

class ChatPage extends StatefulWidget {
  const ChatPage(this.app, this.peer, this.name, {super.key});
  final App app;
  final String peer, name;
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  Msg? _replyTo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.app.openChat(widget.peer, widget.name);
    });
  }

  @override
  void dispose() {
    widget.app.engine.close(widget.peer);
    widget.app.voice.finish(keep: false);
    _input.dispose();
    super.dispose();
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  void _send() {
    final t = _input.text.trim();
    if (t.isEmpty) return;
    _input.clear();
    widget.app.engine.sendText(widget.peer, t, replyTo: _replyTo);
    if (_replyTo != null) setState(() => _replyTo = null);
  }

  Future<void> _record() async {
    if (widget.app.engine.call != null) return;
    if (await widget.app.askMicrophone()) await widget.app.voice.start();
  }

  Future<void> _sendVoice() async {
    final done = await widget.app.voice.finish();
    if (done == null) return;
    final (path, seconds) = done;
    widget.app.engine.sendFile(
      widget.peer,
      path,
      'voice.m4a',
      Kind.voice,
      seconds: seconds,
    );
  }

  Future<void> _menu(String choice) async {
    final e = widget.app.engine, s = S.of(context), peer = widget.peer;
    final name = e.nameOf(peer, widget.name);
    switch (choice) {
      case 'mute':
        e.setMuted(peer, !(e.peers[peer]?.muted ?? false));
      case 'clear':
        if (await confirm(
          context,
          title: s.clearChat,
          body: name,
          action: s.clearChat,
          icon: 'clear',
        )) {
          e.clearChat(peer);
        }
      case 'block':
        if (e.isBlocked(peer)) {
          e.setBlocked(peer, false);
        } else if (await confirm(
          context,
          title: s.block,
          body: name,
          action: s.block,
          icon: 'block',
        )) {
          e.setBlocked(peer, true);
        }
      case 'delete':
        final label = MaterialLocalizations.of(context).deleteButtonTooltip;
        if (await confirm(
              context,
              title: label,
              body: name,
              action: label,
              icon: 'trash',
            ) &&
            mounted) {
          Navigator.pop(context);
          e.clearChat(peer, remove: true);
        }
    }
  }

  /// What a long press on a message offers.
  Future<void> _options(Msg m) async {
    final s = S.of(context), l = MaterialLocalizations.of(context);
    final e = widget.app.engine;
    final canSend = !e.isBlocked(widget.peer);
    final talk = m.kind != Kind.call && !m.gone;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: C.panel,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (id, icon, label, show) in [
                ('reply', 'reply', s.reply, talk && canSend),
                ('copy', 'copy', l.copyButtonLabel, talk && !m.isFile),
                (
                  'forward',
                  'forward',
                  s.forward,
                  talk && (!m.isFile || m.path.isNotEmpty),
                ),
                ('delete', 'trash', l.deleteButtonTooltip, true),
                ('all', 'trash', s.deleteForEveryone, talk && m.mine),
              ])
                if (show)
                  ListTile(
                    leading: Pic(icon, color: icon == 'trash' ? C.red : C.sky),
                    title: Text(label),
                    onTap: () => Navigator.pop(context, id),
                  ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'reply':
        setState(() => _replyTo = m);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.text));
      case 'forward':
        final to = await _pickChat();
        if (to != null) e.forward(m, to);
      case 'delete':
        e.deleteMessage(widget.peer, m);
      case 'all':
        e.deleteMessage(widget.peer, m, forEveryone: true);
    }
  }

  Future<String?> _pickChat() {
    final e = widget.app.engine;
    final all = e.chats.where((p) => !p.blocked).toList();
    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: C.panel,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final p in all)
              ListTile(
                leading: Avatar(p.id, p.name, photo: e.faceOf(p.id), size: 42),
                title: Text(e.nameOf(p.id)),
                onTap: () => Navigator.pop(context, p.id),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _call() async {
    final e = widget.app.engine;
    if (!e.isConnected(widget.peer)) return _say(S.of(context).notNearby);
    if (await widget.app.askMicrophone()) e.startCall(widget.peer);
  }

  Future<void> _attach() async {
    final s = S.of(context);
    final kind = await showModalBottomSheet<Kind>(
      context: context,
      backgroundColor: C.panel,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
          child: Row(
            children: [
              for (final (k, icon, label, color) in [
                (Kind.photo, 'photo', s.photo, C.blue),
                (Kind.video, 'video', s.video, const Color(0xFF1477B8)),
                (Kind.file, 'file', s.file, const Color(0xFF0E8F84)),
              ])
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => Navigator.pop(context, k),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        children: [
                          CircleAvatar(
                            radius: 32,
                            backgroundColor: color,
                            child: Pic(icon, size: 30, color: Colors.white),
                          ),
                          const SizedBox(height: 10),
                          Text(label, textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (kind == null) return;
    final picked = await FilePicker.pickFiles(
      type: switch (kind) {
        Kind.photo => FileType.image,
        Kind.video => FileType.video,
        _ => FileType.any,
      },
    );
    for (final f in picked) {
      final path = f.path;
      if (path == null) continue;
      // The picker's copy may be cleaned up; keep our own until it is sent.
      final e = widget.app.engine;
      final own = e.store.mediaPath(
        '${DateTime.now().microsecondsSinceEpoch}_${f.name.split('/').last}',
      );
      await File(path).copy(own);
      e.sendFile(widget.peer, own, f.name, kind);
    }
    await FilePicker.clearTemporaryFiles();
  }

  Future<void> _open(Msg m) async {
    if (m.path.isEmpty) return;
    if (m.kind == Kind.voice) return widget.app.voice.toggle(m.path);
    if (m.kind == Kind.photo) {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => _PhotoPage(m)),
      );
      return;
    }
    final r = await OpenFilex.open(m.path);
    if (r.type != ResultType.done && mounted) _say(S.of(context).cantOpen);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context), e = widget.app.engine;
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final linked = e.isConnected(widget.peer);
        final all = e.messages(widget.peer);
        return Scaffold(
          appBar: AppBar(
            backgroundColor: C.panel,
            titleSpacing: 0,
            title: Row(
              children: [
                Avatar(
                  widget.peer,
                  widget.name,
                  photo: e.faceOf(widget.peer),
                  size: 40,
                  online: linked,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.nameOf(widget.peer, widget.name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        e.isTyping(widget.peer)
                            ? s.typing
                            : linked
                            ? s.connected
                            : e.isConnecting(widget.peer)
                            ? s.connecting
                            : s.notNearby,
                        style: TextStyle(
                          fontSize: 13,
                          color: linked ? C.mint : C.soft,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: s.voiceCall,
                onPressed: _call,
                icon: Pic('call', color: linked ? C.sky : C.soft),
              ),
              PopupMenuButton<String>(
                icon: const Pic('more', color: C.sky),
                color: C.raised,
                onSelected: _menu,
                itemBuilder: (context) {
                  final p = e.peers[widget.peer];
                  return [
                    for (final (id, icon, label) in [
                      ('mute', p?.muted ?? false ? 'belloff' : 'bell', s.mute),
                      ('clear', 'clear', s.clearChat),
                      (
                        'block',
                        'block',
                        p?.blocked ?? false ? s.unblock : s.block,
                      ),
                      (
                        'delete',
                        'trash',
                        MaterialLocalizations.of(context).deleteButtonTooltip,
                      ),
                    ])
                      PopupMenuItem(
                        value: id,
                        child: Row(
                          children: [
                            Pic(
                              icon,
                              color: id == 'mute' || id == 'clear'
                                  ? C.sky
                                  : C.red,
                            ),
                            const SizedBox(width: 14),
                            Flexible(child: Text(label)),
                            if (id == 'mute' && (p?.muted ?? false)) ...[
                              const SizedBox(width: 10),
                              const Pic('sent', size: 18, color: C.mint),
                            ],
                          ],
                        ),
                      ),
                  ];
                },
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
                  itemCount: all.length,
                  itemBuilder: (context, i) {
                    final at = all.length - 1 - i;
                    final m = all[at];
                    final before = at > 0 ? all[at - 1] : null;
                    final newDay =
                        before == null || !DateUtils.isSameDay(before.at, m.at);
                    return Column(
                      key: ValueKey(m.id),
                      children: [
                        if (newDay) _Day(m.at),
                        _Bubble(
                          m,
                          app: widget.app,
                          other: e.nameOf(widget.peer, widget.name),
                          onHold: () => _options(m),
                          first: newDay || before.mine != m.mine,
                          progress: e.progress[m.id],
                          onTap: m.isFile && !m.gone ? () => _open(m) : null,
                        ),
                      ],
                    );
                  },
                ),
              ),
              if (e.isBlocked(widget.peer))
                Container(
                  color: C.panel,
                  width: double.infinity,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: FilledButton.icon(
                        onPressed: () => e.setBlocked(widget.peer, false),
                        icon: const Pic('block'),
                        label: Text(s.unblock),
                      ),
                    ),
                  ),
                )
              else
                ListenableBuilder(
                  listenable: widget.app.voice,
                  builder: (context, _) =>
                      widget.app.voice.recording ? _recorder(s) : _composer(s),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _recorder(S s) {
    final m = MaterialLocalizations.of(context);
    return Container(
      color: C.panel,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              IconButton(
                tooltip: m.cancelButtonLabel,
                onPressed: () => widget.app.voice.finish(keep: false),
                icon: const Pic('trash', color: C.red),
              ),
              const SizedBox(width: 8),
              const Pic('mic', color: C.red),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  duration(widget.app.voice.seconds),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton.filled(
                tooltip: s.voiceMessage,
                onPressed: _sendVoice,
                icon: const Pic('send', size: 22),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _replyBar(S s, Msg m) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 0, 8),
    child: Row(
      children: [
        Expanded(
          child: _Quote(
            m.mine
                ? widget.app.engine.name
                : widget.app.engine.nameOf(widget.peer, widget.name),
            kindText(s, m),
          ),
        ),
        IconButton(
          tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => setState(() => _replyTo = null),
          icon: const Pic('close', size: 20, color: C.soft),
        ),
      ],
    ),
  );

  Widget _composer(S s) => Container(
    color: C.panel,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_replyTo != null) _replyBar(s, _replyTo!),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: s.file,
                  onPressed: _attach,
                  icon: const Pic('attach', color: C.sky),
                ),
                Expanded(
                  child: TextField(
                    controller: _input,
                    onChanged: (v) {
                      if (v.isNotEmpty) widget.app.engine.typing(widget.peer);
                    },
                    minLines: 1,
                    maxLines: 5,
                    maxLength: 4000,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      hintText: s.message,
                      counterText: '',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ValueListenableBuilder(
                  valueListenable: _input,
                  builder: (context, v, _) {
                    final empty = v.text.trim().isEmpty;
                    return IconButton.filled(
                      tooltip: empty ? s.voiceMessage : s.message,
                      onPressed: empty ? _record : _send,
                      icon: Pic(empty ? 'mic' : 'send', size: 22),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _Day extends StatelessWidget {
  const _Day(this.day);
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final m = MaterialLocalizations.of(context);
    final today = DateUtils.isSameDay(day, DateTime.now());
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: C.raised,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        today ? m.currentDateLabel : m.formatMediumDate(day),
        style: const TextStyle(fontSize: 12, color: C.soft),
      ),
    );
  }
}

class _Quote extends StatelessWidget {
  const _Quote(this.who, this.text);
  final String who, text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 10, 6),
    decoration: const BoxDecoration(
      color: Colors.black26,
      border: BorderDirectional(start: BorderSide(color: C.mint, width: 3)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          who,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: C.mint,
          ),
        ),
        Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14),
        ),
      ],
    ),
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble(
    this.m, {
    required this.app,
    required this.other,
    required this.onHold,
    required this.first,
    this.progress,
    this.onTap,
  });
  final Msg m;
  final App app;
  final String other;
  final VoidCallback onHold;
  final bool first;
  final double? progress;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const round = Radius.circular(20), sharp = Radius.circular(5);
    final faint = m.mine ? Colors.white70 : C.soft;
    final shape = BorderRadiusDirectional.only(
      topStart: !m.mine && first ? sharp : round,
      topEnd: m.mine && first ? sharp : round,
      bottomStart: round,
      bottomEnd: round,
    ).resolve(Directionality.of(context));
    final wide = MediaQuery.sizeOf(context).width * .78;
    return Align(
      alignment: m.mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Container(
        margin: EdgeInsets.only(top: first ? 8 : 3),
        constraints: BoxConstraints(maxWidth: wide.clamp(0, 460)),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: shape,
          color: m.mine ? null : C.raised,
          gradient: m.mine
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [C.blue, Color(0xFF1D4FD8)],
                )
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: onHold,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (m.quote.isNotEmpty && !m.gone)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: _Quote(
                      m.quoteMine ? app.engine.name : other,
                      quoteText(S.of(context), m.quote),
                    ),
                  ),
                _content(context, faint),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 10, 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        clock(context, m.at),
                        style: TextStyle(fontSize: 11, color: faint),
                      ),
                      if (m.mine && m.kind != Kind.call && !m.gone) ...[
                        const SizedBox(width: 4),
                        TickMark(m.tick, color: faint),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _voice(BuildContext context, Color faint) => ListenableBuilder(
    listenable: app.voice,
    builder: (context, _) {
      final v = app.voice;
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 14, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 21,
              backgroundColor: Colors.black26,
              child: progress != null || m.path.isEmpty
                  ? SizedBox.square(
                      dimension: 26,
                      child: CircularProgressIndicator(
                        value: progress ?? 0,
                        color: C.mint,
                        strokeWidth: 3,
                      ),
                    )
                  : Pic(
                      v.isPlaying(m.path) ? 'pause' : 'play',
                      color: Colors.white,
                      label: S.of(context).voiceMessage,
                    ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 120,
              child: LinearProgressIndicator(
                value: v.progressOf(m.path),
                color: C.mint,
                backgroundColor: Colors.white24,
                minHeight: 5,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              duration(m.seconds),
              style: TextStyle(fontSize: 13, color: faint),
            ),
          ],
        ),
      );
    },
  );

  Widget _content(BuildContext context, Color faint) {
    final s = S.of(context);
    if (m.gone) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 14, 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Pic('block', size: 17, color: faint),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                s.messageDeleted,
                style: TextStyle(color: faint, fontStyle: FontStyle.italic),
              ),
            ),
          ],
        ),
      );
    }
    if (m.kind == Kind.voice) return _voice(context, faint);
    if (m.kind == Kind.text) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 3),
        child: Text(m.text, style: const TextStyle(fontSize: 16, height: 1.35)),
      );
    }
    if (m.kind == Kind.photo && m.path.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Image.file(
              File(m.path),
              width: 280,
              height: 280,
              fit: BoxFit.cover,
              cacheWidth: 720,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox(
                width: 280,
                height: 140,
                child: Center(child: Pic('photo', size: 48, color: C.sky)),
              ),
            ),
            if (progress != null)
              CircleAvatar(
                radius: 28,
                backgroundColor: Colors.black54,
                child: CircularProgressIndicator(
                  value: progress,
                  color: C.mint,
                ),
              ),
          ],
        ),
      );
    }
    final detail = switch (m.kind) {
      Kind.call => m.seconds > 0 ? duration(m.seconds) : '',
      _ => sizeText(m.size),
    };
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 12, 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              CircleAvatar(
                radius: 23,
                backgroundColor: m.missed
                    ? C.red.withValues(alpha: .2)
                    : Colors.black26,
                child: Pic(
                  m.kind == Kind.video && m.path.isNotEmpty
                      ? 'play'
                      : kindIcon(m),
                  color: m.missed ? C.red : Colors.white,
                ),
              ),
              if (progress != null)
                SizedBox.square(
                  dimension: 46,
                  child: CircularProgressIndicator(
                    value: progress,
                    color: C.mint,
                    strokeWidth: 3,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kindText(s, m),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (detail.isNotEmpty)
                  Text(detail, style: TextStyle(fontSize: 13, color: faint)),
              ],
            ),
          ),
          if (m.kind == Kind.video && !m.mine && m.path.isNotEmpty) ...[
            const SizedBox(width: 6),
            SaveButton(m),
          ],
        ],
      ),
    );
  }
}

/// Puts a received photo or video in the phone's gallery.
class SaveButton extends StatefulWidget {
  const SaveButton(this.m, {super.key});
  final Msg m;
  @override
  State<SaveButton> createState() => _SaveButtonState();
}

class _SaveButtonState extends State<SaveButton> {
  bool _done = false;

  Future<void> _save() async {
    try {
      if (!await Gal.requestPermission()) return;
      widget.m.kind == Kind.video
          ? await Gal.putVideo(widget.m.path)
          : await Gal.putImage(widget.m.path);
      if (mounted) setState(() => _done = true);
    } on GalException {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(S.of(context).cantOpen)));
      }
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: MaterialLocalizations.of(context).saveButtonLabel,
    onPressed: _done ? null : _save,
    icon: Pic(_done ? 'sent' : 'save', color: _done ? C.mint : Colors.white),
  );
}

class _PhotoPage extends StatelessWidget {
  const _PhotoPage(this.m);
  final Msg m;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      actions: [SaveButton(m), const SizedBox(width: 8)],
    ),
    body: InteractiveViewer(
      maxScale: 6,
      child: Center(child: Image.file(File(m.path))),
    ),
  );
}
