/// Secondary text tokens stay readable: 4.5:1 on the page and card colours in
/// both themes (the faint grey used to be 2.9:1 dark / 1.8:1 light).
library;

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/theme/app_colors.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  for (final entry in {
    'dark': AppColors.dark,
    'light': AppColors.light,
  }.entries) {
    final c = entry.value;
    for (final bg in {
      'background': c.background,
      'surface': c.surface,
    }.entries) {
      test('${entry.key}: secondary text on ${bg.key}', () {
        expect(_contrast(c.textSecondary, bg.value), greaterThanOrEqualTo(4.5));
        expect(_contrast(c.textTertiary, bg.value), greaterThanOrEqualTo(4.5));
        expect(_contrast(c.textFaint, bg.value), greaterThanOrEqualTo(4.5));
      });
    }
  }
}
