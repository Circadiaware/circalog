import 'package:material_ui/material_ui.dart';

/// The approved palette: ink-black text, warm paper by day, indigo sleep and
/// amber light marks. Colour is always paired with words, outlines or shapes.
abstract final class CircalogColors {
  static const Color ink = Color(0xFF171614);
  static const Color paper = Color(0xFFF7F2E7);
  static const Color indigo = Color(0xFF3E3A8C);
  static const Color amber = Color(0xFFC98519);
}

ThemeData circalogTheme() {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: CircalogColors.indigo,
  ).copyWith(
    surface: CircalogColors.paper,
    onSurface: CircalogColors.ink,
    secondary: CircalogColors.amber,
  );
  return ThemeData(
    colorScheme: colorScheme,
    scaffoldBackgroundColor: CircalogColors.paper,
    // Every action stays at least 48 by 48 logical pixels with a gap, as the
    // approved design requires. Toolbar icons and text buttons included.
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: CircalogColors.paper,
      foregroundColor: CircalogColors.ink,
      centerTitle: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: CircalogColors.paper,
      indicatorColor: CircalogColors.indigo.withValues(alpha: 0.16),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: CircalogColors.paper,
      selectedIconTheme: IconThemeData(color: CircalogColors.indigo),
      selectedLabelTextStyle: TextStyle(color: CircalogColors.ink),
    ),
  );
}
