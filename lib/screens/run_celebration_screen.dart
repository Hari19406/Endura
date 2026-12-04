// The moment between ending a run and its summary: one smooth flowing line
// draws itself, a light keeps running along it, the light at its end flies
// into the distance number ("Into the number"), the distance counts up, and a
// line that fits the run appears. Waits for a tap before moving on.
//
// Shown only after a successful save (see run_screen.dart). Respects the
// phone's reduce-motion setting: everything appears drawn, no flight.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engines/plan/materialized_plan.dart';
import '../engines/plan/plan_store.dart';
import '../services/analytics_service.dart';
import '../services/best_efforts_service.dart';
import '../theme/app_colors.dart';
import '../utils/database_service.dart';
import '../utils/unit_utils.dart';
import '../widgets/ambient_scaffold.dart';

/// One plan day as the week row shows it.
enum CelebrationDay { rest, open, done }

/// What the celebration learns after the save: a new all-time best and this
/// week's plan days. Loaded in parallel with the animation.
class CelebrationExtras {
  final RunBestEffort? newBest;

  /// Seven entries, Monday first. Null for a free run or when the plan
  /// couldn't be read.
  final List<CelebrationDay>? week;

  const CelebrationExtras({this.newBest, this.week});

  static const empty = CelebrationExtras();

  int get runsPlanned =>
      week?.where((d) => d != CelebrationDay.rest).length ?? 0;
  int get runsDone => week?.where((d) => d == CelebrationDay.done).length ?? 0;
}

/// The all-time best this run set, if any: rank 1 among more than one effort
/// at that distance (a first-ever effort isn't a "new" best). The longest
/// such distance wins.
RunBestEffort? pickNewBest(List<RunBestEffort> efforts) {
  RunBestEffort? best;
  for (final e in efforts) {
    if (e.rank != 1 || e.totalEfforts < 2) continue;
    if (best == null || e.category.index > best.category.index) best = e;
  }
  return best;
}

/// Reads the new best and this week's days. Never throws; gives up after
/// three seconds so a slow read just leaves those parts out.
Future<CelebrationExtras> loadCelebrationExtras({
  required int runId,
  int? weekNumber,
}) async {
  Future<CelebrationExtras> load() async {
    RunBestEffort? newBest;
    try {
      newBest = pickNewBest(
        await DatabaseService.instance.getRunBestEfforts(runId.toString()),
      );
    } catch (e) {
      debugPrint('[celebration] best efforts skipped: $e');
    }
    List<CelebrationDay>? week;
    if (weekNumber != null) {
      try {
        final w = await PlanStore.instance.localWeek(weekNumber);
        if (w != null && w.days.length == 7) {
          week = [
            for (final MaterializedDay d in w.days)
              d.isRest
                  ? CelebrationDay.rest
                  : d.isCompleted
                  ? CelebrationDay.done
                  : CelebrationDay.open,
          ];
        }
      } catch (e) {
        debugPrint('[celebration] plan week skipped: $e');
      }
    }
    return CelebrationExtras(newBest: newBest, week: week);
  }

  try {
    return await load().timeout(const Duration(seconds: 3));
  } catch (_) {
    return CelebrationExtras.empty;
  }
}

class RunCelebrationScreen extends StatefulWidget {
  final double distanceKm;
  final int durationSeconds;

  /// Average pace per km as "m:ss" ("--:--" when unknown).
  final String averagePace;

  /// The run's workoutType string: easy / tempo / interval / long / free.
  final String workoutType;
  final bool isPlanWorkout;
  final int? weekNumber;

  /// 0 = Monday … 6 = Sunday; the plan day this run completed.
  final int? todayWeekday;

  /// First name for "Nice run, Hari."; empty leaves it out.
  final String firstName;

  final Future<CelebrationExtras>? extras;

  /// Called once, on the tap (or back) that moves on to the summary.
  final VoidCallback onContinue;

  const RunCelebrationScreen({
    super.key,
    required this.distanceKm,
    required this.durationSeconds,
    required this.averagePace,
    required this.workoutType,
    required this.isPlanWorkout,
    required this.onContinue,
    this.weekNumber,
    this.todayWeekday,
    this.firstName = '',
    this.extras,
  });

  /// Total length of the intro, in milliseconds.
  static const int totalMs = 3000;

  @override
  State<RunCelebrationScreen> createState() => _RunCelebrationScreenState();
}

/// The flowing line, in a 360 × 330 design box (same curve for every run).
Path celebrationLinePath() => Path()
  ..moveTo(40, 290)
  ..cubicTo(70, 250, 60, 200, 105, 185)
  ..cubicTo(150, 170, 160, 210, 190, 160)
  ..cubicTo(220, 110, 210, 70, 260, 80)
  ..cubicTo(310, 90, 320, 140, 300, 190)
  ..cubicTo(280, 240, 240, 230, 268, 262)
  ..cubicTo(296, 294, 318, 270, 322, 236);

class _RunCelebrationScreenState extends State<RunCelebrationScreen>
    with TickerProviderStateMixin {
  static const double _boxW = 360, _boxH = 330;

  // Timeline marks, in ms.
  static const int _drawStart = 200, _drawEnd = 1300;
  static const int _beadEnd = 1820;
  static const int _countEnd = 2540;
  static const int _todayFlip = 2700;

  late final AnimationController _intro;
  late final AnimationController _streak;
  final _stackKey = GlobalKey();
  final _lineKey = GlobalKey();
  final _numberKey = GlobalKey();

  CelebrationExtras _extras = CelebrationExtras.empty;
  bool _reduce = false;
  bool _started = false;
  bool _landed = false;
  bool _left = false;

  /// Where the bead flies: line end → number centre, in stack coordinates.
  Offset? _beadFrom, _beadTo;

  @override
  void initState() {
    super.initState();
    _intro = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: RunCelebrationScreen.totalMs),
    )..addListener(_onTick);
    _streak = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    widget.extras?.then((x) {
      if (mounted) setState(() => _extras = x);
    });
    Analytics.runCelebrationShown(kind: widget.isPlanWorkout ? 'plan' : 'free');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_reduce) {
      _intro.value = 1;
    } else {
      HapticFeedback.selectionClick();
      _intro.forward();
    }
  }

  double get _ms => _intro.value * RunCelebrationScreen.totalMs;

  void _onTick() {
    final ms = _ms;
    if (ms >= _drawEnd && !_streak.isAnimating && !_reduce) {
      _streak.repeat();
    }
    if (ms >= _drawEnd && _beadFrom == null) _measureBead();
    if (ms >= _beadEnd && !_landed) {
      _landed = true;
      HapticFeedback.lightImpact();
    }
  }

  /// Converts the line's end and the number's centre into stack coordinates.
  void _measureBead() {
    final stack = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final line = _lineKey.currentContext?.findRenderObject() as RenderBox?;
    final number = _numberKey.currentContext?.findRenderObject() as RenderBox?;
    if (stack == null || line == null || number == null) return;
    final metric = celebrationLinePath().computeMetrics().first;
    final end = metric.getTangentForOffset(metric.length)!.position;
    final s = line.size;
    final scale = math.min(s.width / _boxW, s.height / _boxH);
    final dx = (s.width - _boxW * scale) / 2,
        dy = (s.height - _boxH * scale) / 2;
    _beadFrom = stack.globalToLocal(
      line.localToGlobal(Offset(dx + end.dx * scale, dy + end.dy * scale)),
    );
    _beadTo = stack.globalToLocal(
      number.localToGlobal(number.size.center(Offset.zero)),
    );
  }

  void _continue() {
    if (_left) return;
    _left = true;
    _streak.stop();
    HapticFeedback.selectionClick();
    widget.onContinue();
  }

  bool get _canContinue => _reduce || _intro.isCompleted;

  @override
  void dispose() {
    _intro.dispose();
    _streak.dispose();
    super.dispose();
  }

  // ── Copy ────────────────────────────────────────────────────────────────

  String get _eyebrow =>
      widget.isPlanWorkout ? 'WORKOUT COMPLETE' : 'RUN SAVED';

  String get _headline {
    if (widget.isPlanWorkout) {
      final name = switch (widget.workoutType.toLowerCase()) {
        'easy' => 'Easy run',
        'tempo' => 'Tempo',
        'interval' => 'Intervals',
        'long' => 'Long run',
        _ => 'Workout',
      };
      return '$name done.';
    }
    final best = _extras.newBest;
    if (best != null) return 'That was your fastest ${best.category.label}.';
    final n = widget.firstName.trim();
    return n.isEmpty ? 'Nice run.' : 'Nice run, $n.';
  }

  String? get _subline {
    if (!widget.isPlanWorkout || widget.weekNumber == null) return null;
    final week = 'Week ${widget.weekNumber}';
    if (_extras.week == null) return week;
    final done = _extras.runsDone, planned = _extras.runsPlanned;
    return '$week · $done of $planned ${planned == 1 ? 'run' : 'runs'} this week';
  }

  static String clock(int seconds) {
    final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60, s = seconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  // ── Build ───────────────────────────────────────────────────────────────

  /// 0 → 1 between [startMs] and [endMs] of the intro.
  double _t(int startMs, int endMs, [Curve curve = Curves.easeOut]) {
    final v = ((_ms - startMs) / (endMs - startMs)).clamp(0.0, 1.0);
    return curve.transform(v);
  }

  Widget _reveal(int startMs, Widget child, {double dy = 10}) {
    final t = _t(startMs, startMs + 500);
    return Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset(0, dy * (1 - t)), child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _continue();
      },
      child: AmbientScaffold(
        body: ValueListenableBuilder<bool>(
          valueListenable: UnitUtils.useMilesNotifier,
          builder: (context, miles, _) => AnimatedBuilder(
            animation: Listenable.merge([_intro, _streak]),
            builder: (context, _) => Semantics(
              button: true,
              label: _semanticLabel(miles),
              excludeSemantics: true,
              onTap: _continue,
              child: GestureDetector(
                key: const Key('celebration-tap'),
                behavior: HitTestBehavior.opaque,
                onTap: _canContinue ? _continue : null,
                child: _stage(c, miles),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _semanticLabel(bool miles) {
    final d = UnitUtils.displayDistance(widget.distanceKm, miles);
    final parts = [
      _eyebrow.toLowerCase(),
      '${d.toStringAsFixed(2)} ${miles ? 'miles' : 'kilometres'}',
      _headline,
      ?_subline,
      if (_extras.newBest != null) _badgeText,
    ];
    return '${parts.join('. ')}. Tap to continue';
  }

  String get _badgeText {
    final b = _extras.newBest!;
    return 'New ${b.category.label} best · ${clock(b.elapsedSeconds)}';
  }

  Widget _stage(AppColors c, bool miles) {
    final glow = _t(0, 600);
    final draw = _reduce ? 1.0 : _t(_drawStart, _drawEnd, Curves.easeOutCubic);
    final drawing = !_reduce && _ms > _drawStart && _ms < _drawEnd;
    final beadT = _reduce ? 1.0 : _t(_drawEnd, _beadEnd, Curves.easeInOut);
    final flying = !_reduce && _ms >= _drawEnd && _ms < _beadEnd;
    final shown = _ms >= _beadEnd || _reduce;

    return Stack(
      key: _stackKey,
      children: [
        // Soft teal glow behind the line.
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.35),
                  radius: 0.75,
                  colors: [
                    c.chartAccent.withValues(alpha: 0.18 * glow),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        Column(
          children: [
            const SizedBox(height: 32),
            Expanded(
              flex: 11,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: CustomPaint(
                  key: _lineKey,
                  size: Size.infinite,
                  painter: CelebrationLinePainter(
                    progress: draw,
                    drawing: drawing,
                    streak: _streak.isAnimating ? _streak.value : null,
                    start: c.chartAccent,
                    end: c.workoutLong,
                    ghost: c.textPrimary.withValues(alpha: 0.06),
                  ),
                ),
              ),
            ),
            Expanded(flex: 10, child: _text(c, miles, shown)),
          ],
        ),
        if (flying && _beadFrom != null && _beadTo != null)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _BeadPainter(
                  from: _beadFrom!,
                  to: _beadTo!,
                  t: beadT,
                  glow: c.chartAccent,
                ),
              ),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 24,
          child: Opacity(
            opacity: _canContinue ? 1 : 0,
            child: Text(
              'Tap anywhere to continue',
              key: const Key('celebration-hint'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: c.textTertiary),
            ),
          ),
        ),
      ],
    );
  }

  Widget _text(AppColors c, bool miles, bool shown) {
    final target = UnitUtils.displayDistance(widget.distanceKm, miles);
    final count = _reduce
        ? 1.0
        : _t(_beadEnd + 20, _countEnd, Curves.easeOutCubic);
    // Faint "landing spot" while the bead flies, then full with a small pop.
    final numberOpacity = _reduce
        ? 1.0
        : shown
        ? 0.25 + 0.75 * _t(_beadEnd, _beadEnd + 350)
        : 0.25 * _t(_drawEnd, _drawEnd + 200);
    final numberScale = _reduce
        ? 1.0
        : 0.85 + 0.15 * _t(_beadEnd, _beadEnd + 600, Curves.easeOutBack);
    final sub = _subline;
    final week = _extras.week;
    final best = _extras.newBest;
    final showChips = !widget.isPlanWorkout || week == null;

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          _reveal(
            1450,
            Text(
              _eyebrow,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 2,
                color: c.chartAccent,
              ),
            ),
            dy: 8,
          ),
          const SizedBox(height: 8),
          Opacity(
            opacity: numberOpacity.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: numberScale,
              child: Row(
                key: _numberKey,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    (target * count).toStringAsFixed(2),
                    key: const Key('celebration-distance'),
                    style: TextStyle(
                      fontSize: 64,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -2,
                      color: c.textPrimary,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    UnitUtils.unitLabel(miles),
                    style: TextStyle(fontSize: 22, color: c.textSecondary),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          _reveal(
            2050,
            Text(
              _headline,
              key: const Key('celebration-headline'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: c.textPrimary,
              ),
            ),
          ),
          if (sub != null) ...[
            const SizedBox(height: 6),
            _reveal(
              2150,
              Text(
                sub,
                key: const Key('celebration-sub'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: c.textSecondary),
              ),
              dy: 0,
            ),
          ],
          if (best != null) ...[
            const SizedBox(height: 14),
            _reveal(2350, _badge(c), dy: 6),
          ],
          if (widget.isPlanWorkout && week != null) ...[
            const SizedBox(height: 14),
            _reveal(2350, _weekRow(c, week), dy: 0),
          ],
          if (showChips) ...[
            const SizedBox(height: 18),
            _reveal(
              2350,
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  _chip(c, clock(widget.durationSeconds)),
                  if (widget.averagePace != '--:--')
                    _chip(
                      c,
                      '${UnitUtils.formatPaceString(widget.averagePace, miles)} '
                      '${UnitUtils.perUnitLabel(miles)}',
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _badge(AppColors c) => Container(
    key: const Key('celebration-best'),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: c.workoutTempo.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: c.workoutTempo.withValues(alpha: 0.5)),
    ),
    child: Text(
      '★ $_badgeText',
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: c.workoutTempo,
      ),
    ),
  );

  Widget _chip(AppColors c, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: c.textPrimary.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: c.border),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: c.textPrimary,
        fontFeatures: const [ui.FontFeature.tabularFigures()],
      ),
    ),
  );

  Widget _weekRow(AppColors c, List<CelebrationDay> week) {
    const letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final flip = _reduce ? 1.0 : _t(_todayFlip, _todayFlip + 300);
    return Row(
      key: const Key('celebration-week'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 7; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3.5),
            child: _dot(
              c,
              letters[i],
              week[i],
              isToday: i == widget.todayWeekday,
              flip: flip,
            ),
          ),
      ],
    );
  }

  Widget _dot(
    AppColors c,
    String letter,
    CelebrationDay state, {
    required bool isToday,
    required double flip,
  }) {
    // Today's dot starts open and ticks green during the reveal.
    final done = state == CelebrationDay.done && (!isToday || flip > 0.5);
    final scale = isToday && state == CelebrationDay.done
        ? 1 + 0.25 * Curves.easeOutBack.transform(flip)
        : 1.0;
    final base = state == CelebrationDay.rest
        ? c.textPrimary.withValues(alpha: 0.04)
        : c.textPrimary.withValues(alpha: 0.10);
    return Transform.scale(
      scale: scale,
      child: Container(
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: done ? c.workoutEasy : base,
        ),
        child: done
            ? Icon(Icons.check_rounded, size: 15, color: c.background)
            : Text(
                letter,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: state == CelebrationDay.rest
                      ? c.textFaint
                      : c.textSecondary,
                ),
              ),
      ),
    );
  }
}

/// Paints the flowing line: a faint ghost, the drawn part in the teal → blue
/// gradient with a soft glow, a glowing head while drawing, and the light
/// streak running along it afterwards.
class CelebrationLinePainter extends CustomPainter {
  final double progress;
  final bool drawing;

  /// 0 → 1 position of the light streak; null when it isn't running.
  final double? streak;
  final Color start, end, ghost;

  CelebrationLinePainter({
    required this.progress,
    required this.drawing,
    required this.streak,
    required this.start,
    required this.end,
    required this.ghost,
  });

  static const double _w = 360, _h = 330;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / _w, size.height / _h);
    canvas.save();
    canvas.translate(
      (size.width - _w * scale) / 2,
      (size.height - _h * scale) / 2,
    );
    canvas.scale(scale);

    final path = celebrationLinePath();
    final metric = path.computeMetrics().first;
    final len = metric.length;
    Paint stroke(double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(path, stroke(7)..color = ghost);

    if (progress > 0) {
      final drawn = metric.extractPath(0, len * progress);
      final shader = LinearGradient(
        begin: Alignment.bottomLeft,
        end: Alignment.topRight,
        colors: [start, end],
      ).createShader(const Rect.fromLTWH(0, 0, _w, _h));
      canvas.drawPath(
        drawn,
        stroke(9)
          ..shader = shader
          ..color = start.withValues(alpha: 0.55)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
      canvas.drawPath(drawn, stroke(7)..shader = shader);

      if (drawing) {
        final head = metric.getTangentForOffset(len * progress)!.position;
        canvas.drawCircle(
          head,
          14,
          Paint()
            ..color = start.withValues(alpha: 0.35)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
        canvas.drawCircle(
          head,
          6,
          Paint()
            ..color = Colors.white
            ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 4),
        );
      }
    }

    final s = streak;
    if (s != null && progress >= 1) {
      // A bright segment, brightest in the middle, sliding off the end.
      final seg = math.max(40.0, len * 0.12);
      final from = -seg + (len + seg) * s;
      const pieces = 8;
      for (var i = 0; i < pieces; i++) {
        final a = from + seg * i / pieces, b = from + seg * (i + 1) / pieces;
        final lo = a.clamp(0.0, len), hi = b.clamp(0.0, len);
        if (hi - lo < 0.5) continue;
        final k = math.sin(math.pi * (i + 0.5) / pieces);
        final piece = metric.extractPath(lo, hi);
        canvas.drawPath(
          piece,
          stroke(10)
            ..color = Colors.white.withValues(alpha: 0.5 * k)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
        canvas.drawPath(
          piece,
          stroke(5)..color = Colors.white.withValues(alpha: 0.95 * k),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(CelebrationLinePainter old) =>
      old.progress != progress ||
      old.drawing != drawing ||
      old.streak != streak ||
      old.start != start ||
      old.end != end ||
      old.ghost != ghost;
}

/// The light leaving the end of the line and flying into the number: a
/// glowing bead with a short fading tail on a gentle arc.
class _BeadPainter extends CustomPainter {
  final Offset from, to;
  final double t;
  final Color glow;

  _BeadPainter({
    required this.from,
    required this.to,
    required this.t,
    required this.glow,
  });

  Offset _at(double u) {
    final ctrl = Offset(
      (from.dx + to.dx) / 2 + 60,
      math.min(from.dy, to.dy) - 40,
    );
    final v = 1 - u;
    return from * (v * v) + ctrl * (2 * v * u) + to * (u * u);
  }

  @override
  void paint(Canvas canvas, Size size) {
    const tail = 0.16, steps = 10;
    for (var i = 0; i < steps; i++) {
      final u0 = (t - tail * (i + 1) / steps).clamp(0.0, 1.0);
      final u1 = (t - tail * i / steps).clamp(0.0, 1.0);
      if (u1 <= u0) continue;
      canvas.drawLine(
        _at(u0),
        _at(u1),
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 3
          ..color = const Color(
            0xFFBFF8FF,
          ).withValues(alpha: 0.8 * (1 - i / steps)),
      );
    }
    final p = _at(t);
    canvas.drawCircle(
      p,
      12,
      Paint()
        ..color = glow.withValues(alpha: 0.5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(p, 6, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_BeadPainter old) =>
      old.t != t || old.from != from || old.to != to;
}

/// Route for the summary after the celebration: slides up from the bottom.
Route<T> slideUpRoute<T>(WidgetBuilder builder) => PageRouteBuilder<T>(
  transitionDuration: const Duration(milliseconds: 550),
  reverseTransitionDuration: const Duration(milliseconds: 300),
  pageBuilder: (context, _, _) => builder(context),
  transitionsBuilder: (context, animation, _, child) => SlideTransition(
    position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(
      CurvedAnimation(parent: animation, curve: const Cubic(.3, .9, .3, 1)),
    ),
    child: child,
  ),
);
