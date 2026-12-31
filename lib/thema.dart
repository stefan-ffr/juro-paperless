import 'dart:io';

import 'package:material_ui/material_ui.dart';

bool get istDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// Juro-Design (wie Juro Home, juro-scan und juroct.net): Kopfleiste in
/// Juro-Primär #1a3a5c, Akzent Juro-Blau #1F6FEB, Slate-Flächen. Die Struktur
/// von Paperless (Seitenleiste, Listen, Karten) bleibt.
class PaperlessFarben {
  static const kopf = Color(0xFF1A3A5C);
  static const akzent = Color(0xFF1F6FEB);
  static const akzentHell = Color(0xFF5B9BFF);
  static const seitenleiste = Color(0xFF0F172A);
  static const seitenleisteText = Color(0xFFE2E8F0);
  static const hell = (bg: Color(0xFFF8FAFC), karte: Colors.white, linie: Color(0xFFE2E8F0), text: Color(0xFF0F172A), leise: Color(0xFF64748B));
  static const dunkel = (bg: Color(0xFF0F172A), karte: Color(0xFF1E293B), linie: Color(0xFF334155), text: Color(0xFFE2E8F0), leise: Color(0xFF94A3B8));
}

ThemeData paperlessThema(Brightness h) {
  final f = h == Brightness.dark ? PaperlessFarben.dunkel : PaperlessFarben.hell;
  final cs = ColorScheme.fromSeed(seedColor: PaperlessFarben.akzent, brightness: h).copyWith(
    primary: h == Brightness.dark ? PaperlessFarben.akzentHell : PaperlessFarben.akzent,
    onPrimary: h == Brightness.dark ? Colors.black : Colors.white,
    surface: f.bg,
    surfaceContainerLow: f.karte,
    onSurface: f.text,
    onSurfaceVariant: f.leise,
    outlineVariant: f.linie,
    error: const Color(0xFFB91C1C),
  );
  final rund = RoundedRectangleBorder(borderRadius: BorderRadius.circular(6));
  return ThemeData(
    useMaterial3: true,
    colorScheme: cs,
    scaffoldBackgroundColor: f.bg,
    visualDensity: VisualDensity.compact,
    cardTheme: CardThemeData(
      color: f.karte,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: f.linie)),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: rund, textStyle: const TextStyle(fontWeight: FontWeight.w600))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: rund)),
    dividerTheme: DividerThemeData(color: f.linie, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: f.linie)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: f.linie)),
    ),
  );
}
