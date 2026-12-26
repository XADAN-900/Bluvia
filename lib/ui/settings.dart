import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/engine.dart';
import '../l10n/s.dart';
import '../services/app.dart';
import 'theme.dart';

/// Profile photo and sounds. A chosen photo is shown first and only counts
/// once it is saved.
class SettingsPage extends StatefulWidget {
  const SettingsPage(this.app, {super.key});
  final App app;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _size = 160.0;
  Uint8List? _preview;

  Future<void> _choose() async {
    final png = await widget.app.choosePhoto();
    if (png != null && mounted) setState(() => _preview = png);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context), e = widget.app.engine;
    final m = MaterialLocalizations.of(context);
    final preview = _preview;
    return Scaffold(
      appBar: AppBar(title: Text(s.settings)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Center(
              child: preview == null
                  ? Avatar(e.id, e.name, photo: e.myFace, size: _size)
                  : ClipOval(
                      child: Image.memory(
                        preview,
                        width: _size,
                        height: _size,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
                    ),
            ),
            const SizedBox(height: 14),
            Text(
              e.name,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: preview == null ? C.blue : C.raised,
              ),
              onPressed: _choose,
              icon: const Pic('photo'),
              label: Text(s.photo),
            ),
            if (preview != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 54),
                        foregroundColor: C.text,
                      ),
                      onPressed: () => setState(() => _preview = null),
                      child: Text(m.cancelButtonLabel),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        e.setFace(preview);
                        setState(() => _preview = null);
                      },
                      child: Text(m.saveButtonLabel),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 28),
            Material(
              color: C.panel,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _toggle('bell', s.notificationSound, Option.messageSound),
                  _toggle('ringing', s.ringtone, Option.ringtone),
                  _toggle('vibrate', s.vibration, Option.vibration),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toggle(String icon, String label, Option option) => SwitchListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
    secondary: Pic(icon, color: C.sky),
    title: Text(label),
    activeTrackColor: C.mint,
    activeThumbColor: C.ink,
    value: widget.app.engine.isOn(option),
    onChanged: (on) => setState(() => widget.app.engine.setOption(option, on)),
  );
}
