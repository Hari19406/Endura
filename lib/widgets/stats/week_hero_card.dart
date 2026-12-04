// lib/widgets/stats/week_hero_card.dart
//
// You → Stats "THIS WEEK" hero: the week's distance as the screen's one big
// number, the change vs the previous week, a Mon–Sun distance strip (tap a
// day for its distance), and time / runs underneath. Pure layout — the
// screen passes in per-day kilometres and totals it already computes.

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../utils/unit_utils.dart';
import '../week_nav_arrow.dart';
import 'stats_card.dart';

class WeekHeroCard extends StatefulWidget {
  /// Monday of the shown week.
  final DateTime weekStart;

  /// Kilometres per day, Monday first. Always 7 entries.
  final List<double> dayKm;
  final int totalSeconds;
  final int runCount;

  /// Total km of the week before; null hides the comparison.
  final double? previousWeekKm;

  final bool isCurrentWeek;

  /// Index (0 = Mon) of today, highlighted only on the current week.
  final int todayIndex;
  final bool useMiles;

  final VoidCallback? onPreviousWeek;
  final VoidCallback? onNextWeek;
  final VoidCallback onCurrentWeek;

  const WeekHeroCard({
    super.key,
    required this.weekStart,
    required this.dayKm,
    required this.totalSeconds,
    required this.runCount,
    required this.previousWeekKm,
    required this.isCurrentWeek,
    required this.todayIndex,
    required this.useMiles,
    required this.onPreviousWeek,
    required this.onNextWeek,
    required this.onCurrentWeek,
  }) : assert(dayKm.length == 7);

  @override
  State<WeekHeroCard> createState() => _WeekHeroCardState();
}

class _WeekHeroCardState extends State<WeekHeroCard> {
  int? _selectedDay;

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  static const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  static const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  void didUpdateWidget(WeekHeroCard old) {
    super.didUpdateWidget(old);
    if (old.weekStart != widget.weekStart) _selectedDay = null;
  }

  double get _totalKm => widget.dayKm.fold(0.0, (a, b) => a + b);

  String _dist(double km) =>
      UnitUtils.displayDistance(km, widget.useMiles).toStringAsFixed(1);
  String get _unit => UnitUtils.unitLabel(widget.useMiles);
  String _dm(DateTime d) => '${d.day} ${_months[d.month - 1]}';

  String get _rangeText {
    final start = widget.weekStart;
    final end = DateTime(start.year, start.month, start.day + 6);
    return start.month == end.month
        ? '${start.day} – ${_dm(end)}'
        : '${_dm(start)} – ${_dm(end)}';
  }

  static String _duration(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    if (h > 0) {
      return m > 0 ? '${h}h ${m.toString().padLeft(2, '0')}m' : '${h}h';
    }
    return '${m}m';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 360;

    return StatsCard(
      key: const Key('week-hero-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: label + ‹ range ›. The 48dp arrows overhang 14px into
          // the card padding so the chevrons line up with the content edge;
          // on narrow phones the date range scales down, never overflows.
          SizedBox(
            height: WeekNavArrow.tapTarget,
            child: LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  Expanded(
                    child: StatsSectionLabel(
                      widget.isCurrentWeek ? 'This week' : 'Week',
                    ),
                  ),
                  Transform.translate(
                    offset: const Offset(14, 0),
                    child: ConstrainedBox(
                      // Leave ~80px for the section label.
                      constraints: BoxConstraints(
                        maxWidth: (box.maxWidth - 80 + 14).clamp(
                          2 * WeekNavArrow.tapTarget,
                          double.infinity,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          WeekNavArrow(
                            forward: false,
                            onPressed: widget.onPreviousWeek,
                          ),
                          Flexible(
                            child: InkWell(
                              key: const Key('week-hero-range'),
                              onTap: widget.onCurrentWeek,
                              borderRadius: BorderRadius.circular(6),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 44,
                                ),
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      _rangeText,
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        color: c.textSecondary,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          WeekNavArrow(
                            forward: true,
                            onPressed: widget.onNextWeek,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 2),
          // Hero distance.
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _dist(_totalKm),
                    key: const Key('week-hero-distance'),
                    style: TextStyle(
                      fontSize: narrow ? 52 : 60,
                      fontWeight: FontWeight.w800,
                      height: 1.0,
                      letterSpacing: narrow ? -2 : -2.4,
                      color: c.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _unit,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: p.label,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _delta(c, p),
          if (!widget.isCurrentWeek) ...[
            const SizedBox(height: 4),
            TextButton(
              key: const Key('week-hero-back-to-current'),
              onPressed: widget.onCurrentWeek,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 44),
                foregroundColor: c.textPrimary,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('Back to this week'),
            ),
          ],
          const SizedBox(height: 14),
          _dayStrip(c, p),
          const SizedBox(height: 8),
          Text(
            _dayCaption(),
            key: const Key('week-hero-day-caption'),
            style: TextStyle(fontSize: 12, color: p.label, height: 1.4),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.only(top: 16),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.divider)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _kv(c, p, _duration(widget.totalSeconds), 'Time'),
                ),
                Expanded(
                  child: _kv(
                    c,
                    p,
                    '${widget.runCount}',
                    widget.runCount == 1 ? 'Run' : 'Runs',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _delta(AppColors c, StatsPalette p) {
    final prev = widget.previousWeekKm;
    if (widget.runCount == 0 && widget.isCurrentWeek) {
      return Text(
        'No runs this week yet.',
        key: const Key('week-hero-delta'),
        style: TextStyle(fontSize: 13, color: c.textSecondary),
      );
    }
    if (prev == null || prev <= 0) return const SizedBox.shrink();
    final pct = ((_totalKm - prev) / prev * 100).round();
    final text = pct == 0
        ? 'Same distance as previous week'
        : '${pct.abs()}% vs previous week (${_dist(prev)} $_unit)';
    return Row(
      key: const Key('week-hero-delta'),
      children: [
        if (pct != 0) ...[
          Text(
            pct > 0 ? '▲' : '▼',
            style: TextStyle(fontSize: 11, color: pct > 0 ? p.chart : p.label),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              color: c.textSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _dayStrip(AppColors c, StatsPalette p) {
    final maxKm = widget.dayKm.fold(0.0, (m, v) => v > m ? v : m);
    return Row(
      key: const Key('week-hero-days'),
      children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Semantics(
              button: true,
              label:
                  '${_dayNames[i]}: '
                  '${widget.dayKm[i] > 0 ? '${_dist(widget.dayKm[i])} $_unit' : 'no run'}',
              child: InkWell(
                key: Key('week-hero-day-$i'),
                borderRadius: BorderRadius.circular(6),
                onTap: () =>
                    setState(() => _selectedDay = _selectedDay == i ? null : i),
                child: ExcludeSemantics(child: _dayColumn(c, p, i, maxKm)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _dayColumn(AppColors c, StatsPalette p, int i, double maxKm) {
    final km = widget.dayKm[i];
    final isToday = widget.isCurrentWeek && i == widget.todayIndex;
    final highlighted = _selectedDay == i || (_selectedDay == null && isToday);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
      child: Column(
        children: [
          SizedBox(
            height: 40,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: km > 0
                  ? Container(
                      height: (km / maxKm * 40).clamp(6.0, 40.0),
                      constraints: const BoxConstraints(maxWidth: 22),
                      decoration: BoxDecoration(
                        color: highlighted ? p.chart : p.chartPast,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    )
                  : Container(
                      width: 5,
                      height: 5,
                      margin: const EdgeInsets.only(bottom: 1),
                      decoration: BoxDecoration(
                        color: c.divider,
                        shape: BoxShape.circle,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _dayLetters[i],
            style: TextStyle(
              fontSize: 11,
              fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
              color: highlighted ? c.textPrimary : p.label,
            ),
          ),
        ],
      ),
    );
  }

  String _dayCaption() {
    final day = _selectedDay;
    if (day != null) {
      final date = DateTime(
        widget.weekStart.year,
        widget.weekStart.month,
        widget.weekStart.day + day,
      );
      final km = widget.dayKm[day];
      return '${_dayNames[day]} ${_dm(date)} · '
          '${km > 0 ? '${_dist(km)} $_unit' : 'No run'}';
    }
    if (_totalKm <= 0) return 'Tap a day to see its distance.';
    var longest = 0;
    for (var i = 1; i < 7; i++) {
      if (widget.dayKm[i] > widget.dayKm[longest]) longest = i;
    }
    return 'Longest: ${_dayNames[longest]} · '
        '${_dist(widget.dayKm[longest])} $_unit';
  }

  Widget _kv(AppColors c, StatsPalette p, String value, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        value,
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
          color: c.textPrimary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      const SizedBox(height: 3),
      Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.5,
          color: p.label,
        ),
      ),
    ],
  );
}
