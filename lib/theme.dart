import 'package:flutter/material.dart';

import 'models/models.dart';

const kSans = 'IBMPlexSans';
const kMono = 'IBMPlexMono';

/// 4px spacing scale. Use these, not one-off numbers.
class Sp {
  static const double a = 4;
  static const double b = 8;
  static const double c = 12;
  static const double d = 16;
  static const double e = 24;
  static const double f = 32;
}

/// Corner radii: small controls 8, cards and panels 12.
class Rad {
  static const double control = 8;
  static const double card = 12;
}

/// Colour tokens, one set per brightness.
///
/// Chrome is neutral (a blue-black ramp from the pitch deck). Colour appears
/// only where it carries meaning: the three map roles (patient, ambulance,
/// hospital), severity, and the single red accent for the primary action.
@immutable
class NxColors extends ThemeExtension<NxColors> {
  const NxColors({
    required this.bg,
    required this.surface,
    required this.raised,
    required this.line,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.onAccent,
    required this.patient,
    required this.ambulance,
    required this.hospital,
    required this.warn,
    required this.ok,
  });

  final Color bg;
  final Color surface;
  final Color raised;
  final Color line;
  final Color text;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color onAccent;
  final Color patient;
  final Color ambulance;
  final Color hospital;
  final Color warn;
  final Color ok;

  static const dark = NxColors(
    bg: Color(0xFF0A1220),
    surface: Color(0xFF101B2D),
    raised: Color(0xFF17253B),
    line: Color(0xFF24344D),
    text: Color(0xFFEDF1F7),
    textSecondary: Color(0xFFA4AFC3),
    textMuted: Color(0xFF7D8AA0),
    accent: Color(0xFFD62839),
    onAccent: Color(0xFFFFFFFF),
    patient: Color(0xFFE5484D),
    ambulance: Color(0xFF2BB5A6),
    hospital: Color(0xFF5B9BFF),
    warn: Color(0xFFE5A23C),
    ok: Color(0xFF3DB88B),
  );

  static const light = NxColors(
    bg: Color(0xFFF4F6F9),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFEAEEF3),
    line: Color(0xFFD9DFE8),
    text: Color(0xFF101828),
    textSecondary: Color(0xFF475467),
    textMuted: Color(0xFF667085),
    accent: Color(0xFFD62839),
    onAccent: Color(0xFFFFFFFF),
    patient: Color(0xFFD92D3A),
    ambulance: Color(0xFF0E8F83),
    hospital: Color(0xFF2563EB),
    warn: Color(0xFFB45309),
    ok: Color(0xFF15803D),
  );

  Color severity(Severity s) => switch (s) {
        Severity.critical => patient,
        Severity.serious => warn,
        Severity.stable => ok,
      };

  @override
  NxColors copyWith() => this;

  @override
  NxColors lerp(ThemeExtension<NxColors>? other, double t) =>
      other is NxColors && t >= 0.5 ? other : this;
}

extension NxContext on BuildContext {
  NxColors get nx => Theme.of(this).extension<NxColors>()!;

  /// Monospace figures: ETAs, scores, bed counts, vitals.
  TextStyle mono({double size = 14, FontWeight weight = FontWeight.w500, Color? color}) => TextStyle(
        fontFamily: kMono,
        fontSize: size,
        fontWeight: weight,
        color: color ?? nx.text,
        height: 1.2,
      );
}

TextTheme _textTheme(NxColors c) => TextTheme(
      headlineMedium: TextStyle(fontSize: 26, height: 1.2, fontWeight: FontWeight.w600, color: c.text),
      titleLarge: TextStyle(fontSize: 20, height: 1.25, fontWeight: FontWeight.w600, color: c.text),
      titleMedium: TextStyle(fontSize: 17, height: 1.3, fontWeight: FontWeight.w600, color: c.text),
      titleSmall: TextStyle(fontSize: 15, height: 1.35, fontWeight: FontWeight.w500, color: c.text),
      bodyLarge: TextStyle(fontSize: 16, height: 1.4, color: c.text),
      bodyMedium: TextStyle(fontSize: 14, height: 1.43, color: c.text),
      bodySmall: TextStyle(fontSize: 13, height: 1.4, color: c.textSecondary),
      labelLarge: TextStyle(fontSize: 15, height: 1.2, fontWeight: FontWeight.w600, color: c.text),
      labelMedium: TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w500, color: c.textSecondary),
      labelSmall: TextStyle(fontSize: 12, height: 1.3, fontWeight: FontWeight.w500, color: c.textMuted),
    );

ThemeData buildTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? NxColors.dark : NxColors.light;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.accent,
    onPrimary: c.onAccent,
    secondary: c.ambulance,
    onSecondary: Colors.white,
    tertiary: c.hospital,
    onTertiary: Colors.white,
    error: c.patient,
    onError: Colors.white,
    surface: c.surface,
    onSurface: c.text,
    outline: c.line,
    outlineVariant: c.line,
  );
  final controlShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rad.control));
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: kSans,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.surface,
    textTheme: _textTheme(c),
    extensions: [c],
    dividerTheme: DividerThemeData(color: c.line, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.text,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: kSans, fontSize: 17, fontWeight: FontWeight.w600, color: c.text),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.raised,
      labelStyle: TextStyle(color: c.textSecondary),
      floatingLabelStyle: TextStyle(color: c.textSecondary),
      // Underline-style filled field: the floating label stays inside the box
      // (an outline border would put it half outside, where it gets clipped).
      contentPadding: const EdgeInsets.fromLTRB(Sp.d, 20, Sp.d, Sp.c),
      border: UnderlineInputBorder(borderRadius: BorderRadius.circular(Rad.control), borderSide: BorderSide.none),
      focusedBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.circular(Rad.control),
        borderSide: BorderSide(color: c.text, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        shape: controlShape,
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        disabledBackgroundColor: c.raised,
        disabledForegroundColor: c.textMuted,
        textStyle: const TextStyle(fontFamily: kSans, fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: controlShape,
        foregroundColor: c.text,
        side: BorderSide(color: c.line),
        textStyle: const TextStyle(fontFamily: kSans, fontSize: 15, fontWeight: FontWeight.w500),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: controlShape,
        foregroundColor: c.textSecondary,
        textStyle: const TextStyle(fontFamily: kSans, fontSize: 15, fontWeight: FontWeight.w500),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Rad.card))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.raised,
      contentTextStyle: TextStyle(fontFamily: kSans, color: c.text, fontSize: 14),
      shape: controlShape,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.text, linearTrackColor: c.raised),
  );
}
