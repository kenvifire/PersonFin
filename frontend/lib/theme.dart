import 'package:flutter/material.dart';

/// Approved "Data-Dense Fintech" palette — see
/// `docs/superpowers/specs/2026-11-15-ui-redesign-and-projections-design.md`
/// ("Visual design"). The app has exactly one theme (dark); these
/// constants are also reused directly by chart-drawing widgets (grouped
/// trend chart, forward-projection chart) so a given series keeps the same
/// color everywhere it appears.

/// Page background.
const kColorBackground = Color(0xFF0E0F14);

/// Card/panel background.
const kColorSurface = Color(0xFF13141A);

/// Recessed chip/pill background.
const kColorChipBackground = Color(0xFF1C1E27);

/// General-purpose border/divider color. The spec gives three border
/// shades (`#1C1E27`/`#20222C`/`#262833`) for different levels of
/// emphasis; this constant uses the middle one as the default border.
const kColorBorder = Color(0xFF20222C);

/// Primary text color.
const kColorTextPrimary = Color(0xFFE7E9EE);

/// Secondary text color (more legible of the two secondary greys).
const kColorTextSecondary = Color(0xFF9AA0AD);

/// Muted text color (more subdued secondary grey; shares its hex with
/// [kColorUnchanged], the "if unchanged" projection line).
const kColorTextMuted = Color(0xFF6B7080);

/// Accent / interactive-active-state color; also the equity line color.
const kColorAccent = Color(0xFF8FA8FF);

/// Positive/success color (net worth up, cash line, "if you follow this
/// suggestion" line).
const kColorPositive = Color(0xFF4ADE80);

/// Warning color; also the crypto line color.
const kColorWarning = Color(0xFFF59E0B);

/// Bond line color.
const kColorBond = Color(0xFFA78BFA);

/// "If unchanged" comparison line color (dashed).
const kColorUnchanged = Color(0xFF6B7080);

/// Font family used for numeric figures app-wide; everything else keeps
/// the existing system sans-serif stack.
const kMonospaceFontFamily = 'monospace';

/// Builds the app's single, fixed dark theme ("Data-Dense Fintech").
/// There is no light mode and no system-following — see
/// `main.dart`'s `themeMode: ThemeMode.dark`.
ThemeData buildAppTheme() {
  final colorScheme = ColorScheme.dark(
    brightness: Brightness.dark,
    primary: kColorAccent,
    onPrimary: kColorBackground,
    secondary: kColorPositive,
    onSecondary: kColorBackground,
    surface: kColorSurface,
    onSurface: kColorTextPrimary,
    error: kColorWarning,
    onError: kColorBackground,
    outline: kColorBorder,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: kColorBackground,
    canvasColor: kColorBackground,
    dividerColor: kColorBorder,
    textTheme: const TextTheme(
      bodyLarge: TextStyle(color: kColorTextPrimary),
      bodyMedium: TextStyle(color: kColorTextPrimary),
      bodySmall: TextStyle(color: kColorTextSecondary),
      titleLarge: TextStyle(color: kColorTextPrimary),
      titleMedium: TextStyle(color: kColorTextPrimary),
      titleSmall: TextStyle(color: kColorTextSecondary),
      labelLarge: TextStyle(color: kColorTextPrimary),
      labelMedium: TextStyle(color: kColorTextSecondary),
      labelSmall: TextStyle(color: kColorTextMuted),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: kColorBackground,
      foregroundColor: kColorTextPrimary,
      elevation: 0,
    ),
    cardTheme: CardThemeData(
      color: kColorSurface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: kColorBorder),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: kColorChipBackground,
      selectedColor: kColorAccent,
      disabledColor: kColorChipBackground,
      labelStyle: const TextStyle(color: kColorTextPrimary),
      secondaryLabelStyle: const TextStyle(color: kColorBackground),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      shape: const StadiumBorder(
        side: BorderSide(color: kColorBorder),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: kColorAccent,
      foregroundColor: kColorBackground,
      shape: StadiumBorder(),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: kColorAccent,
        foregroundColor: kColorBackground,
        shape: const StadiumBorder(),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStateProperty.all(const StadiumBorder()),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: kColorSurface,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: kColorSurface,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: kColorChipBackground,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: kColorBorder),
      ),
    ),
  );
}
