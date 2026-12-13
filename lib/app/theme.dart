import 'package:material_ui/material_ui.dart';

/// The approved palette: ink-black text, warm paper by day, indigo sleep and
/// amber light marks. Colour is always paired with words, outlines or shapes.
abstract final class CircalogColors {
  static const Color ink = Color(0xFF171614);
  static const Color paper = Color(0xFFF7F2E7);
  static const Color indigo = Color(0xFF3E3A8C);
  static const Color amber = Color(0xFFC98519);
}

/// Day uses warm paper with ink text; Night inverts the surfaces to ink with
/// paper text. Night keeps the same indigo and amber accents, so the shape and
/// wording of every action stay recognisable.
ThemeData circalogTheme({bool night = false}) {
  final background = night ? CircalogColors.ink : CircalogColors.paper;
  final foreground = night ? CircalogColors.paper : CircalogColors.ink;
  final colorScheme = ColorScheme.fromSeed(
    seedColor: CircalogColors.indigo,
    brightness: night ? Brightness.dark : Brightness.light,
  ).copyWith(
    surface: background,
    onSurface: foreground,
    secondary: CircalogColors.amber,
  );
  return ThemeData(
    colorScheme: colorScheme,
    scaffoldBackgroundColor: background,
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
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: foreground,
      centerTitle: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: background,
      indicatorColor: (night ? CircalogColors.amber : CircalogColors.indigo)
          .withValues(alpha: 0.18),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          color: selected
              ? (night ? CircalogColors.amber : CircalogColors.indigo)
              : foreground.withValues(alpha: 0.72),
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          color: selected ? foreground : foreground.withValues(alpha: 0.72),
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        );
      }),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: background,
      selectedIconTheme: IconThemeData(
        color: night ? CircalogColors.amber : CircalogColors.indigo,
      ),
      unselectedIconTheme: IconThemeData(
        color: foreground.withValues(alpha: 0.72),
      ),
      selectedLabelTextStyle: TextStyle(color: foreground),
      unselectedLabelTextStyle: TextStyle(
        color: foreground.withValues(alpha: 0.72),
      ),
    ),
  );
}
