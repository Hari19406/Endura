/// The free-trial page: shown after onboarding, in place of a separate
/// paywall. An image fills the top third of the screen, with everything else
/// on a sheet that pulls up over it. The sheet leads with the athlete's own
/// plan, drawn as a course from the route markers they'll see on every run: a
/// green start dot, the weekly distance climbing to its peak, the checkered
/// finish disc. Below it, a rail lays out exactly what happens during the trial
/// (today → cancel window → billing) and they pick yearly or monthly and start
/// it right here.
///
/// Gold is reserved for money: the selected plan and the stop where it bills.
///
/// [FreeTrialPage] is display-only, so the Dev Launcher can preview it with
/// sample prices. [FreeTrialScreen] loads the real offering from RevenueCat
/// and runs the purchase.
///
/// Hidden until the trial launches — flip [kFreeTrialPageEnabled].
library;

import 'dart:async';
import 'dart:math';
import 'dart:ui' show PathMetric;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../services/analytics_service.dart';
import '../services/revenue_cat_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/trial_period.dart';
import '../utils/unit_utils.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/glass_card.dart';
import '../widgets/route_endpoint_markers.dart';
import 'onboarding_screen.dart' show EC, ET;

/// Off until the free-trial decision is made. When on, Welcome's "Let's get to
/// work" opens [FreeTrialScreen] instead of going straight into the app.
const kFreeTrialPageEnabled = false;

/// The dismiss link. Product decision (2026-11-05): kept word for word.
const kTrialDismissLabel = "No thanks, I don't want to finish strong";

/// The image behind the sheet: Pexels photo 878151 (Pexels license, no credit
/// required). To swap it, replace this file and do a full restart.
const _kHeroImage = 'assets/free_trial_hero.jpg';

const double _kCardRadius = 10;
const double _kCtaRadius = 28;
const double _kSheetRadius = 24;

/// Prices and distances read like a runner's stopwatch, same as the paywall.
TextStyle _numeralStyle(
  Color color, {
  required double fontSize,
  FontWeight fontWeight = FontWeight.bold,
}) {
  return TextStyle(
    color: color,
    fontSize: fontSize,
    fontWeight: fontWeight,
    fontFamily: 'monospace',
    fontFeatures: const [FontFeature.tabularFigures()],
    letterSpacing: 0.2,
  );
}

/// One row in the plan picker.
class TrialPlanOption {
  final String label; // 'Yearly' / 'Monthly'
  final String price; // '₹3,650'
  final String period; // 'year' / 'month'
  final String? perMonth; // '₹304/mo' — yearly only
  final String? fullPrice; // '₹5,988' — struck through, yearly only
  final String? badge; // 'SAVE 39%'

  /// Free days before billing; null when this plan has no trial.
  final int? trialDays;

  const TrialPlanOption({
    required this.label,
    required this.price,
    required this.period,
    this.perMonth,
    this.fullPrice,
    this.badge,
    this.trialDays,
  });
}

class FreeTrialPage extends StatefulWidget {
  /// "18 weeks to the March Half Marathon".
  final String title;

  /// "4 runs a week · peaks at 55 km · long runs Saturdays".
  final String summary;

  /// Effective km per plan week, for the course. Empty hides it.
  final List<double> weeklyKm;

  /// Yearly first — it's selected by default. Empty while loading or when
  /// the store couldn't be reached.
  final List<TrialPlanOption> options;

  final bool loading;

  /// Starts the trial on the chosen plan.
  final Future<void> Function(TrialPlanOption) onStart;

  /// Shown when [options] is empty after loading.
  final VoidCallback? onRetry;

  const FreeTrialPage({
    super.key,
    required this.title,
    required this.summary,
    required this.weeklyKm,
    required this.options,
    required this.onStart,
    this.loading = false,
    this.onRetry,
  });

  @override
  State<FreeTrialPage> createState() => _FreeTrialPageState();
}

class _FreeTrialPageState extends State<FreeTrialPage> {
  static final ThemeData _darkTheme = AppTheme.dark;

  int _selected = 0;
  bool _busy = false;

  TrialPlanOption? get _option =>
      widget.options.isEmpty ? null : widget.options[_selected];

  String get _store => defaultTargetPlatform == TargetPlatform.iOS
      ? 'the App Store'
      : 'Google Play';

  Future<void> _start() async {
    final o = _option;
    if (o == null || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.onStart(o);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void didUpdateWidget(FreeTrialPage old) {
    super.didUpdateWidget(old);
    if (_selected >= widget.options.length) _selected = 0;
  }

  @override
  Widget build(BuildContext context) {
    final o = _option;
    final trialDays = o?.trialDays;
    return Theme(
      data: _darkTheme,
      child: Builder(
        builder: (context) {
          final c = context.colors;
          return AmbientScaffold(
            safeArea: false,
            body: Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => _heroAndSheet(context, box, c),
                  ),
                ),
                // Pinned under the sheet, so the CTA is always in reach.
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.background,
                    border: Border(top: BorderSide(color: c.divider)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                      child: Column(
                        children: [
                          _TrialCta(
                            label: widget.loading
                                ? 'Loading plans'
                                : o == null
                                ? 'Try again'
                                : trialDays != null
                                ? 'Start $trialDays-day free trial'
                                : 'Continue with ${o.label.toLowerCase()}',
                            busy: _busy,
                            onPressed: widget.loading || _busy
                                ? null
                                : o == null
                                ? widget.onRetry
                                : _start,
                          ),
                          if (o != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              trialDays != null
                                  ? '$trialDays days free, then '
                                        '${o.price}/${o.period}. Cancel anytime.'
                                  : '${o.price}/${o.period}. Cancel anytime.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                color: EC.textSecondary,
                              ),
                            ),
                          ],
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).maybePop(false),
                            child: Text(
                              kTrialDismissLabel,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: c.textTertiary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// The image fills the top third of the screen and the sheet rests just
  /// below it; pulling the sheet up covers the image, stopping short of the
  /// status bar.
  Widget _heroAndSheet(BuildContext context, BoxConstraints box, AppColors c) {
    final media = MediaQuery.of(context);
    final height = max(1.0, box.maxHeight);
    final heroHeight = media.size.height / 3;
    final resting = ((height - heroHeight) / height).clamp(0.25, 1.0);
    final pulledUp = max(resting, (height - media.padding.top - 8) / height);
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          // Runs on behind the sheet's rounded corners.
          height: heroHeight + _kSheetRadius,
          child: const _TrialHero(),
        ),
        DraggableScrollableSheet(
          initialChildSize: resting,
          minChildSize: resting,
          maxChildSize: pulledUp,
          builder: (context, scrollController) => ClipRRect(
            key: const Key('free-trial-sheet'),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(_kSheetRadius),
            ),
            child: ColoredBox(
              color: c.background,
              // The sheet covers the page's ambient glow, so it brings a
              // little of its own.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(1.1, -1),
                    radius: 1.1,
                    colors: [
                      c.heroGradientStart.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: SingleChildScrollView(
                  controller: scrollController,
                  child: _sheetContent(c),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sheetContent(AppColors c) {
    final o = _option;
    final trialDays = o?.trialDays;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(top: 10, bottom: 16),
            decoration: BoxDecoration(
              color: c.textFaint,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Padding(
          padding: ET.pagePad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Your plan is ready',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: EC.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.title,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: EC.textPrimary,
                  height: 1.15,
                  letterSpacing: -0.5,
                ),
              ),
            ],
          ),
        ),
        if (widget.weeklyKm.any((km) => km > 0))
          _PlanCourse(weeklyKm: widget.weeklyKm),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.summary,
                style: const TextStyle(
                  fontSize: 14,
                  color: EC.textSecondary,
                  height: 1.4,
                ),
              ),
              if (trialDays != null) ...[
                const SizedBox(height: 24),
                _TrialRail(option: o!, trialDays: trialDays, store: _store),
              ],
              const SizedBox(height: 26),
              Text(
                trialDays != null
                    ? 'Pick a plan for your free trial'
                    : 'Pick a plan',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: EC.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              _picker(c),
            ],
          ),
        ),
      ],
    );
  }

  Widget _picker(AppColors c) {
    if (widget.loading) {
      return SizedBox(
        height: 136,
        child: Center(
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation(c.heroGradientStart),
          ),
        ),
      );
    }
    if (widget.options.isEmpty) {
      return const Text(
        'We couldn’t load the plans. Check your connection and try again.',
        style: TextStyle(fontSize: 13, color: EC.textSecondary, height: 1.45),
      );
    }
    return Column(
      children: [
        for (var i = 0; i < widget.options.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _PlanRow(
            option: widget.options[i],
            selected: i == _selected,
            onTap: _busy
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    setState(() => _selected = i);
                  },
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// THE HERO — the image behind the sheet
// ─────────────────────────────────────────────────────────────────────────────

/// Decorative. The hero gradient shows while the image loads, and stays if it
/// ever fails to.
class _TrialHero extends StatelessWidget {
  const _TrialHero();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ExcludeSemantics(
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(decoration: BoxDecoration(gradient: c.heroGradient)),
          Image.asset(
            _kHeroImage,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
          // Keeps the status bar readable over a bright photo.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, 0.35],
                colors: [
                  EC.black.withValues(alpha: 0.4),
                  EC.black.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// THE COURSE — the plan's weekly distance, drawn like a route
// ─────────────────────────────────────────────────────────────────────────────

/// Full-bleed, on the page's glow rather than in a card. The line draws itself
/// once on open, the page's one piece of unprompted motion; it's already drawn
/// when the OS has "reduce motion" on.
class _PlanCourse extends StatefulWidget {
  final List<double> weeklyKm;

  const _PlanCourse({required this.weeklyKm});

  @override
  State<_PlanCourse> createState() => _PlanCourseState();
}

class _PlanCourseState extends State<_PlanCourse>
    with SingleTickerProviderStateMixin {
  static const double _height = 164;

  late final AnimationController _draw = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  late final Animation<double> _reveal = CurvedAnimation(
    parent: _draw,
    curve: Curves.easeInOutCubic,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.of(context).disableAnimations) {
      _draw.value = 1;
    } else {
      _draw.forward();
    }
  }

  @override
  void dispose() {
    _draw.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final weeks = widget.weeklyKm.length;
    final peakKm = widget.weeklyKm.reduce(max);
    final peakWeek = widget.weeklyKm.indexOf(peakKm) + 1;
    final useMiles = UnitUtils.useMilesNotifier.value;
    final peakLabel =
        '${UnitUtils.displayDistance(peakKm, useMiles).round()} '
        '${UnitUtils.unitLabel(useMiles)}';

    return Semantics(
      container: true,
      label:
          'Weekly distance over $weeks weeks, '
          'peaking at $peakLabel in week $peakWeek',
      child: ExcludeSemantics(
        child: Column(
          children: [
            SizedBox(
              width: double.infinity,
              height: _height,
              child: LayoutBuilder(
                builder: (context, box) {
                  final course = _CourseGeometry(
                    widget.weeklyKm,
                    Size(box.maxWidth, _height),
                  );
                  return RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _reveal,
                      builder: (context, _) => Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _CoursePainter(
                                course: course,
                                reveal: _reveal.value,
                                colors: c,
                              ),
                            ),
                          ),
                          _PeakLabel(
                            course: course,
                            shown: course.isPassed(course.peak, _reveal.value),
                            week: peakWeek,
                            distance: peakLabel,
                            canvasWidth: box.maxWidth,
                            canvasHeight: _height,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: ET.pagePad,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _CourseEndLabel('Week 1', c),
                  if (weeks > 1) _CourseEndLabel('Week $weeks', c),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CourseEndLabel extends StatelessWidget {
  final String text;
  final AppColors colors;

  const _CourseEndLabel(this.text, this.colors);

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(fontSize: 12, color: colors.textTertiary));
}

/// The peak week's distance, standing on the curve. Appears as the line
/// reaches it.
class _PeakLabel extends StatelessWidget {
  static const double _width = 120;

  final _CourseGeometry course;
  final bool shown;
  final int week;
  final String distance;
  final double canvasWidth, canvasHeight;

  const _PeakLabel({
    required this.course,
    required this.shown,
    required this.week,
    required this.distance,
    required this.canvasWidth,
    required this.canvasHeight,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final maxLeft = max(0.0, canvasWidth - _width);
    return Positioned(
      left: (course.peak.dx - _width / 2).clamp(0.0, maxLeft),
      width: _width,
      // Anchored from below so larger text grows away from the curve.
      bottom: canvasHeight - course.peak.dy + 11,
      child: AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: const Duration(milliseconds: 220),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Week $week',
              style: TextStyle(fontSize: 11, color: c.textSecondary),
            ),
            Text(distance, style: _numeralStyle(EC.textPrimary, fontSize: 17)),
          ],
        ),
      ),
    );
  }
}

/// Where every week sits on the canvas. The line runs between the page margins
/// so its ends line up with the text; the fill carries on to the screen edges.
class _CourseGeometry {
  static const double _inset = 24, _top = 52, _floorGap = 12;

  final List<Offset> points;
  final Offset peak;
  final Path line, area;
  final PathMetric metric;

  _CourseGeometry._(this.points, this.peak, this.line, this.area, this.metric);

  factory _CourseGeometry(List<double> weeklyKm, Size size) {
    final peakKm = weeklyKm.reduce(max);
    final floor = size.height - _floorGap;
    double yOf(double km) => floor - (km / peakKm) * (floor - _top);

    // One week still needs a line to draw, so it runs flat across.
    final kms = weeklyKm.length == 1 ? [weeklyKm[0], weeklyKm[0]] : weeklyKm;
    final span = size.width - _inset * 2;
    final points = [
      for (var i = 0; i < kms.length; i++)
        Offset(_inset + span * i / (kms.length - 1), yOf(kms[i])),
    ];

    // Flat tangents at each week: the curve can't overshoot the real numbers,
    // and cutback weeks read as dips in an elevation profile.
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final midX = (a.dx + b.dx) / 2;
      line.cubicTo(midX, a.dy, midX, b.dy, b.dx, b.dy);
    }

    final area = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, points.first.dy)
      ..extendWithPath(line, Offset.zero)
      ..lineTo(size.width, points.last.dy)
      ..lineTo(size.width, size.height)
      ..close();

    return _CourseGeometry._(
      points,
      points[weeklyKm.indexOf(peakKm)],
      line,
      area,
      line.computeMetrics().first,
    );
  }

  Offset tipAt(double reveal) =>
      metric.getTangentForOffset(metric.length * reveal)?.position ??
      points.first;

  bool isPassed(Offset point, double reveal) =>
      reveal >= 1 || tipAt(reveal).dx >= point.dx;
}

class _CoursePainter extends CustomPainter {
  final _CourseGeometry course;
  final double reveal;
  final AppColors colors;

  const _CoursePainter({
    required this.course,
    required this.reveal,
    required this.colors,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final done = reveal >= 1;
    final tip = course.tipAt(reveal);
    final bounds = Offset.zero & size;

    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(0, 0, done ? size.width : tip.dx, size.height),
    );
    canvas.drawPath(
      course.area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colors.heroGradientStart.withValues(alpha: 0.30),
            colors.heroGradientEnd.withValues(alpha: 0),
          ],
        ).createShader(bounds),
    );
    canvas.restore();

    // Climbs into the brighter end of the hero gradient as the weeks build.
    final lineShader = LinearGradient(
      colors: [colors.heroGradientEnd, colors.heroGradientStart],
    ).createShader(bounds);
    final drawn = course.metric.extractPath(0, course.metric.length * reveal);
    canvas.drawPath(
      drawn,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 7
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7)
        ..shader = lineShader,
    );
    canvas.drawPath(
      drawn,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 3
        ..shader = lineShader,
    );

    if (course.isPassed(course.peak, reveal)) {
      canvas.drawLine(
        course.peak,
        Offset(course.peak.dx, size.height),
        Paint()
          ..color = EC.white.withValues(alpha: 0.16)
          ..strokeWidth = 1,
      );
      canvas.drawCircle(course.peak, 6, Paint()..color = colors.background);
      canvas.drawCircle(course.peak, 4, Paint()..color = EC.white);
    }

    // Same start and finish as a route on the map.
    canvas.drawCircle(course.points.first, 7, Paint()..color = colors.surface);
    canvas.drawCircle(course.points.first, 5, Paint()..color = colors.success);
    if (done) {
      paintRouteFinishMarker(canvas, course.points.last, size: 20);
    } else {
      canvas.drawCircle(tip, 3.5, Paint()..color = EC.white);
    }
  }

  @override
  bool shouldRepaint(_CoursePainter old) =>
      old.reveal != reveal || old.course != course || old.colors != colors;
}

// ─────────────────────────────────────────────────────────────────────────────
// THE TRIAL RAIL — today → cancel window → billing
// ─────────────────────────────────────────────────────────────────────────────

class _TrialRail extends StatelessWidget {
  final TrialPlanOption option;
  final int trialDays;
  final String store;

  const _TrialRail({
    required this.option,
    required this.trialDays,
    required this.store,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _RailStop(
            node: _RailNode(
              icon: PhosphorIconsBold.lockOpen,
              iconColor: EC.white,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: c.heroGradient,
              ),
            ),
            railColors: [c.heroGradientStart, c.border],
            when: 'Today',
            text: 'Your whole plan unlocks',
          ),
        ),
        Expanded(
          child: _RailStop(
            node: _RailNode(
              icon: PhosphorIconsRegular.calendarX,
              iconColor: EC.textPrimary,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: EC.surface,
                border: Border.all(color: c.border),
              ),
            ),
            railColors: [c.border, c.goldAccent],
            when: 'Day ${max(1, trialDays - 2)}',
            text: 'Cancel in $store, no charge',
          ),
        ),
        Expanded(
          child: _RailStop(
            node: _RailNode(
              icon: PhosphorIconsRegular.creditCard,
              iconColor: c.goldAccent,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.goldAccent.withValues(alpha: 0.15),
                border: Border.all(color: c.goldAccent),
              ),
            ),
            when: 'Day $trialDays',
            text: '${option.label} plan starts, ${option.price}',
          ),
        ),
      ],
    );
  }
}

class _RailNode extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final BoxDecoration decoration;

  const _RailNode({
    required this.icon,
    required this.iconColor,
    required this.decoration,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: 28,
    height: 28,
    decoration: decoration,
    child: Icon(icon, size: 14, color: iconColor),
  );
}

class _RailStop extends StatelessWidget {
  final Widget node;

  /// The rail running on to the next stop; null on the last one.
  final List<Color>? railColors;
  final String when, text;

  const _RailStop({
    required this.node,
    this.railColors,
    required this.when,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    final rail = railColors;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              node,
              if (rail != null)
                Expanded(
                  child: Container(
                    height: 2,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: rail),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: EdgeInsets.only(right: rail == null ? 0 : 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  when,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: EC.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  text,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: EC.textSecondary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// THE PICKER AND CTA — same language as the paywall
// ─────────────────────────────────────────────────────────────────────────────

class _PlanRow extends StatelessWidget {
  final TrialPlanOption option;
  final bool selected;
  final VoidCallback? onTap;

  const _PlanRow({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // The glass rim is a custom border that can't be lerped, so the gold
        // selected state animates on its own layer above the glass.
        child: DecoratedBox(
          decoration: glassCardDecoration(c),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
            decoration: BoxDecoration(
              color: selected
                  ? c.goldAccent.withValues(alpha: 0.08)
                  : c.goldAccent.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(_kCardRadius),
              border: Border.all(
                color: selected
                    ? c.goldAccent
                    : c.goldAccent.withValues(alpha: 0),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  selected
                      ? PhosphorIconsFill.checkCircle
                      : PhosphorIconsRegular.circle,
                  color: selected ? c.goldAccent : c.textTertiary,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(child: _nameColumn(c)),
                const SizedBox(width: 10),
                // Long prices (IDR, large text) shrink instead of overflowing.
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 118),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: _priceColumn(c),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _nameColumn(AppColors c) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            option.label,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: EC.textPrimary,
            ),
          ),
          if (option.badge != null)
            FittedBox(
              fit: BoxFit.scaleDown,
              child: _SavingBadge(option.badge!),
            ),
        ],
      ),
      if (option.perMonth != null) ...[
        const SizedBox(height: 3),
        Text(
          option.perMonth!,
          style: _numeralStyle(
            c.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.normal,
          ),
        ),
      ],
    ],
  );

  Widget _priceColumn(AppColors c) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Text(option.price, style: _numeralStyle(EC.textPrimary, fontSize: 19)),
      const SizedBox(height: 2),
      Text.rich(
        TextSpan(
          children: [
            if (option.fullPrice != null) ...[
              TextSpan(
                text: option.fullPrice,
                style: const TextStyle(decoration: TextDecoration.lineThrough),
              ),
              const TextSpan(text: '  '),
            ],
            TextSpan(text: 'per ${option.period}'),
          ],
        ),
        style: TextStyle(fontSize: 12, color: c.textTertiary),
      ),
    ],
  );
}

class _SavingBadge extends StatelessWidget {
  final String text;

  const _SavingBadge(this.text);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.goldAccent.withValues(alpha: 0.15),
        border: Border.all(color: c.goldAccent),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(PhosphorIconsFill.sparkle, color: c.goldAccent, size: 11),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              color: c.goldAccent,
              fontSize: 10,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}

/// The 28px pill on the hero gradient. Solid and quiet while there's nothing
/// to press.
class _TrialCta extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  const _TrialCta({
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final lit = busy || onPressed != null;
    final radius = BorderRadius.circular(_kCtaRadius);
    return Opacity(
      opacity: busy ? 0.6 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: lit ? c.heroGradient : null,
          color: lit ? null : EC.surface2,
          borderRadius: radius,
        ),
        child: SizedBox(
          width: double.infinity,
          height: 56,
          child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.transparent,
              disabledBackgroundColor: Colors.transparent,
              shadowColor: Colors.transparent,
              foregroundColor: EC.white,
              disabledForegroundColor: lit ? EC.white : EC.muted,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: radius),
            ),
            child: busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(EC.white),
                    ),
                  )
                : Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// LIVE SCREEN — real offering + purchase
// ─────────────────────────────────────────────────────────────────────────────

/// Loads the RevenueCat offering, maps it to picker cards and buys the chosen
/// package. Pops `true` once the athlete is Pro, `false` on dismiss.
class FreeTrialScreen extends StatefulWidget {
  final String title, summary, source;
  final List<double> weeklyKm;

  const FreeTrialScreen({
    super.key,
    required this.title,
    required this.summary,
    required this.weeklyKm,
    this.source = 'onboarding_trial',
  });

  @override
  State<FreeTrialScreen> createState() => _FreeTrialScreenState();
}

class _FreeTrialScreenState extends State<FreeTrialScreen> {
  bool _loading = true;
  final _packages = <TrialPlanOption, Package>{};
  List<TrialPlanOption> _options = const [];
  bool _converted = false;

  @override
  void initState() {
    super.initState();
    Analytics.paywallViewed(source: widget.source);
    _load();
  }

  @override
  void dispose() {
    if (!_converted) Analytics.paywallDismissed(source: widget.source);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final offering = await RevenueCatService.fetchOffering();
    if (!mounted) return;
    _packages.clear();
    final annual = offering.annual, monthly = offering.monthly;
    final options = <TrialPlanOption>[];
    if (annual != null) {
      final yearly = annualOption(annual, monthly);
      _packages[yearly] = annual;
      options.add(yearly);
    }
    if (monthly != null) {
      final m = monthlyOption(monthly);
      _packages[m] = monthly;
      options.add(m);
    }
    setState(() {
      _options = options;
      _loading = false;
    });
  }

  Future<void> _purchase(TrialPlanOption option) async {
    final package = _packages[option];
    if (package == null) return;
    HapticFeedback.mediumImpact();
    final product = package.storeProduct;
    final plan = package.packageType.name;
    final hasTrial = option.trialDays != null;
    Analytics.purchaseStarted(
      source: widget.source,
      plan: plan,
      price: product.price,
      currency: product.currencyCode,
      hasTrial: hasTrial,
    );
    try {
      final nowPro = await RevenueCatService.purchasePackage(package);
      if (nowPro) {
        _converted = true;
        await Analytics.subscriptionStarted(
          source: widget.source,
          plan: plan,
          price: product.price,
          currency: product.currencyCode,
          hasTrial: hasTrial,
        );
        if (mounted) Navigator.pop(context, true);
      } else {
        Analytics.purchaseFailed(
          source: widget.source,
          plan: plan,
          reason: 'no_entitlement',
        );
      }
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);
      if (code == PurchasesErrorCode.purchaseCancelledError) {
        Analytics.purchaseCancelled(source: widget.source, plan: plan);
        return;
      }
      Analytics.purchaseFailed(
        source: widget.source,
        plan: plan,
        reason: code.name,
      );
      _snack('Something went wrong. Try again in a moment.');
    } catch (e) {
      Analytics.purchaseFailed(
        source: widget.source,
        plan: plan,
        reason: e is TimeoutException ? 'timeout' : 'unknown',
      );
      _snack('Couldn’t reach the store. Check your connection.');
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: EC.surface2,
          content: Text(message, style: const TextStyle(color: EC.textPrimary)),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return FreeTrialPage(
      title: widget.title,
      summary: widget.summary,
      weeklyKm: widget.weeklyKm,
      options: _options,
      loading: _loading,
      onStart: _purchase,
      onRetry: _load,
    );
  }
}

/// Yearly card: store price, its monthly equivalent, monthly × 12 struck
/// through and the real saving — only when a monthly plan exists to compare.
@visibleForTesting
TrialPlanOption annualOption(Package annual, Package? monthly) {
  final p = annual.storeProduct;
  final m = monthly?.storeProduct;
  final full = m == null ? null : m.price * 12;
  final saving = full == null || full <= 0
      ? null
      : ((1 - p.price / full) * 100).round();
  final intro = freeTrialOf(annual);
  return TrialPlanOption(
    label: 'Yearly',
    price: p.priceString,
    period: 'year',
    perMonth: '${_money(p.price / 12, p.currencyCode)}/mo',
    fullPrice: saving != null && saving > 0
        ? _money(full!, p.currencyCode)
        : null,
    badge: saving != null && saving > 0 ? 'SAVE $saving%' : null,
    trialDays: intro == null ? null : trialDaysOf(intro),
  );
}

@visibleForTesting
TrialPlanOption monthlyOption(Package monthly) {
  final p = monthly.storeProduct;
  final intro = freeTrialOf(monthly);
  return TrialPlanOption(
    label: 'Monthly',
    price: p.priceString,
    period: 'month',
    trialDays: intro == null ? null : trialDaysOf(intro),
  );
}

/// "₹304" / "$5.75" — whole units once the amount is large enough that cents
/// are noise, in the store's currency.
String _money(double amount, String currencyCode) {
  final whole = amount >= 100;
  try {
    return NumberFormat.simpleCurrency(
      name: currencyCode,
      decimalDigits: whole ? 0 : 2,
    ).format(whole ? amount.round() : amount);
  } catch (_) {
    return amount.toStringAsFixed(whole ? 0 : 2);
  }
}
