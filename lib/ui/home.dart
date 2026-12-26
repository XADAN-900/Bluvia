import 'package:flutter/material.dart';

import '../core/engine.dart';
import '../core/models.dart';
import '../l10n/s.dart';
import '../services/app.dart';
import 'chat.dart';
import 'settings.dart';
import 'theme.dart';

String clock(BuildContext context, DateTime t) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(t),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

class HomePage extends StatefulWidget {
  const HomePage(this.app, {super.key});
  final App app;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late int _tab = widget.app.engine.chats.isEmpty ? 1 : 0;

  void _open(String peer, String name) => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => ChatPage(widget.app, peer, name)),
  );

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final e = widget.app.engine;
        final unread = e.chats.fold(0, (n, p) => n + p.unread);
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: 68,
            titleSpacing: 16,
            title: Row(
              children: [
                Image.asset('assets/logo.png', width: 34),
                const SizedBox(width: 10),
                const Text(
                  'Bluvia',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: s.settings,
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsPage(widget.app),
                  ),
                ),
                icon: Avatar(e.id, e.name, photo: e.myFace, size: 38),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: Column(
            children: [
              Trouble(widget.app),
              _Sos(widget.app, _open),
              Expanded(
                child: _tab == 0
                    ? _Chats(e, _open)
                    : _Nearby(widget.app, _open),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: unread > 0,
                  backgroundColor: C.mint,
                  textColor: C.ink,
                  label: Text('$unread'),
                  child: const Pic('chats', color: C.soft),
                ),
                selectedIcon: const Pic('chats', color: C.sky),
                label: s.chats,
              ),
              NavigationDestination(
                icon: const Pic('nearby', color: C.soft),
                selectedIcon: const Pic('nearby', color: C.sky),
                label: s.nearby,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Asks first: a false alarm costs others time.
class _SosButton extends StatelessWidget {
  const _SosButton(this.app);
  final App app;

  @override
  Widget build(BuildContext context) => app.engine.sos
      ? const SizedBox.shrink()
      : OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: C.red,
            side: const BorderSide(color: C.red, width: 1.5),
            minimumSize: const Size(0, 50),
            padding: const EdgeInsets.symmetric(horizontal: 28),
          ),
          onPressed: () async {
            final ok = await confirm(
              context,
              title: 'SOS',
              body: S.of(context).sosHint,
              action: 'SOS',
              icon: 'sos',
            );
            if (!ok || await app.setSos(true) || !context.mounted) return;
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(S.of(context).bluetoothOff)));
          },
          icon: const Pic('sos'),
          label: const Text('SOS'),
        );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  String? body,
  required String action,
  required String icon,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: C.panel,
        icon: Pic(icon, size: 40, color: C.red),
        title: Text(title),
        content: body == null
            ? null
            : Text(body, style: const TextStyle(height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: C.red),
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// My own running signal, and everyone whose signal arrives here.
class _Sos extends StatelessWidget {
  const _Sos(this.app, this.open);
  final App app;
  final void Function(String, String) open;

  @override
  Widget build(BuildContext context) {
    final e = app.engine, s = S.of(context);
    final heard = e.distress.values.toList()
      ..sort((a, b) => b.rssi.compareTo(a.rssi));
    return Column(
      children: [
        if (e.sos)
          _card(
            icon: 'sos',
            title: 'SOS',
            body: s.sosHint,
            trailing: TextButton(
              style: TextButton.styleFrom(foregroundColor: C.text),
              onPressed: () => app.setSos(false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
          ),
        for (final d in heard.take(3))
          _card(
            icon: 'sos',
            title: 'SOS: ${d.name}',
            body: s.needsHelp,
            trailing: Padding(
              padding: const EdgeInsetsDirectional.only(end: 12),
              child: _Bars(d.bars),
            ),
            onTap: switch (e.personBehind(d)) {
              final String id => () => open(id, d.name),
              null => null,
            },
          ),
      ],
    );
  }

  Widget _card({
    required String icon,
    required String title,
    required String body,
    required Widget trailing,
    VoidCallback? onTap,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
    child: Material(
      color: const Color(0xFF4A1220),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 4, 12),
          child: Row(
            children: [
              Pic(icon, size: 30, color: C.red),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      body,
                      style: const TextStyle(fontSize: 13, height: 1.3),
                    ),
                  ],
                ),
              ),
              trailing,
            ],
          ),
        ),
      ),
    ),
  );
}

/// Signal strength: more bars, closer by.
class _Bars extends StatelessWidget {
  const _Bars(this.level);
  final int level;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      for (var i = 1; i <= 5; i++)
        Container(
          width: 6,
          height: 6.0 + i * 5,
          margin: const EdgeInsetsDirectional.only(start: 3),
          decoration: BoxDecoration(
            color: i <= level ? C.mint : Colors.white24,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
    ],
  );
}

/// Says what is in the way and offers the one button that fixes it.
class Trouble extends StatelessWidget {
  const Trouble(this.app, {super.key});
  final App app;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final (icon, text, label, act) = switch (app.ready) {
      Ready.needsPermission => (
        'shield',
        s.permissions,
        s.allow,
        app.askPermissions,
      ),
      Ready.bluetoothOff => (
        'bluetooth',
        s.bluetoothOff,
        s.turnOnBluetooth,
        app.turnOnBluetooth,
      ),
      Ready.locationOff => ('location', s.locationOff, s.retry, app.check),
      Ready.failed => ('nearby', s.searchingHint, s.retry, app.check),
      _ => ('', '', '', app.check),
    };
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Material(
        color: C.raised,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: act,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Pic(icon, size: 28, color: C.mint),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(text, style: const TextStyle(height: 1.35)),
                      const SizedBox(height: 4),
                      Text(
                        label,
                        style: const TextStyle(
                          color: C.sky,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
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
}

class _Empty extends StatelessWidget {
  const _Empty(this.picture, this.title, this.hint, {this.action});
  final Widget picture;
  final Widget? action;
  final String title, hint;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Column(
        children: [
          picture,
          const SizedBox(height: 24),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, height: 1.4, color: C.soft),
          ),
          if (action != null) ...[const SizedBox(height: 24), action!],
        ],
      ),
    ),
  );
}

class _Chats extends StatelessWidget {
  const _Chats(this.e, this.open);
  final Engine e;
  final void Function(String, String) open;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context), chats = e.chats;
    if (chats.isEmpty) {
      return _Empty(
        const Pic('chats', size: 88, color: C.blue),
        s.noChats,
        s.noChatsHint,
      );
    }
    return ListView.builder(
      itemCount: chats.length,
      itemBuilder: (context, i) {
        final p = chats[i], m = p.last;
        final today = DateUtils.isSameDay(m?.at, DateTime.now());
        final hot = p.unread > 0;
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          onTap: () => open(p.id, p.name),
          leading: Avatar(
            p.id,
            p.name,
            photo: e.faceOf(p.id),
            online: e.isConnected(p.id),
          ),
          title: Text(
            e.nameOf(p.id),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Row(
              children: [
                if (e.isTyping(p.id))
                  Text(s.typing, style: const TextStyle(color: C.mint))
                else if (m != null) ...[
                  if (m.mine && m.kind != Kind.call && !m.gone) ...[
                    TickMark(m.tick),
                    const SizedBox(width: 4),
                  ],
                  if (m.kind != Kind.text || m.gone) ...[
                    Pic(
                      kindIcon(m),
                      size: 16,
                      color: m.missed ? C.red : C.soft,
                    ),
                    const SizedBox(width: 5),
                  ],
                  Expanded(
                    child: Text(
                      kindText(s, m),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: hot ? C.text : C.soft),
                    ),
                  ),
                ],
              ],
            ),
          ),
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                m == null
                    ? ''
                    : today
                    ? clock(context, m.at)
                    : MaterialLocalizations.of(
                        context,
                      ).formatShortMonthDay(m.at),
                style: TextStyle(fontSize: 12, color: hot ? C.mint : C.soft),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (p.blocked) const Pic('block', size: 16, color: C.soft),
                  if (p.muted) const Pic('belloff', size: 16, color: C.soft),
                  if (hot) ...[
                    const SizedBox(width: 6),
                    Badge(
                      backgroundColor: p.muted ? C.soft : C.mint,
                      textColor: C.ink,
                      label: Text('${p.unread}'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Nearby extends StatelessWidget {
  const _Nearby(this.app, this.open);
  final App app;
  final void Function(String, String) open;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context), e = app.engine, people = e.people;
    final on = e.scanning;
    final button = FilledButton.icon(
      style: FilledButton.styleFrom(backgroundColor: on ? C.raised : C.blue),
      onPressed: app.toggleScan,
      icon: Pic(on ? 'stop' : 'nearby'),
      label: Text(on ? s.stopScan : s.tapToScan, textAlign: TextAlign.center),
    );
    if (people.isEmpty) {
      return _Empty(
        Radar(size: 220, active: on),
        on
            ? s.searching
            : e.nobodyFound
            ? s.noOneFound
            : s.nearby,
        s.searchingHint,
        action: Column(
          children: [button, const SizedBox(height: 12), _SosButton(app)],
        ),
      );
    }
    return ListView.builder(
      itemCount: people.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                children: [
                  Radar(size: 150, active: on),
                  const SizedBox(height: 8),
                  button,
                  const SizedBox(height: 10),
                  _SosButton(app),
                ],
              ),
            ),
          );
        }
        final p = people[i - 1], linked = e.isConnected(p.id);
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          onTap: () => open(p.id, p.name),
          leading: Avatar(p.id, p.name, photo: e.faceOf(p.id), online: linked),
          title: Text(
            e.nameOf(p.id),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            linked ? s.connected : s.nearby,
            style: TextStyle(color: linked ? C.mint : C.soft),
          ),
          trailing: const Pic('chats', color: C.sky),
        );
      },
    );
  }
}

class Radar extends StatefulWidget {
  const Radar({super.key, required this.size, required this.active});
  final double size;
  final bool active;
  @override
  State<Radar> createState() => _RadarState();
}

class _RadarState extends State<Radar> with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(Radar old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final go = widget.active && !MediaQuery.disableAnimationsOf(context);
    if (go && !_spin.isAnimating) _spin.repeat();
    if (!go) _spin.stop();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _Rings(_spin),
      child: SizedBox.square(
        dimension: widget.size,
        child: Center(
          child: Image.asset('assets/logo.png', width: widget.size * .3),
        ),
      ),
    ),
  );
}

class _Rings extends CustomPainter {
  _Rings(this.t) : super(repaint: t);
  final Animation<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2, c = Offset(r, r);
    for (var i = 0; i < 3; i++) {
      final f = (t.value + i / 3) % 1;
      final color = Color.lerp(C.blue, C.mint, f)!;
      canvas.drawCircle(
        c,
        r * (.3 + .7 * f),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color.withValues(alpha: (1 - f) * .8),
      );
    }
  }

  @override
  bool shouldRepaint(_Rings old) => false;
}
