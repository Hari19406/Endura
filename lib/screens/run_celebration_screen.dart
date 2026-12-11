// The moment between ending a run and its summary, on a black screen: one
// tapered ribbon (the app's magenta → violet) runs across it, a marker pops at
// every kilometre it passes, and the distance counts up in step with the
// ribbon's head. As the count lands the ribbon dims behind the headline and
// the run's details. Waits for a tap before moving on.
//
// Shown only after a successful save (see run_screen.dart). Respects the
// phone's reduce-motion setting: everything appears drawn, nothing runs.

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

/// Fractions of the ribbon at which each whole kilometre (or mile) of
/// [distance] sits, with the last whole unit at [lastAt] of the ribbon. Capped
/// at twelve markers so a long run stays readable.
List<double> celebrationMarkerFractions(double distance, double lastAt) {
  final n = distance.floor();
  if (n < 1) return const [];
  final step = (n / 12).ceil();
  return [for (var i = step; i <= n; i += step) i / distance * lastAt];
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
  static const int totalMs = 4200;

  @override
  State<RunCelebrationScreen> createState() => _RunCelebrationScreenState();
}

class _RunCelebrationScreenState extends State<RunCelebrationScreen>
    with SingleTickerProviderStateMixin {
  // Timeline marks, in ms.
  static const int _ribbonStart = 170, _ribbonEnd = 2600;
  static const int _numberIn = 420, _numberInEnd = 1000;
  static const int _dimStart = 2310, _dimEnd = 3570;
  static const int _eyebrowAt = 1900;
  static const int _headlineAt = 2350, _subAt = 2450;
  static const int _detailsAt = 2900;
  static const int _todayFlip = 3200;

  /// The ribbon's last stretch runs past the final kilometre marker; the
  /// count-up finishes when the head reaches this fraction of the ribbon.
  static const double _lastMarkerAt = 0.97;

  late final AnimationController _intro;

  CelebrationExtras _extras = CelebrationExtras.empty;
  bool _reduce = false;
  bool _started = false;
  bool _landed = false;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    _intro = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: RunCelebrationScreen.totalMs),
    )..addListener(_onTick);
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
    if (_ms >= _ribbonEnd && !_landed) {
      _landed = true;
      HapticFeedback.lightImpact();
    }
  }

  void _continue() {
    if (_left) return;
    _left = true;
    HapticFeedback.selectionClick();
    widget.onContinue();
  }

  bool get _canContinue => _reduce || _intro.isCompleted;

  @override
  void dispose() {
    _intro.dispose();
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

  /// How far the ribbon has run, 0 → 1.
  double get _head =>
      _reduce ? 1.0 : _t(_ribbonStart, _ribbonEnd, Curves.easeInOutCubic);

  @override
  Widget build(BuildContext context) {
    // Always the dark palette: this screen is a black stage in either theme.
    const c = AppColors.dark;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _continue();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: c.background,
          body: ValueListenableBuilder<bool>(
            valueListenable: UnitUtils.useMilesNotifier,
            builder: (context, miles, _) => AnimatedBuilder(
              animation: _intro,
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
    final target = UnitUtils.displayDistance(widget.distanceKm, miles);
    final dim =
        1 -
        0.55 * (_reduce ? 1.0 : _t(_dimStart, _dimEnd, Curves.easeInOutCubic));

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: CustomPaint(
            key: const Key('celebration-ribbon'),
            painter: RunRibbonPainter(
              head: _head,
              dim: dim,
              markers: celebrationMarkerFractions(target, _lastMarkerAt),
              tail: c.heroGradientEnd,
              mid: c.heroGradientStart,
              tip: Color.lerp(c.heroGradientStart, Colors.white, 0.55)!,
              markerFill: c.background,
              markerRing: c.textPrimary,
            ),
          ),
        ),
        SafeArea(
          child: Stack(
            children: [
              Center(child: _text(c, miles, target)),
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
          ),
        ),
      ],
    );
  }

  Widget _text(AppColors c, bool miles, double target) {
    // The count follows the ribbon's head, so each marker pops as the number
    // passes its kilometre.
    final count = (_head / _lastMarkerAt).clamp(0.0, 1.0);
    final numberOpacity = _reduce
        ? 1.0
        : _t(_numberIn, _numberInEnd).clamp(0.0, 1.0);
    final sub = _subline;
    final week = _extras.week;
    final best = _extras.newBest;
    final showChips = !widget.isPlanWorkout || week == null;
    final eyebrow = Color.lerp(c.heroGradientStart, Colors.white, 0.35)!;

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _reveal(
            _eyebrowAt,
            Text(
              _eyebrow,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 2,
                color: eyebrow,
              ),
            ),
            dy: 8,
          ),
          const SizedBox(height: 8),
          Opacity(
            opacity: numberOpacity,
            child: Row(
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
          const SizedBox(height: 10),
          _reveal(
            _headlineAt,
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
              _subAt,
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
            _reveal(_detailsAt, _badge(c), dy: 6),
          ],
          if (widget.isPlanWorkout && week != null) ...[
            const SizedBox(height: 14),
            _reveal(_detailsAt, _weekRow(c, week), dy: 0),
          ],
          if (showChips) ...[
            const SizedBox(height: 18),
            _reveal(
              _detailsAt,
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
      color: c.textPrimary.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: c.textPrimary.withValues(alpha: 0.15)),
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

/// One point along the ribbon's centre line: where it is, which way is
/// sideways, and how far along (0 → 1 by length) it sits.
class RibbonSample {
  final Offset p;
  final Offset n;
  final double u;
  const RibbonSample(this.p, this.n, this.u);
}

/// The ribbon's centre line, sampled evenly by length for one canvas size.
/// An S that enters top right, crosses the middle and leaves bottom left.
class RibbonGeometry {
  static const int _steps = 300;

  final List<RibbonSample> samples;
  const RibbonGeometry._(this.samples);

  static Size? _cachedSize;
  static RibbonGeometry? _cached;

  static RibbonGeometry forSize(Size size) {
    if (_cachedSize == size && _cached != null) return _cached!;
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(w * 1.08, h * 0.10)
      ..cubicTo(w * 0.30, h * 0.04, -w * 0.05, h * 0.34, w * 0.52, h * 0.46)
      ..cubicTo(w * 1.08, h * 0.58, w * 0.95, h * 0.86, -w * 0.10, h * 0.90);
    final metric = path.computeMetrics().first;
    final samples = <RibbonSample>[];
    for (var i = 0; i <= _steps; i++) {
      final t = metric.getTangentForOffset(metric.length * i / _steps)!;
      final v = t.vector;
      final len = v.distance == 0 ? 1.0 : v.distance;
      samples.add(
        RibbonSample(t.position, Offset(-v.dy / len, v.dx / len), i / _steps),
      );
    }
    _cachedSize = size;
    return _cached = RibbonGeometry._(samples);
  }

  RibbonSample at(double u) {
    final f = u.clamp(0.0, 1.0) * _steps;
    final i = f.floor().clamp(0, _steps - 1);
    final k = f - i;
    final a = samples[i], b = samples[i + 1];
    return RibbonSample(
      Offset.lerp(a.p, b.p, k)!,
      Offset.lerp(a.n, b.n, k)!,
      u.clamp(0.0, 1.0),
    );
  }

  /// Every sample up to [u], ending exactly at [u].
  List<RibbonSample> upTo(double u) {
    final end = u.clamp(0.0, 1.0);
    final last = (end * _steps).floor();
    return [...samples.sublist(0, last + 1), at(end)];
  }
}

/// Paints the run-finish ribbon: a soft glow, the tapered body in a
/// tail → middle → tip gradient with a rounded head, a thin echo line beside
/// it, and a ring marker for each kilometre the head has passed.
class RunRibbonPainter extends CustomPainter {
  /// How far the ribbon has run, 0 → 1.
  final double head;

  /// 1 = full strength; lower once the text is on screen.
  final double dim;

  /// Fractions of the ribbon at which a marker sits.
  final List<double> markers;
  final Color tail, mid, tip, markerFill, markerRing;

  const RunRibbonPainter({
    required this.head,
    required this.dim,
    required this.markers,
    required this.tail,
    required this.mid,
    required this.tip,
    required this.markerFill,
    required this.markerRing,
  });

  // The ribbon's width and gaps are designed for a 300-wide screen.
  static const double _designWidth = 300;

  @override
  void paint(Canvas canvas, Size size) {
    if (head <= 0.001 || size.isEmpty) return;
    final k = size.width / _designWidth;
    final w = size.width, h = size.height;
    double hw(double u) => (1.5 + 14 * math.pow(u, 1.4)) * k;

    final geo = RibbonGeometry.forSize(size);
    final pts = geo.upTo(head);
    final end = pts.last;

    Path body(double scale) {
      final path = Path();
      for (var i = 0; i < pts.length; i++) {
        final s = pts[i];
        final o = s.p + s.n * (hw(s.u) * scale);
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      for (var i = pts.length - 1; i >= 0; i--) {
        final s = pts[i];
        final o = s.p - s.n * (hw(s.u) * scale);
        path.lineTo(o.dx, o.dy);
      }
      return path..close();
    }

    // Glow.
    final glow = Paint()
      ..color = mid.withValues(alpha: 0.45 * dim)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 11 * k);
    canvas.drawPath(body(1.15), glow);
    canvas.drawCircle(end.p, hw(end.u) * 1.15, glow);

    // Body: faint violet tail → magenta → pale pink head.
    final shader = ui.Gradient.linear(
      Offset(w * 1.08, h * 0.10),
      Offset(-w * 0.10, h * 0.90),
      [
        tail.withValues(alpha: 0.55 * dim),
        mid.withValues(alpha: dim),
        tip.withValues(alpha: dim),
      ],
      const [0.0, 0.45, 1.0],
    );
    canvas.drawPath(body(1), Paint()..shader = shader);
    canvas.drawCircle(
      end.p,
      hw(end.u),
      Paint()..color = tip.withValues(alpha: dim),
    );

    // Echo: a thin line running just behind the head, to the side.
    final echoEnd = head - 0.09;
    if (echoEnd > 0.02) {
      final echo = Path();
      final ep = geo.upTo(echoEnd);
      for (var i = 0; i < ep.length; i++) {
        final s = ep[i];
        final o = s.p + s.n * (hw(s.u) + 16 * k);
        i == 0 ? echo.moveTo(o.dx, o.dy) : echo.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(
        echo,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * k
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = mid.withValues(alpha: 0.5 * dim),
      );
    }

    // Kilometre markers: pop in as the head passes.
    final markerAlpha = 0.35 + 0.65 * dim;
    for (final m in markers) {
      final q = ((head - m) / 0.05).clamp(0.0, 1.0);
      if (q <= 0) continue;
      final s =
          Curves.easeOutCubic.transform(q) * (1 + 0.18 * math.sin(q * math.pi));
      final at = geo.at(m);
      final centre = at.p + at.n * (hw(m) + 16 * k);
      canvas.drawCircle(
        centre,
        5.5 * k * s,
        Paint()..color = markerFill.withValues(alpha: markerAlpha),
      );
      canvas.drawCircle(
        centre,
        5.5 * k * s,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 * k
          ..color = markerRing.withValues(alpha: markerAlpha),
      );
    }
  }

  @override
  bool shouldRepaint(RunRibbonPainter old) =>
      old.head != head ||
      old.dim != dim ||
      old.tail != tail ||
      old.mid != mid ||
      old.tip != tip ||
      old.markerFill != markerFill ||
      old.markerRing != markerRing ||
      !_sameMarkers(old.markers, markers);

  static bool _sameMarkers(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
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
