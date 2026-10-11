// lib/widgets/stats/records_card.dart
//
// You → Stats "RECORDS": the former Personal Records card and Best Efforts
// preview merged, every metric kept and each shown once.
//
//  • 5K / 10K / Half / Marathon — time, pace and date. These are the #1 Best
//    Efforts (PREngine reads them from Best Efforts), so the values are the
//    same ones both old cards showed. Tap → that distance's leaderboard.
//  • Best avg pace / Longest run — whole-run records from PREngine.
//  • Shorter: 400m / 1K / 1 mi / 3K Best Efforts. Tap → leaderboard.
//  • "All best efforts" → the full leaderboard (opens on 5K, as before).

import 'package:flutter/material.dart';

import '../../engines/pr_engine.dart';
import '../../services/best_efforts_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/database_service.dart' show BestEffortRecord;
import 'stats_card.dart';

class RecordsCard extends StatelessWidget {
  final PRResults records;
  final Map<DistanceCategory, BestEffortRecord> bestEfforts;
  final void Function(DistanceCategory category) onCategoryTap;
  final VoidCallback onSeeAll;
  final String Function(DateTime date) formatDate;

  static const shorterCategories = [
    DistanceCategory.m400,
    DistanceCategory.k1,
    DistanceCategory.mi1,
    DistanceCategory.k3,
  ];

  const RecordsCard({
    super.key,
    required this.records,
    required this.bestEfforts,
    required this.onCategoryTap,
    required this.onSeeAll,
    required this.formatDate,
  });

  @override
  Widget build(BuildContext context) {
    final main = [
      (DistanceCategory.k5, '5K', records.best5K),
      (DistanceCategory.k10, '10K', records.best10K),
      (DistanceCategory.half, 'Half', records.bestHalf),
      (DistanceCategory.marathon, 'Marathon', records.bestMarathon),
    ];
    Widget tile(int i) => _RaceTile(
      key: Key('records-tile-${main[i].$1.name}'),
      label: main[i].$2,
      entry: main[i].$3,
      formatDate: formatDate,
      onTap: () => onCategoryTap(main[i].$1),
    );

    return StatsCard(
      key: const Key('records-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatsCardHeader(
            'Records',
            trailing: StatsLink(
              key: const Key('records-see-all'),
              label: 'All best efforts',
              onTap: onSeeAll,
            ),
          ),
          const SizedBox(height: 6),
          _pair(tile(0), tile(1)),
          const SizedBox(height: 8),
          _pair(tile(2), tile(3)),
          const SizedBox(height: 8),
          _pair(
            _WholeRunTile(
              key: const Key('records-best-avg-pace'),
              label: 'Best avg pace',
              entry: records.bestAvgPace,
              formatDate: formatDate,
            ),
            _WholeRunTile(
              key: const Key('records-longest-run'),
              label: 'Longest run',
              entry: records.longestRun,
              formatDate: formatDate,
            ),
          ),
          const SizedBox(height: 14),
          Divider(height: 1, thickness: 1, color: context.colors.divider),
          const SizedBox(height: 12),
          StatsSectionLabel('Shorter'),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < shorterCategories.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _ShortTile(
                    key: Key('records-shorter-${shorterCategories[i].name}'),
                    category: shorterCategories[i],
                    record: bestEfforts[shorterCategories[i]],
                    onTap: () => onCategoryTap(shorterCategories[i]),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _pair(Widget a, Widget b) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: a),
        const SizedBox(width: 8),
        Expanded(child: b),
      ],
    ),
  );
}

BoxDecoration _tileDecoration(AppColors c) => BoxDecoration(
  color: c.background,
  border: Border.all(color: c.divider),
  borderRadius: BorderRadius.circular(8),
);

TextStyle _tileLabel(StatsPalette p) => TextStyle(
  fontSize: 11,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.6,
  color: p.label,
);

class _RaceTile extends StatelessWidget {
  final String label;
  final PREntry? entry;
  final String Function(DateTime) formatDate;
  final VoidCallback onTap;

  const _RaceTile({
    super.key,
    required this.label,
    required this.entry,
    required this.formatDate,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    final e = entry;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Ink(
          decoration: _tileDecoration(c),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label.toUpperCase(), style: _tileLabel(p)),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  e?.value ?? '—',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    color: e == null ? p.label : c.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                e?.unit ?? 'Not run yet',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: c.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (e?.setOn != null) ...[
                const SizedBox(height: 6),
                Text(
                  formatDate(e!.setOn!),
                  style: TextStyle(fontSize: 11, color: p.label),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _WholeRunTile extends StatelessWidget {
  final String label;
  final PREntry entry;
  final String Function(DateTime) formatDate;

  const _WholeRunTile({
    super.key,
    required this.label,
    required this.entry,
    required this.formatDate,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    return Container(
      decoration: _tileDecoration(c),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _tileLabel(p),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  entry.value,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (entry.unit != null) ...[
                  const SizedBox(width: 3),
                  Text(
                    entry.unit!,
                    style: TextStyle(fontSize: 11, color: p.label),
                  ),
                ],
              ],
            ),
          ),
          if (entry.setOn != null) ...[
            const SizedBox(height: 6),
            Text(
              formatDate(entry.setOn!),
              style: TextStyle(fontSize: 11, color: p.label),
            ),
          ],
        ],
      ),
    );
  }
}

class _ShortTile extends StatelessWidget {
  final DistanceCategory category;
  final BestEffortRecord? record;
  final VoidCallback onTap;

  const _ShortTile({
    super.key,
    required this.category,
    required this.record,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    final r = record;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Ink(
          decoration: BoxDecoration(
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    category.label,
                    maxLines: 1,
                    style: TextStyle(fontSize: 11, color: p.label),
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      r == null
                          ? '—'
                          : BestEffortsService.formatElapsed(r.elapsedSeconds),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: r == null ? p.label : c.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
