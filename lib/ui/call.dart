import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../l10n/s.dart';
import '../services/app.dart';
import 'chat.dart' show duration;
import 'theme.dart';

/// Lies over everything while a call rings or runs.
class CallLayer extends StatefulWidget {
  const CallLayer(this.app, {super.key});
  final App app;
  @override
  State<CallLayer> createState() => _CallLayerState();
}

class _CallLayerState extends State<CallLayer> {
  late final _tick = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app, e = app.engine, c = e.call, s = S.of(context);
    if (c == null) return const SizedBox.shrink();
    final name = e.nameOf(c.peer);
    final status = switch (c.state) {
      CallState.outgoing => s.calling,
      CallState.incoming => s.incomingCall,
      CallState.active => duration(
        DateTime.now().difference(c.since!).inSeconds,
      ),
    };
    return Material(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF12295C), C.ink],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: Column(
              children: [
                const Spacer(),
                Avatar(c.peer, name, photo: e.faceOf(c.peer), size: 132),
                const SizedBox(height: 28),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  status,
                  style: TextStyle(
                    fontSize: 18,
                    color: c.state == CallState.active ? C.mint : C.soft,
                  ),
                ),
                const Spacer(flex: 2),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: c.state == CallState.incoming
                      ? [
                          _Round('hangup', s.decline, C.red, e.endCall),
                          _Round(
                            'call',
                            s.accept,
                            const Color(0xFF0E9F92),
                            () async {
                              if (await app.askMicrophone()) e.acceptCall();
                            },
                          ),
                        ]
                      : [
                          _Round(
                            'mute',
                            s.mute,
                            app.audio.muted ? C.blue : C.raised,
                            () => setState(
                              () => app.audio.muted = !app.audio.muted,
                            ),
                          ),
                          _Round('hangup', s.end, C.red, e.endCall),
                          _Round(
                            'speaker',
                            s.speaker,
                            app.audio.speaker ? C.blue : C.raised,
                            c.state == CallState.active
                                ? () async {
                                    await app.audio.setSpeaker(
                                      !app.audio.speaker,
                                    );
                                    if (mounted) setState(() {});
                                  }
                                : null,
                          ),
                        ],
                ),
                const SizedBox(height: 48),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Round extends StatelessWidget {
  const _Round(this.icon, this.label, this.color, this.onTap);
  final String icon, label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 104,
    child: Column(
      children: [
        IconButton.filled(
          onPressed: onTap,
          tooltip: null,
          style: IconButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            fixedSize: const Size.square(72),
          ),
          icon: Pic(icon, size: 32),
        ),
        const SizedBox(height: 10),
        Text(label, textAlign: TextAlign.center),
      ],
    ),
  );
}
