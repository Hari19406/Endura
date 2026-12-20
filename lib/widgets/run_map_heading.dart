// lib/widgets/run_map_heading.dart
//
// Live-run map chrome for the heading-up map: the position dot with its
// direction beam, and the compass badge. Both take their colours from the app
// theme (accent / onAccent) so they follow the ambient look in dark and light.

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../theme/app_colors.dart';
import '../utils/map_heading.dart';

/// One frame of map state, published by the run screen's map ticker. Held in a
/// ValueNotifier so the dot and badge repaint every frame without rebuilding
/// the (very large) run screen.
class MapHeadingFrame {
  /// Where the dot is drawn (smoothed, dead-reckoned between GPS fixes).
  final LatLng position;

  /// Map rotation in degrees, clockwise (what flutter_map calls `rotation`).
  final double mapRotation;

  /// Beam direction in degrees clockwise from the top of the screen.
  final double beamAngle;

  /// Compass bearing currently at the top of the screen.
  final double topBearing;

  final bool northUp;

  const MapHeadingFrame({
    required this.position,
    required this.mapRotation,
    required this.beamAngle,
    required this.topBearing,
    required this.northUp,
  });
}

/// The map dot colour: the app's brand pink-to-purple (the AmbientScaffold /
/// hero glow pair), leaning toward the pink so it reads as magenta rather than
/// plain purple. The light palette's hero tokens are purple-only (no pink), so
/// the saturated dark-palette pair is used in both modes; it stays clearly
/// visible on both the dark and the light map.
Color mapDotColor() => Color.lerp(
  AppColors.dark.heroGradientStart,
  AppColors.dark.heroGradientEnd,
  0.3,
)!;

/// Ring around the dot: the same hue, lightened, so it reads as part of the
/// dot rather than a separate black outline.
Color mapDotRingColor() => Color.lerp(mapDotColor(), Colors.white, 0.6)!;

/// Plain position dot with a soft direction beam. Marker size is square so the
/// dot sits exactly on the marker point; the beam is painted around it.
class HeadingDotMarker extends StatelessWidget {
  /// Footprint of the whole marker (dot plus beam).
  static const double size = 168;

  /// Beam direction in degrees clockwise from the top of the screen.
  final double beamAngle;

  const HeadingDotMarker({super.key, required this.beamAngle});

  @override
  Widget build(BuildContext context) {
    final dot = mapDotColor();
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _BeamPainter(color: Colors.white, angleDegrees: beamAngle),
        child: Center(
          child: Container(
            key: const Key('run-position-dot'),
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: dot,
              shape: BoxShape.circle,
              border: Border.all(color: mapDotRingColor(), width: 3),
              boxShadow: [
                BoxShadow(
                  color: dot.withValues(alpha: 0.45),
                  blurRadius: 10,
                  spreadRadius: 1,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BeamPainter extends CustomPainter {
  final Color color;
  final double angleDegrees;

  const _BeamPainter({required this.color, required this.angleDegrees});

  static const double _halfAngle = 30 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color.withValues(alpha: 0.5), color.withValues(alpha: 0)],
        stops: const [0.12, 1.0],
      ).createShader(rect);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angleDegrees * math.pi / 180);
    canvas.translate(-center.dx, -center.dy);
    final path = Path()
      ..moveTo(center.dx, center.dy)
      ..arcTo(rect, -math.pi / 2 - _halfAngle, _halfAngle * 2, false)
      ..close();
    // Faint dark underlay so the white beam still reads on a light map.
    canvas.drawPath(
      path,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.black.withValues(alpha: 0.16),
            Colors.black.withValues(alpha: 0),
          ],
          stops: const [0.12, 1.0],
        ).createShader(rect),
    );
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BeamPainter old) =>
      old.angleDegrees != angleDegrees || old.color != color;
}

/// Round compass dial. The ring turns with the map and the letter names the
/// direction at the top of the screen. Tap to switch heading-up / north-up.
class MapCompassBadge extends StatelessWidget {
  static const double size = 48;

  final ValueListenable<MapHeadingFrame?> frame;
  final VoidCallback onTap;

  const MapCompassBadge({super.key, required this.frame, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ValueListenableBuilder<MapHeadingFrame?>(
      valueListenable: frame,
      builder: (context, f, _) {
        final northUp = f?.northUp ?? false;
        return Semantics(
          button: true,
          label: northUp
              ? 'Map is north up. Switch to heading up'
              : 'Map follows your heading. Switch to north up',
          excludeSemantics: true,
          child: GestureDetector(
            key: const Key('run-compass'),
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: c.surface,
                shape: BoxShape.circle,
                border: Border.all(color: c.border),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Transform.rotate(
                    angle: (f?.mapRotation ?? 0) * math.pi / 180,
                    child: CustomPaint(
                      size: const Size.square(size),
                      painter: _DialPainter(
                        tick: c.textTertiary,
                        north: c.danger,
                      ),
                    ),
                  ),
                  Text(
                    cardinalLabel(f?.topBearing ?? 0),
                    style: TextStyle(
                      color: c.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      height: 1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DialPainter extends CustomPainter {
  final Color tick;
  final Color north;

  const _DialPainter({required this.tick, required this.north});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final tickPaint = Paint()
      ..color = tick
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    // East, south, west ticks.
    for (final deg in const [90.0, 180.0, 270.0]) {
      final a = (deg - 90) * math.pi / 180;
      canvas.drawLine(
        c + Offset(math.cos(a), math.sin(a)) * (r - 5.5),
        c + Offset(math.cos(a), math.sin(a)) * (r - 2.5),
        tickPaint,
      );
    }
    // North marker: a small triangle at the top of the ring.
    final tri = Path()
      ..moveTo(c.dx, c.dy - r + 2)
      ..lineTo(c.dx + 3.4, c.dy - r + 8)
      ..lineTo(c.dx - 3.4, c.dy - r + 8)
      ..close();
    canvas.drawPath(tri, Paint()..color = north);
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.tick != tick || old.north != north;
}
