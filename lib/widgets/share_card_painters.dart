/// Hand-drawn pieces for the share-card overlays that no font can provide:
/// a 7-segment LED readout (Console), a passport-style ink stamp (Postmark)
/// and a survey-plot dot grid (Blueprint). Everything paints on a
/// transparent canvas so the exported PNG keeps its alpha channel.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

// ── 7-segment LED ──────────────────────────────────────────────────────────

/// Lit segments per glyph, using the standard a–g naming:
/// a top, b top-right, c bottom-right, d bottom, e bottom-left, f top-left,
/// g middle.
const Map<String, String> _segments = {
  '0': 'abcdef',
  '1': 'bc',
  '2': 'abged',
  '3': 'abgcd',
  '4': 'fgbc',
  '5': 'afgcd',
  '6': 'afgedc',
  '7': 'abc',
  '8': 'abcdefg',
  '9': 'abcdfg',
  '-': 'g',
};

/// Renders [text] (digits, `:`, `.`, `-`) as a slanted 7-segment display.
/// Unlit segments are drawn faintly behind every digit, like a real panel.
class SevenSegmentText extends StatelessWidget {
  final String text;
  final double height;
  final Color color;

  const SevenSegmentText(
    this.text, {
    super.key,
    required this.height,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final painter = _SevenSegmentPainter(
      text: text,
      height: height,
      color: color,
    );
    return CustomPaint(size: painter.measure(), painter: painter);
  }
}

class _SevenSegmentPainter extends CustomPainter {
  final String text;
  final double height;
  final Color color;

  _SevenSegmentPainter({
    required this.text,
    required this.height,
    required this.color,
  });

  double get _digitW => height * 0.52;
  double get _thick => height * 0.12;
  double get _space => height * 0.12;
  double get _narrowW => height * 0.2;
  double get _slant => 0.1; // italic lean: top shifts right by 10% of height.

  bool _isNarrow(String ch) => ch == ':' || ch == '.';

  Size measure() {
    var w = 0.0;
    for (var i = 0; i < text.length; i++) {
      w += _isNarrow(text[i]) ? _narrowW : _digitW;
      if (i < text.length - 1) w += _space;
    }
    return Size(w + height * _slant, height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final lit = Path();
    final unlit = Path();

    var x = 0.0;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == ':') {
        final r = _thick * 0.6;
        final cx = x + _narrowW / 2;
        lit.addPath(_dot(cx, height * 0.3, r), Offset.zero);
        lit.addPath(_dot(cx, height * 0.7, r), Offset.zero);
        x += _narrowW + _space;
        continue;
      }
      if (ch == '.') {
        lit.addPath(
          _dot(x + _narrowW / 2, height - _thick * 0.6, _thick * 0.6),
          Offset.zero,
        );
        x += _narrowW + _space;
        continue;
      }
      final on = _segments[ch] ?? '';
      for (final seg in 'abcdefg'.split('')) {
        (on.contains(seg) ? lit : unlit).addPath(_segment(seg, x), Offset.zero);
      }
      x += _digitW + _space;
    }

    // Ghost segments.
    canvas.drawPath(unlit, Paint()..color = color.withValues(alpha: 0.13));
    // Dark under-shadow keeps the readout legible on bright photos.
    canvas.drawPath(
      lit.shift(const Offset(0, 1)),
      Paint()
        ..color = Colors.black54
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, height * 0.05),
    );
    // Wide soft glow, tight glow, then the solid segment.
    canvas.drawPath(
      lit,
      Paint()
        ..color = color.withValues(alpha: 0.45)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, height * 0.14),
    );
    canvas.drawPath(
      lit,
      Paint()
        ..color = color.withValues(alpha: 0.8)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, height * 0.04),
    );
    canvas.drawPath(lit, Paint()..color = color);
  }

  /// Applies the italic lean: points higher up shift further right.
  Offset _p(double x, double y) => Offset(x + (height - y) * _slant, y);

  Path _dot(double cx, double cy, double r) {
    final c = _p(cx, cy);
    return Path()
      ..addRect(Rect.fromCenter(center: c, width: r * 2, height: r * 2));
  }

  Path _segment(String seg, double x0) {
    final t = _thick;
    final gap = t * 0.18;
    final w = _digitW;
    final h = height;
    switch (seg) {
      case 'a':
        return _hSeg(x0 + t / 2 + gap, x0 + w - t / 2 - gap, t / 2);
      case 'g':
        return _hSeg(x0 + t / 2 + gap, x0 + w - t / 2 - gap, h / 2);
      case 'd':
        return _hSeg(x0 + t / 2 + gap, x0 + w - t / 2 - gap, h - t / 2);
      case 'f':
        return _vSeg(x0 + t / 2, t / 2 + gap, h / 2 - gap);
      case 'b':
        return _vSeg(x0 + w - t / 2, t / 2 + gap, h / 2 - gap);
      case 'e':
        return _vSeg(x0 + t / 2, h / 2 + gap, h - t / 2 - gap);
      case 'c':
      default:
        return _vSeg(x0 + w - t / 2, h / 2 + gap, h - t / 2 - gap);
    }
  }

  /// Horizontal hexagon segment centred on [y] from [x0] to [x1].
  Path _hSeg(double x0, double x1, double y) {
    final t = _thick / 2;
    return Path()
      ..moveTo(_p(x0, y).dx, _p(x0, y).dy)
      ..lineTo(_p(x0 + t, y - t).dx, _p(x0 + t, y - t).dy)
      ..lineTo(_p(x1 - t, y - t).dx, _p(x1 - t, y - t).dy)
      ..lineTo(_p(x1, y).dx, _p(x1, y).dy)
      ..lineTo(_p(x1 - t, y + t).dx, _p(x1 - t, y + t).dy)
      ..lineTo(_p(x0 + t, y + t).dx, _p(x0 + t, y + t).dy)
      ..close();
  }

  /// Vertical hexagon segment centred on [x] from [y0] to [y1].
  Path _vSeg(double x, double y0, double y1) {
    final t = _thick / 2;
    return Path()
      ..moveTo(_p(x, y0).dx, _p(x, y0).dy)
      ..lineTo(_p(x + t, y0 + t).dx, _p(x + t, y0 + t).dy)
      ..lineTo(_p(x + t, y1 - t).dx, _p(x + t, y1 - t).dy)
      ..lineTo(_p(x, y1).dx, _p(x, y1).dy)
      ..lineTo(_p(x - t, y1 - t).dx, _p(x - t, y1 - t).dy)
      ..lineTo(_p(x - t, y0 + t).dx, _p(x - t, y0 + t).dy)
      ..close();
  }

  @override
  bool shouldRepaint(_SevenSegmentPainter old) =>
      old.text != text || old.height != height || old.color != color;
}

// ── Postmark ───────────────────────────────────────────────────────────────

/// A rotated passport-style ink stamp with wavy cancellation lines, painted
/// in a 330×200 design box and scaled to the widget's size.
class PostmarkPainter extends CustomPainter {
  /// Text running around the ring, e.g. `ENDURA · VELLORE · EASY RUN ·`.
  final String ringText;
  final String time;
  final String distance;
  final String date;
  final String detail;
  final Color color;

  /// Base style (font family) for every piece of stamp text.
  final TextStyle textStyle;

  PostmarkPainter({
    required this.ringText,
    required this.time,
    required this.distance,
    required this.date,
    required this.detail,
    required this.color,
    required this.textStyle,
  });

  static const Size designSize = Size(330, 200);
  static const Offset _center = Offset(100, 100);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / designSize.width;
    canvas.save();
    canvas.scale(scale);
    canvas.translate(165, 100);
    canvas.rotate(-9 * math.pi / 180);
    canvas.translate(-165, -100);

    // Two passes: a soft dark shadow for legibility, then the ink itself.
    for (final shadow in [true, false]) {
      final ink = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..color = shadow ? Colors.black45 : color.withValues(alpha: 0.95);
      if (shadow) {
        ink.maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
        canvas.save();
        canvas.translate(0, 1);
      }

      canvas.drawCircle(_center, 92, ink..strokeWidth = 4);
      canvas.drawCircle(_center, 84, ink..strokeWidth = 1.6);
      canvas.drawCircle(_center, 58, ink..strokeWidth = 1.6);
      canvas.drawLine(const Offset(44, 78), const Offset(156, 78), ink);
      canvas.drawLine(const Offset(44, 124), const Offset(156, 124), ink);

      ink.strokeWidth = 3.2;
      for (var k = 0; k < 5; k++) {
        final y = 70.0 + k * 15;
        final wave = Path()..moveTo(196, y);
        for (var hump = 0; hump < 5; hump++) {
          final x = 196.0 + hump * 24;
          wave.quadraticBezierTo(x + 12, y + (hump.isEven ? -7 : 7), x + 24, y);
        }
        canvas.drawPath(wave, ink);
      }

      if (shadow) canvas.restore();
    }

    _paintRingText(canvas);
    _paintCentered(canvas, time, 72, 10, FontWeight.w500, 2);
    _paintCentered(
      canvas,
      distance,
      112,
      distance.length > 4 ? 30 : 34,
      FontWeight.w700,
      0,
    );
    _paintCentered(canvas, date, 140, 11, FontWeight.w700, 2.2);
    _paintCentered(canvas, detail, 154, 9, FontWeight.w500, 2.5);

    canvas.restore();
  }

  TextStyle _style(double size, FontWeight weight, double spacing) =>
      textStyle.copyWith(
        fontSize: size,
        fontWeight: weight,
        letterSpacing: spacing,
        color: color,
        shadows: const [
          Shadow(offset: Offset(0, 1), blurRadius: 3, color: Colors.black45),
        ],
      );

  /// Paints [text] centred on x=100 with its alphabetic baseline at [baseline].
  void _paintCentered(
    Canvas canvas,
    String text,
    double baseline,
    double size,
    FontWeight weight,
    double spacing,
  ) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: _style(size, weight, spacing)),
      textDirection: TextDirection.ltr,
    )..layout();
    final base = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    tp.paint(canvas, Offset(100 - tp.width / 2, baseline - base));
  }

  /// Lays the ring text clockwise along a radius-71 circle, starting just
  /// past 9 o'clock — glyphs sit on the circle and read outward.
  void _paintRingText(Canvas canvas) {
    const radius = 71.0;
    const circumference = 2 * math.pi * radius;
    final style = _style(13.5, FontWeight.w700, 0);
    const letterSpacing = 3.4;

    var s = circumference * 0.02;
    for (final ch in ringText.characters) {
      final tp = TextPainter(
        text: TextSpan(text: ch, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      final advance = tp.width + letterSpacing;
      if (s + advance > circumference) break;

      final theta = math.pi + (s + tp.width / 2) / radius;
      final base = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
      canvas.save();
      canvas.translate(
        _center.dx + radius * math.cos(theta),
        _center.dy + radius * math.sin(theta),
      );
      canvas.rotate(theta + math.pi / 2);
      tp.paint(canvas, Offset(-tp.width / 2, -base));
      canvas.restore();
      s += advance;
    }
  }

  // Rebuilt whenever the sheet re-renders (e.g. once Google Fonts finish
  // loading), so always repaint.
  @override
  bool shouldRepaint(PostmarkPainter oldDelegate) => true;
}

// ── Blueprint dot grid ─────────────────────────────────────────────────────

/// Evenly spaced dots, centred in the box, like engineering plot paper.
class DotGridPainter extends CustomPainter {
  final double spacing;
  final double radius;
  final Color color;

  const DotGridPainter({
    this.spacing = 16.5,
    this.radius = 1.2,
    this.color = const Color(0x8CFFFFFF),
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cols = (size.width / spacing).floor();
    final rows = (size.height / spacing).floor();
    final x0 = (size.width - (cols - 1) * spacing) / 2;
    final y0 = (size.height - (rows - 1) * spacing) / 2;
    final shadow = Paint()
      ..color = Colors.black38
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1);
    final dot = Paint()..color = color;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final o = Offset(x0 + c * spacing, y0 + r * spacing);
        canvas.drawCircle(o + const Offset(0, 0.5), radius + 0.4, shadow);
        canvas.drawCircle(o, radius, dot);
      }
    }
  }

  @override
  bool shouldRepaint(DotGridPainter old) =>
      old.spacing != spacing || old.radius != radius || old.color != color;
}

// ── Split Receipt paper ────────────────────────────────────────────────────

/// A receipt slip: solid paper with sawtooth (torn) top and bottom edges and
/// a soft drop shadow so it reads as a physical sticker on any photo.
class ReceiptPaperPainter extends CustomPainter {
  final Color paper;
  final double tooth;

  const ReceiptPaperPainter({
    this.paper = const Color(0xFFF4F1EA),
    this.tooth = 8.6,
  });

  Path _shape(Size size) {
    final path = Path()..moveTo(0, tooth / 2);
    // Top edge: teeth pointing up.
    var x = 0.0;
    while (x < size.width) {
      final mid = math.min(x + tooth / 2, size.width);
      final end = math.min(x + tooth, size.width);
      path
        ..lineTo(mid, 0)
        ..lineTo(end, tooth / 2);
      x = end;
    }
    path.lineTo(size.width, size.height - tooth / 2);
    // Bottom edge: teeth pointing down, walking back to the left.
    x = size.width;
    while (x > 0) {
      final mid = math.max(x - tooth / 2, 0.0);
      final end = math.max(x - tooth, 0.0);
      path
        ..lineTo(mid, size.height)
        ..lineTo(end, size.height - tooth / 2);
      x = end;
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final shape = _shape(size);
    canvas.drawPath(
      shape.shift(const Offset(0, 8)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.4)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
    canvas.drawPath(shape, Paint()..color = paper);
  }

  @override
  bool shouldRepaint(ReceiptPaperPainter old) =>
      old.paper != paper || old.tooth != tooth;
}

// ── Elevation profile ──────────────────────────────────────────────────────

/// Filled ridge line of an altitude series, with a dashed marker dropped
/// from the highest point. The profile spans the vertical band
/// [topFraction]…[bottomFraction] of the box (see [yFor]).
class ElevationProfilePainter extends CustomPainter {
  final List<double> samples;
  final Color color;

  const ElevationProfilePainter({required this.samples, required this.color});

  static const double topFraction = 0.12;
  static const double bottomFraction = 0.92;

  /// Minimum vertical span (m) so a flat run doesn't look mountainous.
  static const double minSpan = 20;

  static double yFor(double v, double lo, double span, double height) =>
      height *
      (bottomFraction - (v - lo) / span * (bottomFraction - topFraction));

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.length < 2) return;
    final lo = samples.reduce(math.min);
    final hi = samples.reduce(math.max);
    final span = math.max(hi - lo, minSpan);
    final n = samples.length;

    Offset at(int i) => Offset(
      i / (n - 1) * size.width,
      yFor(samples[i], lo, span, size.height),
    );

    final line = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < n; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }
    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.55), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      line.shift(const Offset(0, 1)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = Colors.black45
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawPath(line, stroke..color = color);

    // Dashed drop line from the peak.
    final peak = at(samples.indexOf(hi));
    final dash = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var y = peak.dy; y < size.height; y += 6) {
      canvas.drawLine(
        Offset(peak.dx, y),
        Offset(peak.dx, math.min(y + 3, size.height)),
        dash,
      );
    }
  }

  @override
  bool shouldRepaint(ElevationProfilePainter old) =>
      old.samples != samples || old.color != color;
}
