import 'package:flutter/material.dart';

class AppTheme {
  AppTheme._();

  static const double spaceXs = 4;
  static const double spaceSm = 8;
  static const double spaceMd = 12;
  static const double spaceLg = 16;
  static const double spaceXl = 24;

  static const Radius radiusSm = Radius.circular(8);
  static const Radius radiusMd = Radius.circular(12);

  // Shared editor surface & control tokens.
  static const double cardRadius = 16;
  static const double controlRadius = 10;
  static const double pillRadius = 8;
  static const double sheetRadius = 24;

  static TextStyle cardTitleStyle(ColorScheme scheme) => TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      );

  static TextStyle cardSubtitleStyle(ColorScheme scheme) => TextStyle(
        fontSize: 11.5,
        color: scheme.onSurfaceVariant,
      );

  static Color activeFill(ColorScheme scheme) =>
      scheme.primaryContainer.withValues(alpha: 0.55);

  static Color activeForeground(ColorScheme scheme) =>
      scheme.onPrimaryContainer;

  static BorderSide activeBorder(ColorScheme scheme) =>
      BorderSide(color: scheme.primary, width: 1.5);

  static BorderSide inactiveBorder(ColorScheme scheme) =>
      BorderSide(color: scheme.outlineVariant, width: 1);

  /// Kiln Vermilion brand seed matching the Tsugite launcher icon.
  static const Color brandSeedColor = Color(0xFFD94322);

  static ThemeData build(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: brandSeedColor,
      brightness: brightness,
    );

    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.5),
        thickness: 1,
        space: 1,
      ),
    );
  }
}