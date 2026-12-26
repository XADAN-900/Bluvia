import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../l10n/s.dart';
import '../services/app.dart';
import 'theme.dart';

Future<void> showProfile(BuildContext context, App app) =>
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: C.panel,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _Profile(app),
    );

/// Shows a chosen photo first; it only counts once it is saved.
class _Profile extends StatefulWidget {
  const _Profile(this.app);
  final App app;
  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  static const _size = 200.0;
  Uint8List? _preview;

  Future<void> _choose() async {
    final png = await widget.app.choosePhoto();
    if (png != null && mounted) setState(() => _preview = png);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.app.engine, m = MaterialLocalizations.of(context);
    final preview = _preview;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
            const SizedBox(height: 16),
            Text(
              e.name,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: preview == null ? C.blue : C.raised,
              ),
              onPressed: _choose,
              icon: const Pic('photo'),
              label: Text(S.of(context).photo),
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
                        Navigator.pop(context);
                      },
                      child: Text(m.saveButtonLabel),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
