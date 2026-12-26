import 'package:flutter/material.dart';

import '../l10n/s.dart';
import '../services/app.dart';
import 'home.dart' show Trouble;
import 'theme.dart';

class WelcomePage extends StatefulWidget {
  const WelcomePage(this.app, {super.key});
  final App app;
  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  final _name = TextEditingController();

  bool _busy = false, _tried = false, _taken = false;

  Future<void> _go() async {
    final n = _name.text.trim();
    if (n.isEmpty || _busy) return;
    setState(() => _busy = true);
    final ok = await widget.app.claimName(n);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _tried = true;
      _taken = ok == false;
    });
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
                  Image.asset('assets/logo.png', width: 96),
                  const SizedBox(height: 14),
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
                  const SizedBox(height: 32),
                  if (_tried) Trouble(widget.app),
                  Semantics(
                    button: true,
                    label: s.photo,
                    child: GestureDetector(
                      onTap: widget.app.pickFace,
                      child: widget.app.engine.myFace == null
                          ? const CircleAvatar(
                              radius: 52,
                              backgroundColor: C.raised,
                              child: Pic('photo', size: 40, color: C.mint),
                            )
                          : Avatar(
                              widget.app.engine.id,
                              _name.text,
                              photo: widget.app.engine.myFace,
                              size: 104,
                            ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _name,
                    enabled: !_busy,
                    onChanged: (_) {
                      if (_taken) setState(() => _taken = false);
                    },
                    maxLength: 20,
                    textAlign: TextAlign.center,
                    textCapitalization: TextCapitalization.words,
                    style: const TextStyle(fontSize: 18),
                    decoration: InputDecoration(
                      hintText: s.yourName,
                      counterText: '',
                      errorText: _taken ? s.nameTaken : null,
                      helperText: _busy ? s.searching : s.nameFixed,
                      helperMaxLines: 3,
                      errorMaxLines: 3,
                    ),
                    onSubmitted: (_) => _go(),
                  ),
                  const SizedBox(height: 14),
                  ValueListenableBuilder(
                    valueListenable: _name,
                    builder: (context, v, _) => SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _busy || v.text.trim().isEmpty ? null : _go,
                        child: _busy
                            ? const SizedBox.square(
                                dimension: 24,
                                child: CircularProgressIndicator(
                                  color: C.mint,
                                  strokeWidth: 3,
                                ),
                              )
                            : Text(
                                MaterialLocalizations.of(
                                  context,
                                ).continueButtonLabel,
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
