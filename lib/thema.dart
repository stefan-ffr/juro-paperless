import 'dart:io';

import 'package:material_ui/material_ui.dart';

bool get istDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// Look & Feel der Paperless-ngx-Weboberfläche: grüne Kopfzeile, dunkle
/// Seitenleiste, helle Flächen, Karten mit feiner Linie.
class PaperlessFarben {
  static const gruen = Color(0xFF17541F);
  static const gruenHell = Color(0xFF6AB04A);
  static const seitenleiste = Color(0xFF1F2A24);
  static const seitenleisteText = Color(0xFFE4E9E6);
  static const hell = (bg: Color(0xFFF4F6F5), karte: Colors.white, linie: Color(0xFFDDE3DF), text: Color(0xFF1B1F1D), leise: Color(0xFF5E6A64));
  static const dunkel = (bg: Color(0xFF181C1A), karte: Color(0xFF232826), linie: Color(0xFF38403C), text: Color(0xFFE4E9E6), leise: Color(0xFF98A39D));
}

ThemeData paperlessThema(Brightness h) {
  final f = h == Brightness.dark ? PaperlessFarben.dunkel : PaperlessFarben.hell;
  final cs = ColorScheme.fromSeed(seedColor: PaperlessFarben.gruen, brightness: h).copyWith(
    primary: h == Brightness.dark ? PaperlessFarben.gruenHell : PaperlessFarben.gruen,
    onPrimary: h == Brightness.dark ? Colors.black : Colors.white,
    surface: f.bg,
    surfaceContainerLow: f.karte,
    onSurface: f.text,
    onSurfaceVariant: f.leise,
    outlineVariant: f.linie,
    error: const Color(0xFFB3261E),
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
