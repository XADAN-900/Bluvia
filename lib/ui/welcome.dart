import 'package:flutter/material.dart';

import '../l10n/s.dart';
import '../services/app.dart';
import 'theme.dart';

class WelcomePage extends StatefulWidget {
  const WelcomePage(this.app, {super.key});
  final App app;
  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  final _name = TextEditingController();

  void _go() {
    final n = _name.text.trim();
    if (n.isNotEmpty) widget.app.rename(n);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                children: [
                  Image.asset('assets/logo.png', width: 128),
                  const SizedBox(height: 20),
                  const Text(
                    'Bluvia',
                    style: TextStyle(fontSize: 40, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    s.welcome,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 17,
                      height: 1.4,
                      color: C.soft,
                    ),
                  ),
                  const SizedBox(height: 40),
                  TextField(
                    controller: _name,
                    maxLength: 20,
                    textAlign: TextAlign.center,
                    textCapitalization: TextCapitalization.words,
                    style: const TextStyle(fontSize: 18),
                    decoration: InputDecoration(
                      hintText: s.yourName,
                      counterText: '',
                    ),
                    onSubmitted: (_) => _go(),
                  ),
                  const SizedBox(height: 14),
                  ValueListenableBuilder(
                    valueListenable: _name,
                    builder: (context, v, _) => SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: v.text.trim().isEmpty ? null : _go,
                        child: Text(
                          MaterialLocalizations.of(context).continueButtonLabel,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
