// lib/theme/app_theme.dart
//
// Light and dark ThemeData for the app. Both register the AppColors extension
// so screens can read semantic tokens via `context.colors`, and both keep the
// Material-level theming (appBar, bottom nav, switches, buttons) in sync with
// the palette.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import 'app_colors.dart';

class AppTheme {
  static ThemeData _build(AppColors c, Brightness brightness) {
    return ThemeData(
      brightness: brightness,
      useMaterial3: true,
      // Material 3 on Android defaults to InkSparkle, a grainy "glitter"
      // splash. A plain ripple keeps press feedback without the sparkle.
      splashFactory: InkRipple.splashFactory,
      scaffoldBackgroundColor: c.background,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: c.accent,
        onPrimary: c.onAccent,
        secondary: c.accent,
        onSecondary: c.onAccent,
        surface: c.surface,
        onSurface: c.textPrimary,
        error: c.danger,
        onError: Colors.white,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.background,
        foregroundColor: c.textPrimary,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        // Set explicitly: a transparent header otherwise counts as dark, which
        // put white status bar icons on the light theme.
        systemOverlayStyle:
            (ThemeData.estimateBrightnessForColor(c.background) ==
                        Brightness.dark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark)
                .copyWith(statusBarColor: Colors.transparent),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: c.surface,
        selectedItemColor: c.textPrimary,
        unselectedItemColor: c.textTertiary,
        elevation: 0,
      ),
      // Implicit AppBar back / close buttons use the same Phosphor set as
      // every explicit icon in the app.
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) =>
            const Icon(PhosphorIconsRegular.arrowLeft),
        closeButtonIconBuilder: (_) => const Icon(PhosphorIconsRegular.x),
      ),
      dialogTheme: DialogThemeData(backgroundColor: c.surface),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) => Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? (brightness == Brightness.dark
                    ? const Color(0xFF6E6E73)
                    : const Color(0xFF555555))
              : (brightness == Brightness.dark
                    ? const Color(0xFF3A3A3C)
                    : const Color(0xFFDDDDDD)),
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? (brightness == Brightness.dark
                    ? const Color(0xFF6E6E73)
                    : const Color(0xFF555555))
              : (brightness == Brightness.dark
                    ? const Color(0xFF3A3A3C)
                    : const Color(0xFFCCCCCC)),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.accent),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: c.textPrimary),
      ),
      extensions: [c],
    );
  }

  static ThemeData get light => _build(AppColors.light, Brightness.light);
  static ThemeData get dark => _build(AppColors.dark, Brightness.dark);
}
