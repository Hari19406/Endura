/// StatsPalette contrast, measured against the actual chart / card
/// backgrounds (WCAG 2.1 relative luminance). Graphical marks need ≥3:1
/// (1.4.11); the small Stats label text needs ≥4.5:1 (1.4.3).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/widgets/stats/stats_card.dart';

double _channel(double v) =>
    v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);

/// Composites a translucent [fg] over an opaque [bg].
Color _over(Color fg, Color bg) => Color.from(
  alpha: 1,
  red: fg.r * fg.a + bg.r * (1 - fg.a),
  green: fg.g * fg.a + bg.g * (1 - fg.a),
  blue: fg.b * fg.a + bg.b * (1 - fg.a),
);

double contrast(Color fg, Color bg) {
  final a = _luminance(_over(fg, bg));
  final b = _luminance(bg);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void main() {
  for (final (name, colors, brightness) in [
    ('light', AppColors.light, Brightness.light),
    ('dark', AppColors.dark, Brightness.dark),
  ]) {
    final p = StatsPalette.resolve(colors, brightness);

    group('$name mode', () {
      // Charts sit directly on the card surface.
      test('current bar / line ≥ 3:1 on the card', () {
        expect(contrast(p.chart, colors.surface), greaterThanOrEqualTo(3));
      });
      test('historical bars ≥ 3:1 on the card', () {
        expect(contrast(p.chartPast, colors.surface), greaterThanOrEqualTo(3));
      });
      test('HR line ≥ 3:1 on the card', () {
        expect(contrast(p.hr, colors.surface), greaterThanOrEqualTo(3));
      });
      test('labels / axes / captions ≥ 4.5:1 on the card', () {
        expect(contrast(p.label, colors.surface), greaterThanOrEqualTo(4.5));
      });
      // Record tiles use the page background colour.
      test('record dates ≥ 4.5:1 on record tiles', () {
        expect(contrast(p.label, colors.background), greaterThanOrEqualTo(4.5));
      });
    });
  }

  test('dark mode keeps the existing chart token unchanged', () {
    final p = StatsPalette.resolve(AppColors.dark, Brightness.dark);
    expect(p.chart, AppColors.dark.chartAccent);
    expect(p.label, AppColors.dark.textTertiary);
  });

  test('light mode uses the approved darker teal', () {
    final p = StatsPalette.resolve(AppColors.light, Brightness.light);
    expect(p.chart, const Color(0xFF00897B));
    // The shared light token is now a deeper teal that clears AA on white.
    expect(
      contrast(AppColors.light.chartAccent, AppColors.light.surface),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('historical bars stay visibly lighter than the current bar', () {
    for (final (colors, b) in [
      (AppColors.light, Brightness.light),
      (AppColors.dark, Brightness.dark),
    ]) {
      final p = StatsPalette.resolve(colors, b);
      final cur = contrast(p.chart, colors.surface);
      final past = contrast(p.chartPast, colors.surface);
      expect(cur - past, greaterThan(0.9), reason: '$b');
    }
  });
}
