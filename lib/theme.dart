import 'package:flutter/material.dart';

/// Nexus palette, taken from the pitch deck.
class NX {
  static const bg = Color(0xFF08121F);
  static const surface = Color(0xFF101C30);
  static const surface2 = Color(0xFF16253D);
  static const border = Color(0xFF223454);
  static const red = Color(0xFFE63946);
  static const teal = Color(0xFF14A89B);
  static const blue = Color(0xFF3B82F6);
  static const amber = Color(0xFFF5A524);
  static const text = Color(0xFFEAF0FA);
  static const muted = Color(0xFF8FA3C2);
}

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    primary: NX.red,
    secondary: NX.teal,
    tertiary: NX.blue,
    surface: NX.surface,
    onSurface: NX.text,
    error: NX.red,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: NX.bg,
    appBarTheme: const AppBarTheme(
      backgroundColor: NX.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: TextStyle(color: NX.text, fontSize: 18, fontWeight: FontWeight.w700),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: NX.surface2,
      labelStyle: const TextStyle(color: NX.muted),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
