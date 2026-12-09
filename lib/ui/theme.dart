import 'package:material_ui/material_ui.dart';

import '../store.dart';

/// Farben aus dem Mockup, je für hell und dunkel.
class Palette {
  const Palette({
    required this.ground,
    required this.card,
    required this.ink,
    required this.muted,
    required this.line,
    required this.hover,
    required this.accent,
    required this.accentText,
    required this.out,
    required this.holidayBg,
    required this.idea,
    required this.external,
    required this.holiday,
    required this.reminder,
    required this.dark,
  });

  final Color ground, card, ink, muted, line, hover, accent, accentText, out, holidayBg;
  final Color idea, external, holiday, reminder;
  final bool dark;

  static const light = Palette(
    ground: Color(0xFFF6F5F2),
    card: Color(0xFFFFFFFF),
    ink: Color(0xFF1C1B22),
    muted: Color(0xFF5F5E66),
    line: Color(0xFFE4E2DC),
    hover: Color(0xFFECEBF6),
    accent: Color(0xFF4F46E5),
    accentText: Color(0xFF3730A3),
    out: Color(0xFFEFEDE8),
    holidayBg: Color(0xFFFDF6EC),
    idea: Color(0xFF4F46E5),
    external: Color(0xFF0E7490),
    holiday: Color(0xFFB45309),
    reminder: Color(0xFFBE185D),
    dark: false,
  );

  static const darkPalette = Palette(
    ground: Color(0xFF141318),
    card: Color(0xFF1E1D24),
    ink: Color(0xFFECEBF1),
    muted: Color(0xFFA9A7B3),
    line: Color(0xFF2F2D37),
    hover: Color(0xFF2A2840),
    accent: Color(0xFF6366F1),
    accentText: Color(0xFFC7D2FE),
    out: Color(0xFF18171C),
    holidayBg: Color(0xFF2A2216),
    idea: Color(0xFFA5B4FC),
    external: Color(0xFF67E8F9),
    holiday: Color(0xFFFCD34D),
    reminder: Color(0xFFF9A8D4),
    dark: true,
  );

  static Palette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? darkPalette : light;

  /// Kategorie-Farbe, im Dunkelmodus aufgehellt.
  Color category(int argb) {
    final c = Color(argb);
    if (!dark) return c;
    return Color.lerp(c, Colors.white, 0.45)!;
  }

  Color kind(DayItemKind k) => switch (k) {
        DayItemKind.idea => idea,
        DayItemKind.event => dark ? const Color(0xFF86EFAC) : const Color(0xFF15803D),
        DayItemKind.external => external,
        DayItemKind.holiday => holiday,
        DayItemKind.reminder => reminder,
      };
}

ThemeData buildTheme(Palette p) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF4F46E5),
    brightness: p.dark ? Brightness.dark : Brightness.light,
  ).copyWith(
    primary: p.accent,
    onPrimary: Colors.white,
    surface: p.card,
    onSurface: p.ink,
    onSurfaceVariant: p.muted,
    outline: p.line,
    outlineVariant: p.line,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.ground,
    dividerColor: p.line,
    appBarTheme: AppBarTheme(backgroundColor: p.ground, foregroundColor: p.ink, elevation: 0, scrolledUnderElevation: 0),
    cardTheme: CardThemeData(
      color: p.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.line)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.card,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.line)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 44),
        foregroundColor: p.ink,
        side: BorderSide(color: p.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
  );
}
