// lib/widgets/run_stat_row.dart
//
// The TIME / DISTANCE / PACE row of the live-run stats card. All values share
// one font size (scaled down together when the widest one would not fit its
// column) and units are a small suffix, so the three columns read as one set.

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

class RunStat {
  final String label;
  final String value;

  /// Small suffix after the value ("km", "/km", "/5.0 km"). Units that start
  /// with "/" attach directly, others get a space.
  final String? unit;

  /// Overrides the default value colour (e.g. stale pace, countdown done).
  final Color? valueColor;

  const RunStat({
    required this.label,
    required this.value,
    this.unit,
    this.valueColor,
  });
}

class RunStatRow extends StatelessWidget {
  static const double valueSize = 32;
  static const double unitSize = 14;

  /// Space kept free at the right of each column.
  static const double columnGap = 8;

  final List<RunStat> stats;

  const RunStatRow({super.key, required this.stats});

  static TextSpan _span(
    RunStat s,
    double scale,
    Color valueColor,
    Color unitColor,
  ) {
    final unit = s.unit;
    return TextSpan(
      text: s.value,
      style: TextStyle(
        fontSize: valueSize * scale,
        fontWeight: FontWeight.w600,
        color: s.valueColor ?? valueColor,
        letterSpacing: -0.3,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      children: [
        if (unit != null && unit.isNotEmpty)
          TextSpan(
            text: unit.startsWith('/') ? unit : ' $unit',
            style: TextStyle(
              fontSize: unitSize * scale,
              fontWeight: FontWeight.w600,
              color: unitColor,
              letterSpacing: 0,
            ),
          ),
      ],
    );
  }

  /// One scale for every column: the widest value decides.
  @visibleForTesting
  static double sharedScale(
    List<RunStat> stats,
    double maxWidth,
    TextDirection dir,
    Color valueColor,
    Color unitColor,
  ) {
    if (stats.isEmpty) return 1;
    final avail = maxWidth / stats.length - columnGap;
    var widest = 0.0;
    for (final s in stats) {
      final tp = TextPainter(
        text: _span(s, 1, valueColor, unitColor),
        textDirection: dir,
        maxLines: 1,
      )..layout();
      if (tp.width > widest) widest = tp.width;
      tp.dispose();
    }
    if (widest <= avail || widest == 0) return 1;
    return (avail / widest).clamp(0.5, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dir = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = sharedScale(
          stats,
          constraints.maxWidth,
          dir,
          c.textPrimary,
          c.textTertiary,
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final s in stats)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.textTertiary,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text.rich(
                      _span(s, scale, c.textPrimary, c.textTertiary),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.visible,
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
