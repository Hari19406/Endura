// lib/theme/app_colors.dart
//
// Semantic colour tokens for the app, exposed as a ThemeExtension so they live
// inside ThemeData and switch automatically when the active brightness changes.
//
// Screens should never hardcode Color(0xFF...) / Colors.white. Instead read a
// semantic token via `context.colors.background`, `context.colors.textPrimary`
// etc. The light and dark palettes below are the single source of truth.

import 'package:flutter/material.dart';

@immutable
class AppColors extends ThemeExtension<AppColors> {
  /// Page / scaffold background.
  final Color background;

  /// Card and elevated-surface background (was Colors.white).
  final Color surface;

  /// A slightly raised surface used for nav bars / sheets.
  final Color surfaceAlt;

  /// Primary text and icons (was 0xFF0A0A0A / 0xFF000000).
  final Color textPrimary;

  /// Secondary text (was 0xFF666666).
  final Color textSecondary;

  /// Muted / tertiary text and inactive icons (was 0xFF999999).
  final Color textTertiary;

  /// Very faint text, e.g. version label (was grey.shade400).
  final Color textFaint;

  /// Card / input borders (was 0xFFE8E8E8).
  final Color border;

  /// Hairline dividers (was grey.shade200).
  final Color divider;

  /// High-contrast accent used for primary buttons / selected states.
  /// Inverts between palettes (near-black on light, near-white on dark).
  final Color accent;

  /// Text/icon colour drawn on top of [accent].
  final Color onAccent;

  /// Destructive actions.
  final Color danger;

  /// Positive / success.
  final Color success;

  /// Brand cyan used for data-viz highlights (charts, graphs). Neon #00E5CC
  /// on dark; a deeper teal on light so text/icons clear AA on white.
  final Color chartAccent;

  /// Pace-trend chart line (run detail). Does not invert between palettes.
  final Color paceAccent;

  /// Elevation-profile chart line (run detail) — warm/earthy, distinct from
  /// pace. Does not invert between palettes.
  final Color elevationAccent;

  /// Cadence chart line (run detail) — distinct from pace/elevation/HR.
  /// Does not invert between palettes. Heart rate intentionally reuses
  /// [danger] (red) rather than a dedicated token — it's already the
  /// correct semantic color for that chart.
  final Color cadenceAccent;

  /// Champagne gold — a second, deliberately rare accent reserved for
  /// "premium"/locked signifiers (paywall best-value badge, locked-workout
  /// padlock). Champagne on dark, a deeper bronze-gold on light so labels stay
  /// readable on white; [accent] stays the action
  /// color everywhere else so it never gets confused with this cue.
  final Color premiumGold;

  /// Monetization gold for the paywall (selected tier, savings pill, pro
  /// checkmarks, guarantee seal). Deliberately its own token, not
  /// [workoutTempo], so intensity colors can change independently. Inverts
  /// between palettes: bright amber on dark surfaces, a deeper amber on light
  /// ones so small text still clears WCAG AA (>= 4.5:1).
  final Color goldAccent;

  /// Hero/CTA gradient start and end stops, and the resulting gradient.
  final Color heroGradientStart;
  final Color heroGradientEnd;
  final LinearGradient heroGradient;

  /// Faint chart grid/axis lines — distinct from [border]/[divider].
  final Color chartGrid;

  /// Heart-rate telemetry line. Previously reused [danger]; now dedicated
  /// so HR can diverge from the danger/error semantic.
  final Color hrAccent;

  /// Modal/backdrop overlay behind dialogs and bottom sheets.
  final Color scrim;

  /// Workout-type/day-circle colors. Single source of truth — replaces the
  /// duplicated hardcoded copies previously scattered across
  /// workout_type_style.dart, home_screen.dart, and run_screen_summary.dart.
  final Color workoutEasy;
  final Color workoutTempo;
  final Color workoutInterval;
  final Color workoutLong;

  /// Rest-day color — near-white on dark (a deliberate rest reads as a clean,
  /// empty slot); neutral gray on light, where near-white vanished on cards.
  final Color workoutRest;

  /// Liquid-glass surfaces (floating nav, tab pill, sheets) — see
  /// GlassSurface. [glassFill] is the translucent tint laid over the blur,
  /// [glassBorder] the hairline rim, [glassHighlight] the brighter top edge,
  /// [glassShadow] a soft lift (transparent on dark, where glass reads from
  /// the glow alone).
  final Color glassFill;
  final Color glassBorder;
  final Color glassHighlight;
  final Color glassShadow;

  const AppColors({
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.textFaint,
    required this.border,
    required this.divider,
    required this.accent,
    required this.onAccent,
    required this.danger,
    required this.success,
    required this.chartAccent,
    required this.paceAccent,
    required this.elevationAccent,
    required this.cadenceAccent,
    required this.premiumGold,
    required this.goldAccent,
    required this.heroGradientStart,
    required this.heroGradientEnd,
    required this.heroGradient,
    required this.chartGrid,
    required this.hrAccent,
    required this.scrim,
    required this.workoutEasy,
    required this.workoutTempo,
    required this.workoutInterval,
    required this.workoutLong,
    required this.workoutRest,
    required this.glassFill,
    required this.glassBorder,
    required this.glassHighlight,
    required this.glassShadow,
  });

  static const AppColors light = AppColors(
    background: Color(0xFFFAFAFA),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFFFFFFF),
    textPrimary: Color(0xFF0A0A0A),
    textSecondary: Color(0xFF666666),
    textTertiary: Color(0xFF767676),
    textFaint: Color(0xFFBDBDBD),
    border: Color(0xFFE8E8E8),
    divider: Color(0xFFEEEEEE),
    accent: Color(0xFF0A0A0A),
    onAccent: Color(0xFFFFFFFF),
    danger: Color(0xFFD32F2F),
    success: Color(0xFF388E3C),
    chartAccent: Color(0xFF007F73),
    paceAccent: Color(0xFF6A4FFF),
    elevationAccent: Color(0xFFC97B1D),
    cadenceAccent: Color(0xFF1FA97A),
    premiumGold: Color(0xFF8A6A12),
    goldAccent: Color(0xFFA35B00),
    heroGradientStart: Color(0xFF8B1E9F),
    heroGradientEnd: Color(0xFF591A9C),
    heroGradient: LinearGradient(
      colors: [Color(0xFF8B1E9F), Color(0xFF591A9C)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    chartGrid: Color(0x0F000000),
    hrAccent: Color(0xFFD6255F),
    scrim: Color(0x99000000),
    workoutEasy: Color(0xFF00873E),
    workoutTempo: Color(0xFFA86400), // Deep Amber (AA on white)
    workoutInterval: Color(0xFFD6006A), // Deep Magenta
    workoutLong: Color(0xFF0072C6), // Strong Blue
    workoutRest: Color(0xFF8E8E93), // gray dot, visible on white
    glassFill: Color(0xB8FFFFFF),
    glassBorder: Color(0xD9FFFFFF),
    glassHighlight: Color(0xFFFFFFFF),
    glassShadow: Color(0x1F3C145A),
  );

  static const AppColors dark = AppColors(
    background: Color(0xFF0A0B0F),
    surface: Color(0xFF12131A),
    surfaceAlt: Color(0xFF181A24),
    textPrimary: Color(0xFFF4F4F5),
    textSecondary: Color(0xFFB4B4B8),
    textTertiary: Color(0xFF8A8A8F),
    textFaint: Color(0xFF5A5A5F),
    border: Color(0xFF202230),
    divider: Color(0xFF2C2C2E),
    accent: Color(0xFFF4F4F5),
    onAccent: Color(0xFF0B0B0C),
    danger: Color(0xFFEF5350),
    success: Color(0xFF66BB6A),
    chartAccent: Color(0xFF00E5CC),
    paceAccent: Color(0xFF8C6BFF),
    elevationAccent: Color(0xFFE8A33D),
    cadenceAccent: Color(0xFF3ADCA0),
    premiumGold: Color(0xFFE3C170),
    goldAccent: Color(0xFFFFB300),
    heroGradientStart: Color(0xFFE0247C),
    heroGradientEnd: Color(0xFF7B2CBF),
    heroGradient: LinearGradient(
      colors: [Color(0xFFE0247C), Color(0xFF7B2CBF)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    chartGrid: Color(0x0FFFFFFF),
    hrAccent: Color(0xFFFF3366),
    scrim: Color(0x99000000),
    workoutEasy: Color(0xFF00E676),
    workoutTempo: Color(0xFFFFB300), // Warm Gold / Amber
    workoutInterval: Color(0xFFFF007F), // Hot Magenta
    workoutLong: Color(0xFF00B0FF), // Electric Sky Blue
    workoutRest: Color(0xFFF4F4F6),
    glassFill: Color(0x1FFFFFFF),
    glassBorder: Color(0x26FFFFFF),
    glassHighlight: Color(0x40FFFFFF),
    glassShadow: Color(0x00000000),
  );

  @override
  AppColors copyWith({
    Color? background,
    Color? surface,
    Color? surfaceAlt,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? textFaint,
    Color? border,
    Color? divider,
    Color? accent,
    Color? onAccent,
    Color? danger,
    Color? success,
    Color? chartAccent,
    Color? paceAccent,
    Color? elevationAccent,
    Color? cadenceAccent,
    Color? premiumGold,
    Color? goldAccent,
    Color? heroGradientStart,
    Color? heroGradientEnd,
    LinearGradient? heroGradient,
    Color? chartGrid,
    Color? hrAccent,
    Color? scrim,
    Color? workoutEasy,
    Color? workoutTempo,
    Color? workoutInterval,
    Color? workoutLong,
    Color? workoutRest,
    Color? glassFill,
    Color? glassBorder,
    Color? glassHighlight,
    Color? glassShadow,
  }) {
    return AppColors(
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      textFaint: textFaint ?? this.textFaint,
      border: border ?? this.border,
      divider: divider ?? this.divider,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      danger: danger ?? this.danger,
      success: success ?? this.success,
      chartAccent: chartAccent ?? this.chartAccent,
      paceAccent: paceAccent ?? this.paceAccent,
      elevationAccent: elevationAccent ?? this.elevationAccent,
      cadenceAccent: cadenceAccent ?? this.cadenceAccent,
      premiumGold: premiumGold ?? this.premiumGold,
      goldAccent: goldAccent ?? this.goldAccent,
      heroGradientStart: heroGradientStart ?? this.heroGradientStart,
      heroGradientEnd: heroGradientEnd ?? this.heroGradientEnd,
      heroGradient: heroGradient ?? this.heroGradient,
      chartGrid: chartGrid ?? this.chartGrid,
      hrAccent: hrAccent ?? this.hrAccent,
      scrim: scrim ?? this.scrim,
      workoutEasy: workoutEasy ?? this.workoutEasy,
      workoutTempo: workoutTempo ?? this.workoutTempo,
      workoutInterval: workoutInterval ?? this.workoutInterval,
      workoutLong: workoutLong ?? this.workoutLong,
      workoutRest: workoutRest ?? this.workoutRest,
      glassFill: glassFill ?? this.glassFill,
      glassBorder: glassBorder ?? this.glassBorder,
      glassHighlight: glassHighlight ?? this.glassHighlight,
      glassShadow: glassShadow ?? this.glassShadow,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceAlt: Color.lerp(surfaceAlt, other.surfaceAlt, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      textFaint: Color.lerp(textFaint, other.textFaint, t)!,
      border: Color.lerp(border, other.border, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      success: Color.lerp(success, other.success, t)!,
      chartAccent: Color.lerp(chartAccent, other.chartAccent, t)!,
      paceAccent: Color.lerp(paceAccent, other.paceAccent, t)!,
      elevationAccent: Color.lerp(elevationAccent, other.elevationAccent, t)!,
      cadenceAccent: Color.lerp(cadenceAccent, other.cadenceAccent, t)!,
      premiumGold: Color.lerp(premiumGold, other.premiumGold, t)!,
      goldAccent: Color.lerp(goldAccent, other.goldAccent, t)!,
      heroGradientStart: Color.lerp(
        heroGradientStart,
        other.heroGradientStart,
        t,
      )!,
      heroGradientEnd: Color.lerp(heroGradientEnd, other.heroGradientEnd, t)!,
      heroGradient: LinearGradient.lerp(heroGradient, other.heroGradient, t)!,
      chartGrid: Color.lerp(chartGrid, other.chartGrid, t)!,
      hrAccent: Color.lerp(hrAccent, other.hrAccent, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      workoutEasy: Color.lerp(workoutEasy, other.workoutEasy, t)!,
      workoutTempo: Color.lerp(workoutTempo, other.workoutTempo, t)!,
      workoutInterval: Color.lerp(workoutInterval, other.workoutInterval, t)!,
      workoutLong: Color.lerp(workoutLong, other.workoutLong, t)!,
      workoutRest: Color.lerp(workoutRest, other.workoutRest, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      glassHighlight: Color.lerp(glassHighlight, other.glassHighlight, t)!,
      glassShadow: Color.lerp(glassShadow, other.glassShadow, t)!,
    );
  }
}

/// Convenience accessor: `context.colors.background`.
extension AppColorsContext on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>()!;
}
