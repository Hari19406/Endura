// lib/widgets/week_progress_tiles.dart
//
// The two square tiles under Home's THIS WEEK strip: a ring for this week's
// planned runs and the weekly streak. Both are square at normal text size and
// grow taller (together) when the athlete's text is large.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../theme/app_colors.dart';
import 'glass_card.dart';

const double _gap = 12;

class WeekProgressTiles extends StatelessWidget {
  /// Planned runs done / planned this Monday–Sunday.
  final int done;
  final int target;

  /// True while a planned run is still today or ahead this week.
  final bool hasOpenRuns;

  /// Good weeks in a row (ConsistencyService).
  final int streakWeeks;

  /// Last week was missed and forgiven.
  final bool lastWeekForgiven;

  /// There was a streak before, so zero means it ended.
  final bool hadStreak;

  final VoidCallback? onRingTap;

  const WeekProgressTiles({
    super.key,
    required this.done,
    required this.target,
    required this.hasOpenRuns,
    required this.streakWeeks,
    this.lastWeekForgiven = false,
    this.hadStreak = false,
    this.onRingTap,
  });

  String get _ringCaption {
    if (target == 0) return 'No runs this week';
    if (done >= target) return 'Week complete';
    if (!hasOpenRuns) return '$done of $target done';
    return '${target - done} more to go';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final side = (box.maxWidth - _gap) / 2;
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _ringTile(context, side)),
              const SizedBox(width: _gap),
              Expanded(child: _streakTile(context, side)),
            ],
          ),
        );
      },
    );
  }

  Widget _ringTile(BuildContext context, double side) {
    final c = context.colors;
    final diameter = side * 0.52;
    final ratio = target > 0 ? (done / target).clamp(0.0, 1.0) : 0.0;
    return Semantics(
      button: onRingTap != null,
      onTap: onRingTap,
      label: target == 0
          ? _ringCaption
          : '$done of $target runs done this week. $_ringCaption',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onRingTap,
        child: _Tile(
          key: const Key('week-ring-tile'),
          side: side,
          label: 'RUNS',
          caption: _ringCaption,
          child: SizedBox.square(
            dimension: diameter,
            child: CustomPaint(
              painter: _RingPainter(
                ratio: ratio,
                track: c.divider,
                gradient: c.heroGradient,
              ),
              child: Padding(
                padding: EdgeInsets.all(diameter * 0.18),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text.rich(
                          TextSpan(
                            text: '$done',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              height: 1,
                              color: c.textPrimary,
                            ),
                            children: [
                              TextSpan(
                                text: '/$target',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: c.textTertiary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'runs',
                          style: TextStyle(fontSize: 11, color: c.textTertiary),
                        ),
                      ],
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

  Widget _streakTile(BuildContext context, double side) {
    final c = context.colors;
    final active = streakWeeks > 0;
    final inARow = streakWeeks == 1
        ? 'good week in a row'
        : 'good weeks in a row';
    final caption = !active
        ? (hadStreak ? 'Start a new one this week' : 'Finish this week')
        : lastWeekForgiven
        ? 'Last week forgiven'
        : inARow;
    const flame = Icon(PhosphorIconsFill.flame, size: 44, color: Colors.white);
    return Semantics(
      label: !active
          ? 'No streak yet. $caption'
          : lastWeekForgiven
          ? '$streakWeeks $inARow. $caption'
          : '$streakWeeks $caption',
      excludeSemantics: true,
      child: _Tile(
        key: const Key('week-streak-tile'),
        side: side,
        label: 'STREAK',
        caption: caption,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            active
                ? ShaderMask(
                    shaderCallback: c.heroGradient.createShader,
                    blendMode: BlendMode.srcIn,
                    child: flame,
                  )
                : Icon(PhosphorIconsFill.flame, size: 44, color: c.textFaint),
            const SizedBox(height: 4),
            Text(
              '$streakWeeks',
              style: TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w800,
                height: 1,
                color: c.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final double side;
  final String label;
  final String caption;
  final Widget child;

  const _Tile({
    super.key,
    required this.side,
    required this.label,
    required this.caption,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      constraints: BoxConstraints(minHeight: side),
      decoration: glassCardDecoration(c),
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
                color: c.textTertiary,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: child,
          ),
          Text(
            caption,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: c.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double ratio;
  final Color track;
  final Gradient gradient;

  const _RingPainter({
    required this.ratio,
    required this.track,
    required this.gradient,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * 0.1;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = track;
    canvas.drawArc(rect, 0, 2 * math.pi, false, paint);
    if (ratio <= 0) return;
    paint
      ..shader = gradient.createShader(rect)
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * ratio, false, paint);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.ratio != ratio || old.track != track || old.gradient != gradient;
}
