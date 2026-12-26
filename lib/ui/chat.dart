import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:open_filex/open_filex.dart';

import '../core/models.dart';
import '../l10n/s.dart';
import '../services/app.dart';
import 'home.dart' show clock;
import 'theme.dart';

String kindIcon(Msg m) => switch (m.kind) {
  Kind.photo => 'photo',
  Kind.video => 'video',
  Kind.call => m.missed ? 'missed' : 'call',
  _ => 'file',
};

String kindText(S s, Msg m) => switch (m.kind) {
  Kind.text || Kind.file => m.text,
  Kind.photo => s.photo,
  Kind.video => s.video,
  Kind.call => m.missed ? s.missedCall : s.voiceCall,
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
    widget.app.engine.sendText(widget.peer, t);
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
                Avatar(widget.peer, widget.name,
                    photo: e.faceOf(widget.peer), size: 40, online: linked),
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
                        linked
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
              const SizedBox(width: 4),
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
                    final newDay = before == null ||
                        !DateUtils.isSameDay(before.at, m.at);
                    return Column(
                      key: ValueKey(m.id),
                      children: [
                        if (newDay) _Day(m.at),
                        _Bubble(
                          m,
                          first: newDay || before.mine != m.mine,
                          progress: e.progress[m.id],
                          onTap: m.isFile ? () => _open(m) : null,
                        ),
                      ],
                    );
                  },
                ),
              ),
              _composer(s),
            ],
          ),
        );
      },
    );
  }

  Widget _composer(S s) => Container(
    color: C.panel,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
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
              builder: (context, v, _) => IconButton.filled(
                tooltip: s.message,
                onPressed: v.text.trim().isEmpty ? null : _send,
                icon: const Pic('send', size: 22),
              ),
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

class _Bubble extends StatelessWidget {
  const _Bubble(this.m, {required this.first, this.progress, this.onTap});
  final Msg m;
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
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
                      if (m.mine && m.kind != Kind.call) ...[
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

  Widget _content(BuildContext context, Color faint) {
    final s = S.of(context);
    if (m.kind == Kind.text) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 3),
        child: SelectableText(
          m.text,
          style: const TextStyle(fontSize: 16, height: 1.35),
        ),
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(S.of(context).cantOpen)));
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
