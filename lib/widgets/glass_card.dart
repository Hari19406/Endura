// lib/widgets/glass_card.dart
//
// Liquid-glass look for in-flow content cards, WITHOUT a BackdropFilter
// (a blur per list item is too expensive on mid-range Android — real blur
// stays on floating chrome, see GlassSurface).
//
// Cards sit a step QUIETER than the floating glass: on dark, a near-clear
// tint so the AmbientScaffold glow shows through, and a rim lit from the top
// that fades down the sides (an evenly bright rim reads as an outline, and
// the nav's denser tint reads as a flat grey slab without its blur). Light
// mode uses the standard frosted [AppColors.glassFill].

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

bool _isDark(AppColors c) => c.background.computeLuminance() < 0.5;

/// The glass card tint alone, for card parts that draw their own borders
/// (e.g. the body under a coloured header).
Color glassCardFill(AppColors c) =>
    _isDark(c) ? Colors.white.withValues(alpha: 0.04) : c.glassFill;

/// Glass card background: drop-in for a card's `BoxDecoration`.
/// [borderColor] overrides the rim with a solid colour (e.g. an
/// accent-bordered card).
BoxDecoration glassCardDecoration(
  AppColors c, {
  BorderRadius borderRadius = const BorderRadius.all(Radius.circular(10)),
  Color? borderColor,
}) {
  final dark = _isDark(c);
  final fill = glassCardFill(c);
  final sheen = c.glassHighlight.withValues(alpha: dark ? 0.10 : 0.18);
  return BoxDecoration(
    borderRadius: borderRadius,
    border: borderColor != null
        ? Border.all(color: borderColor)
        : _GlassRim(dark: dark, c: c),
    // Tint with a short specular band at the top — the "liquid" sheen.
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: const [0, 0.22, 1],
      colors: [Color.alphaBlend(sheen, fill), fill, fill],
    ),
  );
}

/// 1px rim: bright along the top edge, fading to faint at the bottom.
class _GlassRim extends BoxBorder {
  final bool dark;
  final AppColors c;
  const _GlassRim({required this.dark, required this.c});

  Color get _top => dark ? Colors.white.withValues(alpha: 0.16) : c.glassBorder;
  Color get _bottom => dark
      ? Colors.white.withValues(alpha: 0.04)
      : c.glassBorder.withValues(alpha: 0.5);

  @override
  BorderSide get top => BorderSide(color: _top);
  @override
  BorderSide get bottom => BorderSide(color: _bottom);
  @override
  bool get isUniform => true;
  @override
  EdgeInsetsGeometry get dimensions => const EdgeInsets.all(1);

  @override
  ShapeBorder scale(double t) => this;

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    TextDirection? textDirection,
    BoxShape shape = BoxShape.rectangle,
    BorderRadius? borderRadius,
  }) {
    final rrect = (borderRadius ?? BorderRadius.zero)
        .toRRect(rect)
        .deflate(0.5);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_top, _bottom],
        ).createShader(rect),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _GlassRim && other.dark == dark && other.c == c;

  @override
  int get hashCode => Object.hash(dark, c);
}
