import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Liquid-glass pane: blurs whatever sits behind it (usually the
/// AmbientScaffold glow), lays a translucent tint over the blur, and draws a
/// hairline rim with a brighter top edge.
///
/// Reserved for floating chrome — the bottom nav, the You tab pill and
/// bottom sheets. Scrolling content cards stay solid: a BackdropFilter per
/// list item is too expensive on mid-range Android.
class GlassSurface extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final double blurSigma;

  /// Overrides [AppColors.glassFill] — sheets use a denser tint so long text
  /// stays readable over a busy screen.
  final Color? tint;

  /// Draws the full rim; sheets turn this off and keep only the top edge.
  final bool showBorder;

  const GlassSurface({
    super.key,
    required this.child,
    required this.borderRadius,
    this.blurSigma = 20,
    this.tint,
    this.showBorder = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DecoratedBox(
      // Outer-only shadow so the translucent pane isn't darkened from below.
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: c.glassShadow,
            blurRadius: 24,
            offset: const Offset(0, 8),
            blurStyle: BlurStyle.outer,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tint ?? c.glassFill,
              borderRadius: borderRadius,
              border: showBorder
                  ? Border.all(color: c.glassBorder, width: 1)
                  : Border(top: BorderSide(color: c.glassBorder, width: 1)),
            ),
            position: DecorationPosition.background,
            child: DecoratedBox(
              // Specular top edge — the "liquid" sheen.
              decoration: BoxDecoration(
                borderRadius: borderRadius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: const Alignment(0, -0.4),
                  colors: [
                    c.glassHighlight.withValues(alpha: 0.18),
                    c.glassHighlight.withValues(alpha: 0),
                  ],
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Glass pane shaped for a modal bottom sheet (rounded top, denser tint).
class GlassSheet extends StatelessWidget {
  final Widget child;

  const GlassSheet({super.key, required this.child});

  static const radius = BorderRadius.vertical(top: Radius.circular(24));

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GlassSurface(
      borderRadius: radius,
      blurSigma: 30,
      showBorder: false,
      tint: c.surface.withValues(alpha: isDark ? 0.82 : 0.86),
      child: child,
    );
  }
}

/// Drop-in for [showModalBottomSheet] that renders the sheet on a
/// [GlassSheet]. The builder's widget should not paint its own opaque
/// background.
Future<T?> showGlassBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool showDragHandle = false,
  bool useSafeArea = false,
  bool isDismissible = true,
  bool enableDrag = true,
  BoxConstraints? constraints,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    constraints: constraints,
    backgroundColor: Colors.transparent,
    elevation: 0,
    builder: (sheetContext) => GlassSheet(
      child: showDragHandle
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _GlassDragHandle(),
                Flexible(child: builder(sheetContext)),
              ],
            )
          : builder(sheetContext),
    ),
  );
}

class _GlassDragHandle extends StatelessWidget {
  const _GlassDragHandle();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: context.colors.textFaint,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}
