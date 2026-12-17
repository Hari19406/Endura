// lib/widgets/stats/consistency_card.dart
//
// You → Stats "CONSISTENCY": the weekly streak (weeks in a row hitting the
// runs-per-week target) over a 12-month activity heatmap — one column per
// Monday-week, one row per weekday, shaded by that day's distance relative
// to the runner's own days. A dot under each column marks a week that hit
// the target, which is what the streak counts. Tap a day to read it.
// Mockup: docs/prototypes/activity_heatmap/ (option A, approved 2026-11-04).

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../services/consistency_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/activity_heatmap.dart';
import '../../utils/unit_utils.dart';
import 'stats_card.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Headline + subline for the streak block.
@visibleForTesting
({String title, String subtitle}) streakCopy(
  ConsistencyData s, {
  required DateTime now,
  required bool ranToday,
}) {
  final title = s.currentStreak > 0
      ? '${s.currentStreak}-week streak'
      : s.longestStreak > 0
      ? 'Streak ended'
      : 'No streak yet';
  final target = s.weeklyTarget;
  if (s.longestStreak == 0 && s.runsThisWeek == 0) {
    return (
      title: title,
      subtitle: target == 1
          ? 'Run once in a week to start one'
          : 'Run $target times in a week to start one',
    );
  }
  if (s.targetHitThisWeek) {
    return (title: title, subtitle: "This week's target hit");
  }
  final left = target - s.runsThisWeek;
  // Days still open this week, today included unless it already has a run.
  final daysLeft = 8 - now.weekday - (ranToday ? 1 : 0);
  final progress = '${s.runsThisWeek} of $target this week';
  if (left > daysLeft) return (title: title, subtitle: progress);
  final outcome = s.currentStreak > 0
      ? 'keeps it going'
      : s.longestStreak > 0
      ? 'starts a new one'
      : 'starts one';
  return (title: title, subtitle: '$progress · $left more by Sunday $outcome');
}

class ConsistencyCard extends StatefulWidget {
  final ActivityHeatmapData data;
  final bool useMiles;

  /// A day was tapped; true when it had a run (analytics).
  final ValueChanged<bool>? onDayTapped;

  /// "Open run" on the selected day. Null hides the button.
  final ValueChanged<HeatmapRun>? onOpenRun;

  const ConsistencyCard({
    super.key,
    required this.data,
    required this.useMiles,
    this.onDayTapped,
    this.onOpenRun,
  });

  @override
  State<ConsistencyCard> createState() => _ConsistencyCardState();
}

class _ConsistencyCardState extends State<ConsistencyCard> {
  DateTime? _selected;

  ActivityHeatmapData get _data => widget.data;

  @override
  void didUpdateWidget(ConsistencyCard old) {
    super.didUpdateWidget(old);
    // A deleted run can leave the selection on a day that's now empty —
    // that's fine (it reads "Rest day"), but drop it if it left the range.
    final sel = _selected;
    if (sel != null &&
        (sel.isBefore(_data.firstMonday) || sel.isAfter(_data.today))) {
      _selected = null;
    }
  }

  void _onTapDay(DateTime day) {
    if (day.isAfter(_data.today)) return;
    setState(() => _selected = day);
    widget.onDayTapped?.call(_data.dayFor(day) != null);
  }

  /// One run → open it. Several → a short list to pick from.
  Future<void> _openDay(BuildContext context, ActivityDay day) async {
    final open = widget.onOpenRun!;
    final runs = day.runs.where((r) => r.runId != null).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    if (runs.isEmpty) return;
    if (runs.length == 1) {
      open(runs.first);
      return;
    }
    final c = context.colors;
    final useMiles = widget.useMiles;
    final picked = await showModalBottomSheet<HeatmapRun>(
      context: context,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${runs.length} runs this day',
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              for (final r in runs)
                ListTile(
                  key: Key('consistency-day-run-${r.runId}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${r.date.hour.toString().padLeft(2, '0')}:'
                    '${r.date.minute.toString().padLeft(2, '0')}  ·  '
                    '${UnitUtils.displayDistance(r.km, useMiles).toStringAsFixed(1)} '
                    '${UnitUtils.unitLabel(useMiles)}',
                    style: TextStyle(color: c.textPrimary, fontSize: 15),
                  ),
                  trailing: Icon(
                    PhosphorIconsRegular.caretRight,
                    color: c.textTertiary,
                    size: 18,
                  ),
                  onTap: () => Navigator.pop(sheetCtx, r),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) open(picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    // Empty cells: a faint wash of the text colour — light on dark, dark on
    // light — from theme tokens, not hardcoded white/black.
    final heat = _HeatColors(
      empty: c.textPrimary.withValues(alpha: 0.06),
      chart: p.chart,
    );
    final selected = _selected ?? _data.lastActiveDay;

    return StatsCard(
      key: const Key('consistency-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatsCardHeader(
            'Consistency',
            trailing: Text(
              'Last 12 months',
              style: TextStyle(fontSize: 12, color: p.label),
            ),
          ),
          _StreakRow(data: _data, heat: heat),
          const SizedBox(height: 18),
          _HeatGrid(
            data: _data,
            heat: heat,
            selected: _selected,
            onTapDay: _onTapDay,
          ),
          if (_data.isEmpty) ...[
            const SizedBox(height: 14),
            Center(
              child: Text(
                'Your first run lights this up.',
                style: TextStyle(fontSize: 13, color: c.textSecondary),
              ),
            ),
          ] else ...[
            if (selected != null) ...[
              const SizedBox(height: 14),
              _DayDetail(
                day: selected,
                activity: _data.dayFor(selected),
                useMiles: widget.useMiles,
                fill: heat.empty,
                onOpen: widget.onOpenRun == null
                    ? null
                    : (day) => _openDay(context, day),
              ),
            ],
            const SizedBox(height: 14),
            Container(height: 1, color: c.divider),
            const SizedBox(height: 14),
            _Footer(data: _data, useMiles: widget.useMiles, heat: heat),
          ],
        ],
      ),
    );
  }
}

class _HeatColors {
  final Color empty;
  final Color chart;
  const _HeatColors({required this.empty, required this.chart});

  static const _alphas = [0.24, 0.45, 0.70, 1.0];

  Color level(int l) =>
      l == 0 ? empty : chart.withValues(alpha: _alphas[l - 1]);
}

// ── Streak headline ─────────────────────────────────────────────────────────

class _StreakRow extends StatelessWidget {
  final ActivityHeatmapData data;
  final _HeatColors heat;
  const _StreakRow({required this.data, required this.heat});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    final s = data.streak;
    final active = s.currentStreak > 0;
    final copy = streakCopy(
      s,
      now: data.today,
      ranToday: data.dayFor(data.today) != null,
    );
    final showDots = !(s.longestStreak == 0 && s.runsThisWeek == 0);

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: active ? p.chart.withValues(alpha: 0.14) : heat.empty,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              PhosphorIconsFill.flame,
              size: 22,
              color: active ? p.chart : c.textFaint,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  copy.title,
                  key: const Key('consistency-streak-title'),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    height: 1.1,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text.rich(
                  TextSpan(
                    children: [
                      if (showDots)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: _TargetDots(
                            done: s.targetHitThisWeek
                                ? s.weeklyTarget
                                : s.runsThisWeek,
                            target: s.weeklyTarget,
                            on: p.chart,
                            off: heat.empty,
                            rim: c.textFaint,
                          ),
                        ),
                      TextSpan(text: copy.subtitle),
                    ],
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: c.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (s.longestStreak > 0) ...[
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${s.longestStreak} wk',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'BEST',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                    color: p.label,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TargetDots extends StatelessWidget {
  final int done;
  final int target;
  final Color on;
  final Color off;
  final Color rim;

  const _TargetDots({
    required this.done,
    required this.target,
    required this.on,
    required this.off,
    required this.rim,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < target; i++)
          Container(
            width: 7,
            height: 7,
            margin: EdgeInsets.only(left: i == 0 ? 0 : 4),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < done ? on : off,
              border: i < done ? null : Border.all(color: rim),
            ),
          ),
      ],
    ),
  );
}

// ── Heatmap grid ────────────────────────────────────────────────────────────

const double _cell = 13;
const double _gap = 3;
const double _pitch = _cell + _gap;
const double _monthRow = 14;
const double _dotRow = 10;
const double _padX = 3;
const double _gridTop = _monthRow + _gap;
const double _gridHeight = _gridTop + 7 * _pitch + _dotRow;

class _HeatGrid extends StatelessWidget {
  final ActivityHeatmapData data;
  final _HeatColors heat;
  final DateTime? selected;
  final ValueChanged<DateTime> onTapDay;

  const _HeatGrid({
    required this.data,
    required this.heat,
    required this.selected,
    required this.onTapDay,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    final width = data.weekCount * _pitch - _gap + 2 * _padX;
    final labelStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      color: p.label,
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Weekday labels on alternate rows, like a wall calendar.
        SizedBox(
          height: _gridHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: _gridTop),
              for (var r = 0; r < 7; r++)
                SizedBox(
                  height: _pitch,
                  child: r.isEven && r < 6
                      ? Text(_weekdays[r], style: labelStyle)
                      : null,
                ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          // Reversed so it opens on the current week; drag right for older.
          child: SingleChildScrollView(
            key: const Key('consistency-heatmap-scroll'),
            scrollDirection: Axis.horizontal,
            reverse: true,
            clipBehavior: Clip.hardEdge,
            child: Semantics(
              label:
                  '${data.activeDays} active days in the last 12 months. '
                  'Tap a day for its distance.',
              child: GestureDetector(
                key: const Key('consistency-heatmap'),
                behavior: HitTestBehavior.opaque,
                // One tap area for the whole grid, snapped to the nearest
                // day: 13px cells are too small to hit one by one.
                onTapUp: (d) {
                  final week = ((d.localPosition.dx - _padX) / _pitch)
                      .floor()
                      .clamp(0, data.weekCount - 1);
                  final row = ((d.localPosition.dy - _gridTop) / _pitch)
                      .floor()
                      .clamp(0, 6);
                  onTapDay(data.dayAt(week, row));
                },
                child: CustomPaint(
                  size: Size(width, _gridHeight),
                  painter: _HeatPainter(
                    data: data,
                    heat: heat,
                    selected: selected,
                    outline: c.textPrimary,
                    labelStyle: labelStyle,
                    dotOff: c.textFaint,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HeatPainter extends CustomPainter {
  final ActivityHeatmapData data;
  final _HeatColors heat;
  final DateTime? selected;
  final Color outline;
  final TextStyle labelStyle;
  final Color dotOff;

  _HeatPainter({
    required this.data,
    required this.heat,
    required this.selected,
    required this.outline,
    required this.labelStyle,
    required this.dotOff,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint();
    final stroke = Paint()..style = PaintingStyle.stroke;
    const radius = Radius.circular(3);
    var lastLabel = -3;

    for (var w = 0; w < data.weekCount; w++) {
      final x = _padX + w * _pitch;

      // Month label over the column holding the 1st, if there's room.
      for (var i = 0; i < 7; i++) {
        final d = data.dayAt(w, i);
        if (d.day == 1 && w - lastLabel > 2) {
          final tp = TextPainter(
            text: TextSpan(text: _months[d.month - 1], style: labelStyle),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(canvas, Offset(x, (_monthRow - tp.height) / 2));
          lastLabel = w;
          break;
        }
      }

      for (var i = 0; i < 7; i++) {
        final day = data.dayAt(w, i);
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(x, _gridTop + i * _pitch, _cell, _cell),
          radius,
        );
        if (day.isAfter(data.today)) {
          stroke
            ..color = heat.empty
            ..strokeWidth = 1;
          canvas.drawRRect(rect.deflate(0.5), stroke);
          continue;
        }
        fill.color = heat.level(data.levelFor(day));
        canvas.drawRRect(rect, fill);
        final isSelected = selected != null && day == selected;
        if (isSelected || day == data.today) {
          stroke
            ..color = outline
            ..strokeWidth = isSelected ? 2 : 1.5;
          canvas.drawRRect(rect.inflate(isSelected ? 1.5 : 1), stroke);
        }
      }

      // Week marker: filled = target hit, ring = this week (still open).
      final center = Offset(x + _cell / 2, _gridTop + 7 * _pitch + _dotRow / 2);
      final isCurrent = w == data.weekCount - 1;
      if (!data.isEmpty && data.weekHit(w)) {
        fill.color = heat.chart;
        canvas.drawCircle(center, 2.5, fill);
      } else if (isCurrent && !data.isEmpty) {
        stroke
          ..color = heat.chart
          ..strokeWidth = 1;
        canvas.drawCircle(center, 2, stroke);
      } else {
        fill.color = heat.empty;
        canvas.drawCircle(center, 2.5, fill);
        stroke
          ..color = dotOff.withValues(alpha: 0.6)
          ..strokeWidth = 1;
        canvas.drawCircle(center, 2, stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_HeatPainter old) =>
      old.data != data ||
      old.selected != selected ||
      old.heat.chart != heat.chart ||
      old.heat.empty != heat.empty ||
      old.outline != outline;
}

// ── Tapped day ──────────────────────────────────────────────────────────────

/// Read-only: the cells are too small to label, so this says what the
/// selected one is. Opening runs is History's job.
class _DayDetail extends StatelessWidget {
  final DateTime day;
  final ActivityDay? activity;
  final bool useMiles;
  final Color fill;

  /// Opens this day's run (or a picker for several). Null hides the button.
  final ValueChanged<ActivityDay>? onOpen;

  const _DayDetail({
    required this.day,
    required this.activity,
    required this.useMiles,
    required this.fill,
    this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final a = activity;
    final label =
        '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';
    final summary = a == null
        ? 'Rest day'
        : '${UnitUtils.displayDistance(a.km, useMiles).toStringAsFixed(1)} '
              '${UnitUtils.unitLabel(useMiles)} · '
              '${a.runs.length} run${a.runs.length > 1 ? 's' : ''}';

    final canOpen =
        onOpen != null && a != null && a.runs.any((r) => r.runId != null);
    final text = Text.rich(
      TextSpan(
        text: label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: c.textPrimary,
        ),
        children: [
          TextSpan(
            text: '   $summary',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w400,
              color: c.textSecondary,
            ),
          ),
        ],
      ),
      key: const Key('consistency-day-detail'),
    );
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: EdgeInsets.only(left: 12, right: canOpen ? 0 : 12),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(child: text),
          if (canOpen)
            TextButton(
              key: const Key('consistency-open-run'),
              onPressed: () => onOpen!(a),
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 44),
                foregroundColor: c.chartAccent,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    a.runs.length > 1 ? 'Open runs' : 'Open run',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Icon(PhosphorIconsRegular.caretRight, size: 14),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ── Footer ──────────────────────────────────────────────────────────────────

class _Footer extends StatelessWidget {
  final ActivityHeatmapData data;
  final bool useMiles;
  final _HeatColors heat;

  const _Footer({
    required this.data,
    required this.useMiles,
    required this.heat,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    final bold = TextStyle(fontWeight: FontWeight.w700, color: c.textPrimary);
    final total = UnitUtils.displayDistance(data.totalKm, useMiles).round();

    Widget swatch(int level) => Container(
      width: 10,
      height: 10,
      margin: const EdgeInsets.only(left: 3),
      decoration: BoxDecoration(
        color: heat.level(level),
        borderRadius: BorderRadius.circular(2),
      ),
    );
    final legendStyle = TextStyle(fontSize: 11, color: p.label);

    return Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '${data.activeDays}', style: bold),
                const TextSpan(text: ' active days · '),
                TextSpan(text: '$total', style: bold),
                TextSpan(text: ' ${UnitUtils.unitLabel(useMiles)}'),
              ],
            ),
            key: const Key('consistency-totals'),
            style: TextStyle(fontSize: 12, color: c.textSecondary),
          ),
        ),
        Text('Less', style: legendStyle),
        const SizedBox(width: 3),
        for (var l = 0; l <= 4; l++) swatch(l),
        const SizedBox(width: 6),
        Text('More', style: legendStyle),
      ],
    );
  }
}
