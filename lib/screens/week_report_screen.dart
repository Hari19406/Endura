// lib/screens/week_report_screen.dart
//
// The "earned week" screen: a black stage, the run-finish ribbon, a medal whose
// ring fills one piece per run, and the last few weeks as a small collection.
// The medal glows and the ribbon runs only when the week is really earned.
// Respects the phone's reduce-motion setting: everything appears drawn.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/best_efforts_service.dart';
import '../services/week_report_service.dart';
import '../theme/app_colors.dart';
import '../utils/unit_utils.dart';
import 'run_celebration_screen.dart' show RunRibbonPainter;

const _months = [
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

class WeekReportScreen extends StatefulWidget {
  final WeekReport report;

  const WeekReportScreen({super.key, required this.report});

  /// Total length of the intro, in milliseconds.
  static const int totalMs = 2800;

  @override
  State<WeekReportScreen> createState() => _WeekReportScreenState();
}

class _WeekReportScreenState extends State<WeekReportScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _intro;
  bool _started = false;
  bool _landed = false;

  WeekReport get r => widget.report;

  @override
  void initState() {
    super.initState();
    _intro = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: WeekReportScreen.totalMs),
    )..addListener(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _intro.value = 1;
    } else {
      _intro.forward();
    }
  }

  void _onTick() {
    if (r.earned && !_landed && _ms >= 1700) {
      _landed = true;
      HapticFeedback.lightImpact();
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  double get _ms => _intro.value * WeekReportScreen.totalMs;

  /// 0 → 1 between [startMs] and [endMs] of the intro.
  double _t(int startMs, int endMs, [Curve curve = Curves.easeOut]) =>
      curve.transform(
        ((_ms - startMs) / (endMs - startMs)).clamp(0.0, 1.0).toDouble(),
      );

  Widget _reveal(int startMs, Widget child) {
    final t = _t(startMs, startMs + 450);
    return Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset(0, 10 * (1 - t)), child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Always the dark palette: a black stage in either theme.
    const c = AppColors.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: c.background,
        body: ValueListenableBuilder<bool>(
          valueListenable: UnitUtils.useMilesNotifier,
          builder: (context, miles, _) => AnimatedBuilder(
            animation: _intro,
            builder: (context, _) => Stack(
              fit: StackFit.expand,
              children: [
                if (r.earned)
                  IgnorePointer(
                    child: CustomPaint(
                      key: const Key('week-report-ribbon'),
                      painter: RunRibbonPainter(
                        head: _t(100, 1700, Curves.easeInOutCubic),
                        dim: 1 - 0.7 * _t(1600, 2400, Curves.easeInOutCubic),
                        markers: const [],
                        tail: c.heroGradientEnd,
                        mid: c.heroGradientStart,
                        tip: Color.lerp(
                          c.heroGradientStart,
                          Colors.white,
                          0.55,
                        )!,
                        markerFill: c.background,
                        markerRing: c.textPrimary,
                      ),
                    ),
                  ),
                SafeArea(
                  child: Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 16,
                            ),
                            child: _content(c, miles),
                          ),
                        ),
                      ),
                      _doneButton(c),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(AppColors c, bool miles) {
    final next = r.next;
    final eyebrowColor = Color.lerp(c.heroGradientStart, Colors.white, 0.35)!;
    final textAt = r.earned ? 1800 : 700;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _reveal(
          textAt - 400,
          Text(
            r.eyebrow,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
              color: eyebrowColor,
            ),
          ),
        ),
        const SizedBox(height: 12),
        _medal(c),
        const SizedBox(height: 12),
        _reveal(
          textAt,
          Semantics(
            header: true,
            child: Text(
              r.headline,
              key: const Key('week-report-headline'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: c.textPrimary,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        _reveal(
          textAt + 100,
          Text(
            r.subline,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: c.textSecondary),
          ),
        ),
        const SizedBox(height: 14),
        _reveal(textAt + 300, _highlight(c, miles)),
        const SizedBox(height: 14),
        _reveal(textAt + 450, _chips(c, miles)),
        const SizedBox(height: 22),
        _reveal(textAt + 550, _shelf(c)),
        if (next != null) ...[
          const SizedBox(height: 14),
          _reveal(
            textAt + 550,
            Text(
              _nextLine(next, miles),
              key: const Key('week-report-next'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: c.textSecondary),
            ),
          ),
        ],
      ],
    );
  }

  Widget _medal(AppColors c) {
    final centre = r.earned
        ? '${r.streakWeeks}'
        : '${r.ringDone}/${r.ringGoal}';
    final under = r.earned
        ? (r.streakWeeks == 1 ? 'week in a row' : 'weeks in a row')
        : 'runs';
    // Text grows with the medal, up to a point.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
    final size = 160.0 * scale;
    final pop = r.earned
        ? 0.82 + 0.18 * _t(1600, 2100, Curves.easeOutBack)
        : 1.0;
    return Semantics(
      label: '$centre $under',
      excludeSemantics: true,
      child: Transform.scale(
        scale: pop,
        child: Container(
          key: const Key('week-report-medal'),
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              if (r.earned)
                BoxShadow(
                  color: c.heroGradientStart.withValues(
                    alpha: 0.45 * _t(1600, 2200),
                  ),
                  blurRadius: 34,
                ),
            ],
          ),
          child: CustomPaint(
            painter: MedalRingPainter(
              done: r.ringDone,
              goal: r.ringGoal,
              progress: _t(300, r.earned ? 1600 : 900, Curves.easeOutCubic),
              track: c.border,
              core: c.surface,
              gradient: c.heroGradient,
            ),
            child: Padding(
              padding: EdgeInsets.all(size * 0.2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      centre,
                      style: TextStyle(
                        fontSize: 40,
                        height: 1.05,
                        fontWeight: FontWeight.w800,
                        color: c.textPrimary,
                      ),
                    ),
                    Text(
                      under,
                      style: TextStyle(fontSize: 11, color: c.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _highlight(AppColors c, bool miles) {
    final h = r.highlight;
    String km(double v) =>
        '${UnitUtils.displayDistance(v, miles).toStringAsFixed(1)} '
        '${UnitUtils.unitLabel(miles)}';
    final text = switch (h.kind) {
      HighlightKind.newBest =>
        'New fastest ${h.category!.label} · '
            '${BestEffortsService.formatElapsed(h.seconds!)}',
      HighlightKind.longestRun => 'Longest run yet · ${km(h.km)}',
      HighlightKind.biggestWeek => 'Biggest week in 8 weeks · ${km(h.km)}',
      HighlightKind.total =>
        '${h.runs} ${h.runs == 1 ? 'run' : 'runs'} and ${km(h.km)} '
            'with us so far',
    };
    final style = TextStyle(fontSize: 13, fontWeight: FontWeight.w700);
    // The running total isn't an improvement, so it gets no gold tag.
    if (h.kind == HighlightKind.total) {
      return Text(
        text,
        key: const Key('week-report-total'),
        textAlign: TextAlign.center,
        style: style.copyWith(color: c.textSecondary),
      );
    }
    return Container(
      key: const Key('week-report-best'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: c.workoutTempo.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.workoutTempo.withValues(alpha: 0.5)),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: style.copyWith(color: c.workoutTempo),
      ),
    );
  }

  Widget _chips(AppColors c, bool miles) {
    final minutes = (r.movingSeconds / 60).round();
    final time = minutes >= 60
        ? '${minutes ~/ 60}h ${minutes % 60}m'
        : '$minutes min';
    Widget chip(String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: c.textPrimary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: c.textPrimary,
        ),
      ),
    );
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        chip(
          '${UnitUtils.displayDistance(r.distanceKm, miles).toStringAsFixed(1)} '
          '${UnitUtils.unitLabel(miles)}',
        ),
        chip(time),
        chip('${r.runCount} ${r.runCount == 1 ? 'run' : 'runs'}'),
      ],
    );
  }

  Widget _shelf(AppColors c) => Column(
    key: const Key('week-report-shelf'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Your weeks', style: TextStyle(fontSize: 12, color: c.textTertiary)),
      const SizedBox(height: 8),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final w in r.shelf) Expanded(child: _week(c, w))],
      ),
    ],
  );

  Widget _week(AppColors c, ShelfWeek week) {
    final date = '${week.monday.day} ${_months[week.monday.month - 1]}';
    final (label, decoration) = switch (week.state) {
      ShelfState.won => (
        'earned',
        BoxDecoration(shape: BoxShape.circle, gradient: c.heroGradient),
      ),
      ShelfState.forgiven => (
        'forgiven',
        BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: c.textTertiary, width: 1.5),
        ),
      ),
      ShelfState.open => (
        'not earned yet',
        BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: c.heroGradientStart, width: 2),
        ),
      ),
      ShelfState.missed => (
        'missed',
        BoxDecoration(
          shape: BoxShape.circle,
          color: c.textPrimary.withValues(alpha: 0.08),
        ),
      ),
    };
    return Semantics(
      label: 'Week of $date, $label',
      excludeSemantics: true,
      child: Column(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: decoration,
            child: week.state == ShelfState.won
                ? const Icon(Icons.check_rounded, size: 18, color: Colors.white)
                : week.state == ShelfState.forgiven
                ? Icon(Icons.remove_rounded, size: 18, color: c.textTertiary)
                : null,
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              date,
              style: TextStyle(fontSize: 11, color: c.textTertiary),
            ),
          ),
        ],
      ),
    );
  }

  String _nextLine(NextWeek next, bool miles) {
    String km(double v) =>
        '${UnitUtils.displayDistance(v, miles).round()} '
        '${UnitUtils.unitLabel(miles)}';
    final total = next.km, long = next.longKm;
    return '${r.weekOver ? 'This' : 'Next'} week: ${next.runs} '
        '${next.runs == 1 ? 'run' : 'runs'}'
        '${total == null ? '' : ', ${km(total)}'}'
        '${long == null ? '' : ', long run ${km(long)}'}';
  }

  Widget _doneButton(AppColors c) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
    child: Semantics(
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const Key('week-report-done'),
          borderRadius: BorderRadius.circular(28),
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.of(context).maybePop();
          },
          child: Ink(
            width: double.infinity,
            decoration: BoxDecoration(
              gradient: c.heroGradient,
              borderRadius: BorderRadius.circular(28),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: const Center(
                heightFactor: 1,
                child: Text(
                  'Done',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The medal: a round face inside a ring cut into [goal] pieces, of which
/// [done] are filled, one after another as [progress] goes 0 → 1.
class MedalRingPainter extends CustomPainter {
  final int done;
  final int goal;
  final double progress;
  final Color track;
  final Color core;
  final Gradient gradient;

  const MedalRingPainter({
    required this.done,
    required this.goal,
    required this.progress,
    required this.track,
    required this.core,
    required this.gradient,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * 0.075;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawCircle(
      rect.center,
      rect.width / 2 - stroke,
      Paint()..color = core,
    );
    if (goal <= 0) return;

    final piece = 2 * math.pi / goal;
    final gap = goal == 1 ? 0.0 : math.min(0.1, piece * 0.25);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = track;
    double from(int i) => -math.pi / 2 + i * piece + gap / 2;
    for (var i = 0; i < goal; i++) {
      canvas.drawArc(rect, from(i), piece - gap, false, paint);
    }
    paint.shader = gradient.createShader(rect);
    final filled = progress * math.min(done, goal);
    for (var i = 0; i < filled.ceil(); i++) {
      final part = math.min(1.0, filled - i);
      canvas.drawArc(rect, from(i), (piece - gap) * part, false, paint);
    }
  }

  @override
  bool shouldRepaint(MedalRingPainter old) =>
      old.done != done ||
      old.goal != goal ||
      old.progress != progress ||
      old.track != track ||
      old.core != core ||
      old.gradient != gradient;
}
