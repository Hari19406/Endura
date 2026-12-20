import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/widgets/run_stat_row.dart';

Widget _host(double width, List<RunStat> stats) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: width,
        child: RunStatRow(stats: stats),
      ),
    ),
  ),
);

List<double> _valueSizes(WidgetTester t) {
  final sizes = <double>[];
  for (final r in t.widgetList<RichText>(find.byType(RichText))) {
    r.text.visitChildren((span) {
      if (span is TextSpan) {
        final size = span.style?.fontSize ?? 0;
        if (size >= 16 && (span.text ?? '').isNotEmpty) sizes.add(size);
      }
      return true;
    });
  }
  return sizes;
}

void main() {
  const normal = [
    RunStat(label: 'TIME', value: '00:07'),
    RunStat(label: 'DISTANCE', value: '0.03', unit: 'km'),
    RunStat(label: 'PACE', value: '5:13', unit: '/km'),
  ];
  const target = [
    RunStat(label: 'TIME', value: '12:07'),
    RunStat(label: 'DISTANCE', value: '10.03', unit: '/10.0 km'),
    RunStat(label: 'PACE', value: '12:13', unit: '/km'),
  ];

  testWidgets('all three values share one font size', (t) async {
    // The test font (Ahem) is much wider than a real one, so use a wide host.
    await t.pumpWidget(_host(1500, normal));
    final sizes = _valueSizes(t);
    expect(sizes.length, 3);
    expect(sizes.toSet().length, 1);
    expect(sizes.first, 32);
  });

  testWidgets('a long value scales every column together', (t) async {
    await t.pumpWidget(_host(308, target));
    final sizes = _valueSizes(t);
    expect(sizes.length, 3);
    expect(sizes.toSet().length, 1);
    expect(sizes.first, lessThan(32));
    expect(sizes.first, greaterThanOrEqualTo(16));
  });

  testWidgets('columns are equal width with the labels left aligned', (
    t,
  ) async {
    await t.pumpWidget(_host(308, normal));
    final xs = [
      'TIME',
      'DISTANCE',
      'PACE',
    ].map((l) => t.getTopLeft(find.text(l)).dx).toList();
    expect((xs[1] - xs[0]), closeTo(xs[2] - xs[1], 0.5));
  });
}
