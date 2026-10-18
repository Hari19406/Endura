import 'package:flutter/material.dart';
import 'dart:math' as math;

/// Route trace on a transparent background, auto-fitted to the available box
/// with the aspect ratio preserved.
///
/// Shared between the share-card poster templates (large, [padding] 24) and
/// the History tab's run thumbnails (64x64, [padding] 6). Points are the
/// `{lat, lng}` maps produced by `RunHistory.gpsPoints`.
class RouteTracePainter extends CustomPainter {
  final List<Map<String, double>> points;
  final Color color;
  final double strokeWidth;

  /// Inset kept clear on every side. The default matches the share card's
  /// original spacing so poster output is unchanged.
  final double padding;

  /// Soft black shadow under the line so it stays readable on bright photos.
  final bool dropShadow;

  /// Filled dot marking where the run started.
  final bool startDot;

  const RouteTracePainter({
    required this.points,
    this.color = Colors.white,
    this.strokeWidth = 3,
    this.padding = 24,
    this.dropShadow = false,
    this.startDot = false,
  });

  /// Real-world metres covered by one logical pixel when [points] are fitted
  /// into [size] with [padding] — used for map scale bars. Null when the
  /// route has no extent.
  static double? metersPerPixel(
    List<Map<String, double>> points,
    Size size, {
    double padding = 24,
  }) {
    if (points.length < 2) return null;
    final lats = points.map((p) => p['lat']!);
    final lngs = points.map((p) => p['lng']!);
    final latRange = lats.reduce(math.max) - lats.reduce(math.min);
    final lngRange = lngs.reduce(math.max) - lngs.reduce(math.min);
    if (latRange == 0 || lngRange == 0) return null;
    final scale = math.min(
      (size.width - padding * 2) / lngRange,
      (size.height - padding * 2) / latRange,
    );
    if (scale <= 0) return null;
    // The trace scales both axes by the same factor, so a pixel spans the
    // same number of degrees either way; read it on the latitude axis.
    return 111320 / scale;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;

    double minLat = points.first['lat']!;
    double maxLat = points.first['lat']!;
    double minLng = points.first['lng']!;
    double maxLng = points.first['lng']!;

    for (final p in points) {
      minLat = math.min(minLat, p['lat']!);
      maxLat = math.max(maxLat, p['lat']!);
      minLng = math.min(minLng, p['lng']!);
      maxLng = math.max(maxLng, p['lng']!);
    }

    final latRange = maxLat - minLat;
    final lngRange = maxLng - minLng;
    if (latRange == 0 || lngRange == 0) return;

    final drawWidth = size.width - padding * 2;
    final drawHeight = size.height - padding * 2;
    if (drawWidth <= 0 || drawHeight <= 0) return;

    final scaleX = drawWidth / lngRange;
    final scaleY = drawHeight / latRange;
    final scale = math.min(scaleX, scaleY);

    final offsetX = padding + (drawWidth - lngRange * scale) / 2;
    final offsetY = padding + (drawHeight - latRange * scale) / 2;

    Offset toOffset(Map<String, double> p) {
      final x = offsetX + (p['lng']! - minLng) * scale;
      final y = offsetY + (maxLat - p['lat']!) * scale;
      return Offset(x, y);
    }

    final path = Path();
    path.moveTo(toOffset(points.first).dx, toOffset(points.first).dy);
    for (int i = 1; i < points.length; i++) {
      final o = toOffset(points[i]);
      path.lineTo(o.dx, o.dy);
    }

    if (dropShadow) {
      final shadowPaint = Paint()
        ..color = Colors.black54
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      canvas.drawPath(path.shift(const Offset(0, 1)), shadowPaint);
    }

    final linePaint = Paint()
      ..color = color.withOpacity(0.95)
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, linePaint);

    if (startDot) {
      canvas.drawCircle(
        toOffset(points.first),
        strokeWidth * 0.9,
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(RouteTracePainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.padding != padding ||
      oldDelegate.dropShadow != dropShadow ||
      oldDelegate.startDot != startDot;
}
