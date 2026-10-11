import 'package:flutter/material.dart';

import '../screens/race_history_screen.dart';
import '../services/best_efforts_service.dart';
import '../theme/app_colors.dart';
import '../utils/observed_performance.dart';
import 'stats/stats_card.dart';

/// You-tab "Current Performance" card: what the athlete's recent measured Best
/// Efforts suggest they could run at 5K / 10K / half / marathon, next to their
/// actual best. It is an observation only — separate from the training plan and
/// its paces — and a race-history entry point.
class ObservedPerformanceCard extends StatefulWidget {
  /// Loads the Best Efforts (3K and up, last 12 months) the predictions use.
  final Future<List<ObservedEffort>> Function(DateTime since) loadEfforts;

  /// The athlete's actual all-time bests (seconds), shown beside predictions.
  final Map<DistanceCategory, int> bests;

  /// Wired to the race-history screen by default; overridable for tests.
  final VoidCallback? onRaceHistory;
  final DateTime? now;

  const ObservedPerformanceCard({
    super.key,
    required this.loadEfforts,
    this.bests = const {},
    this.onRaceHistory,
    this.now,
  });

  @override
  State<ObservedPerformanceCard> createState() =>
      _ObservedPerformanceCardState();
}

class _ObservedPerformanceCardState extends State<ObservedPerformanceCard> {
  List<RacePrediction>? _predictions;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final now = widget.now ?? DateTime.now();
    List<RacePrediction> result;
    try {
      final efforts = await widget.loadEfforts(
        now.subtract(const Duration(days: ObservedPerformance.windowDays)),
      );
      result = ObservedPerformance.predict(efforts, now: now);
    } catch (_) {
      result = const [];
    }
    if (mounted) setState(() => _predictions = result);
  }

  @override
  Widget build(BuildContext context) {
    // While loading, the card still renders at its usual size (placeholder
    // rows) so it doesn't pop in and push the sections below it down.
    final preds = _predictions;
    final c = context.colors;
    final p = StatsPalette.of(context);

    return StatsCard(
      key: const Key('observed-performance-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatsCardHeader(
            'Current performance',
            trailing: StatsLink(
              key: const Key('observed-performance-race-history'),
              label: 'Race history',
              onTap:
                  widget.onRaceHistory ??
                  () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const RaceHistoryScreen(),
                    ),
                  ),
            ),
          ),
          Text(
            'Observed from your recent Best Efforts — separate from your '
            'training plan paces.',
            key: const Key('observed-performance-caption'),
            style: TextStyle(fontSize: 12, color: p.label, height: 1.4),
          ),
          const SizedBox(height: 12),
          if (preds != null && preds.isEmpty)
            Text(
              'Not enough recent data yet. Run a 3K or longer Best Effort '
              'to see predictions.',
              key: const Key('observed-performance-empty'),
              style: TextStyle(fontSize: 13, color: c.textSecondary),
            )
          else
            Table(
              columnWidths: const {
                0: FlexColumnWidth(),
                1: IntrinsicColumnWidth(),
                2: IntrinsicColumnWidth(),
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                _legendRow(c, p),
                if (preds == null)
                  for (final category in ObservedPerformance.targets)
                    _tableRow(
                      c,
                      p,
                      key: Key('observed-loading-${category.name}'),
                      label: category.label,
                      predicted: null,
                      best: null,
                    )
                else
                  for (final pred in preds)
                    _tableRow(
                      c,
                      p,
                      key: Key('observed-row-${pred.category.name}'),
                      label: pred.category.label,
                      predicted: pred.predictedSeconds,
                      best: widget.bests[pred.category],
                    ),
              ],
            ),
        ],
      ),
    );
  }

  /// Predicted = dashed outline (an estimate); Your best = solid (measured).
  TableRow _legendRow(AppColors c, StatsPalette p) {
    final style = TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.8,
      color: p.label,
    );
    return TableRow(
      children: [
        const SizedBox.shrink(),
        Padding(
          padding: const EdgeInsets.only(left: 10, bottom: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              CustomPaint(
                painter: _DashedBoxPainter(color: p.label, radius: 3),
                child: const SizedBox(width: 10, height: 10),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('PREDICTED', style: style),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 14, bottom: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: c.textSecondary,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('YOUR BEST', style: style),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// One distance. [predicted] null = loading placeholder ("–:––" in the
  /// same text style, so the row height does not change when data lands).
  TableRow _tableRow(
    AppColors c,
    StatsPalette p, {
    required Key key,
    required String label,
    required int? predicted,
    required int? best,
  }) => TableRow(
    children: [
      KeyedSubtree(
        key: key,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: c.textSecondary),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 10, top: 3, bottom: 3),
        child: Align(
          alignment: Alignment.centerRight,
          child: CustomPaint(
            painter: _DashedBoxPainter(color: p.label, radius: 6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '≈',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: p.label,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    predicted == null
                        ? '–:––'
                        : BestEffortsService.formatElapsed(predicted),
                    style: _timeStyle(
                      predicted == null ? p.label : c.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(left: 14),
        child: Text(
          predicted == null
              ? ''
              : (best == null ? '—' : BestEffortsService.formatElapsed(best)),
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: best == null ? p.label : c.textSecondary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ],
  );

  TextStyle _timeStyle(Color color) => TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w800,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

/// Dashed rounded-rect outline: the "estimate" mark for predicted times.
class _DashedBoxPainter extends CustomPainter {
  final Color color;
  final double radius;

  const _DashedBoxPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.75),
          Radius.circular(radius),
        ),
      );
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 3), paint);
        d += 6;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBoxPainter old) =>
      old.color != color || old.radius != radius;
}
