import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../engines/achievement_engine.dart' as achieve;
import '../utils/unit_utils.dart';
import '../widgets/achievement_tile.dart';
import '../widgets/ambient_scaffold.dart';

/// Every achievement earned so far, with what is closest to being earned next.
class MilestonesScreen extends StatelessWidget {
  final List<achieve.Achievement> achievements;

  /// The closest milestones still to earn (see `AchievementEngine.upcoming`).
  final List<achieve.UpcomingMilestone> upNext;

  const MilestonesScreen({
    super.key,
    required this.achievements,
    this.upNext = const [],
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final sorted = sortAchievements(achievements);

    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        title: Text(
          'Milestones',
          style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
        ),
        iconTheme: IconThemeData(color: c.textPrimary),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (upNext.isNotEmpty) ...[
            _label(c, 'UP NEXT'),
            const SizedBox(height: 12),
            for (final m in upNext) ...[
              _UpNextRow(milestone: m),
              const SizedBox(height: 12),
            ],
            const SizedBox(height: 12),
          ],
          _label(c, sorted.isEmpty ? 'EARNED' : 'EARNED · ${sorted.length}'),
          const SizedBox(height: 12),
          if (sorted.isEmpty)
            Text(
              'Nothing earned yet. Finish a run to earn your first milestone.',
              key: const Key('milestones-empty'),
              style: TextStyle(
                fontSize: 14,
                color: c.textSecondary,
                height: 1.4,
              ),
            )
          else
            for (var i = 0; i < sorted.length; i++)
              AchievementTile(
                achievement: sorted[i],
                onPage: true,
                margin: EdgeInsets.only(bottom: i < sorted.length - 1 ? 12 : 0),
              ),
        ],
      ),
    );
  }

  Widget _label(AppColors c, String text) => Semantics(
    header: true,
    child: Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: c.textTertiary,
        letterSpacing: 1.2,
      ),
    ),
  );
}

class _UpNextRow extends StatelessWidget {
  final achieve.UpcomingMilestone milestone;

  const _UpNextRow({required this.milestone});

  static String _num(double v, bool miles, achieve.MilestoneUnit unit) {
    if (unit == achieve.MilestoneUnit.runs) return v.round().toString();
    final x = miles ? v * 0.621371 : v;
    if ((x - x.round()).abs() < 0.05) return x.round().toString();
    return x < 10 ? x.toStringAsFixed(1) : x.round().toString();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ValueListenableBuilder<bool>(
      valueListenable: UnitUtils.useMilesNotifier,
      builder: (context, miles, _) {
        final m = milestone;
        final unitText = m.unit == achieve.MilestoneUnit.runs
            ? (m.target == 1 ? 'run' : 'runs')
            : UnitUtils.unitLabel(miles);
        final progress =
            '${_num(m.current, miles, m.unit)} of '
            '${_num(m.target, miles, m.unit)} $unitText';
        return Semantics(
          container: true,
          label: '${m.title}. $progress.',
          excludeSemantics: true,
          child: Container(
            key: ValueKey('up-next-${m.title}'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: c.surface,
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        m.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      progress,
                      style: TextStyle(
                        fontSize: 12,
                        color: c.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: m.fraction,
                    minHeight: 6,
                    backgroundColor: c.divider,
                    valueColor: AlwaysStoppedAnimation<Color>(c.chartAccent),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
