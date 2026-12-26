import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'l10n/s.dart';
import 'services/app.dart';
import 'ui/call.dart';
import 'ui/chat.dart';
import 'ui/home.dart';
import 'ui/theme.dart';
import 'ui/welcome.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = await App.create();
  runApp(BluviaApp(app));
  await app.check();
}

class BluviaApp extends StatefulWidget {
  const BluviaApp(this.app, {super.key, this.locale});
  final App app;
  final Locale? locale;
  @override
  State<BluviaApp> createState() => _BluviaAppState();
}

class _BluviaAppState extends State<BluviaApp> {
  final _nav = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    final e = widget.app.engine;
    widget.app.onOpenChat = (peer) {
      final p = e.peers[peer];
      if (p == null || e.openChat == peer || e.call != null) return;
      _nav.currentState
        ?..popUntil((r) => r.isFirst)
        ..push(
          MaterialPageRoute<void>(
            builder: (_) => ChatPage(widget.app, p.id, p.name),
          ),
        );
    };
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Bluvia',
    debugShowCheckedModeBanner: false,
    navigatorKey: _nav,
    theme: buildTheme(),
    locale: widget.locale,
    localizationsDelegates: const [
      S.delegate,
      CupertinoFallback(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: S.supported,
    localeListResolutionCallback: (wanted, _) => S.resolve(wanted),
    builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: C.panel,
      ),
      child: ListenableBuilder(
        listenable: widget.app,
        builder: (context, _) => Stack(
          children: [
            child!,
            if (widget.app.engine.call != null)
              Positioned.fill(child: CallLayer(widget.app)),
          ],
        ),
      ),
    ),
    home: WithForegroundTask(
      child: ListenableBuilder(
        listenable: widget.app,
        builder: (context, _) => widget.app.engine.name.isEmpty
            ? WelcomePage(widget.app)
            : HomePage(widget.app),
      ),
    ),
  );
}
