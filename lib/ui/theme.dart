import 'dart:io';

import 'package:flutter/material.dart';

abstract final class C {
  static const ink = Color(0xFF05080F);
  static const panel = Color(0xFF0C1322);
  static const raised = Color(0xFF162038);
  static const blue = Color(0xFF2F6BFF);
  static const sky = Color(0xFF6DAEFF);
  static const mint = Color(0xFF1FD6C4);
  static const red = Color(0xFFFF4D5E);
  static const text = Color(0xFFF2F6FF);
  static const soft = Color(0xFF8E9DBC);
}

ThemeData buildTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: C.blue,
        brightness: Brightness.dark,
      ).copyWith(
        primary: C.blue,
        onPrimary: Colors.white,
        secondary: C.mint,
        surface: C.ink,
        onSurface: C.text,
        onSurfaceVariant: C.soft,
        error: C.red,
      );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: C.ink,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: const AppBarTheme(
      backgroundColor: C.ink,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: C.panel,
      indicatorColor: C.blue.withValues(alpha: .25),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 54),
        padding: const EdgeInsets.symmetric(horizontal: 28),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        shape: const StadiumBorder(),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: C.raised,
      hintStyle: const TextStyle(color: C.soft),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(26),
        borderSide: BorderSide.none,
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: C.raised,
      contentTextStyle: TextStyle(color: C.text),
    ),
  );
}

/// A picture icon from assets/icons, tinted to fit where it is used.
class Pic extends StatelessWidget {
  const Pic(this.name, {super.key, this.size = 24, this.color, this.label});
  final String name;
  final double size;
  final Color? color;
  final String? label;

  @override
  Widget build(BuildContext context) => ImageIcon(
    AssetImage('assets/icons/$name.png'),
    size: size,
    color: color,
    semanticLabel: label,
  );
}

class Avatar extends StatelessWidget {
  const Avatar(
    this.id,
    this.name, {
    super.key,
    this.photo,
    this.size = 52,
    this.online = false,
  });
  final String id, name;
  final String? photo;
  final double size;
  final bool online;

  static const _pairs = [
    [Color(0xFF5AA6FF), Color(0xFF2F4DFF)],
    [Color(0xFF1FD6C4), Color(0xFF1477B8)],
    [Color(0xFF6DAEFF), Color(0xFF1B8FA8)],
    [Color(0xFF3F7DFF), Color(0xFF14B8A6)],
    [Color(0xFF7C9BFF), Color(0xFF2747C7)],
  ];

  @override
  Widget build(BuildContext context) {
    final n = id.codeUnits.fold(0, (a, b) => a + b);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        children: [
          Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: _pairs[n % _pairs.length],
              ),
            ),
            child: Text(
              name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: size * .42,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          if (photo != null)
            ClipOval(
              child: Image.file(
                File(photo!),
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          if (online)
            PositionedDirectional(
              end: 0,
              bottom: 0,
              child: Container(
                width: size * .28,
                height: size * .28,
                decoration: BoxDecoration(
                  color: C.mint,
                  shape: BoxShape.circle,
                  border: Border.all(color: C.ink, width: size * .05),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
