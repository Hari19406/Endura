/// Regression: the Trends "Show trend for" sheet overflowed at the bottom on
/// a phone (default 9/16-height sheet cap, non-scrolling column) and clipped
/// Best Effort. The sheet must fit or scroll on short screens, respect the
/// bottom inset, and keep every metric reachable.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/best_efforts_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/trend_analytics.dart';
import 'package:run_app/widgets/trends_card.dart';

final _now = DateTime(2026, 10, 11, 12);

final _runs = [
  TrendRun(
    date: DateTime(2026, 10, 6),
    distanceKm: 10,
    movingTimeSeconds: 3000,
    elevationGain: 50,
  ),
];

Future<void> _pump(
  WidgetTester t, {
  required Size size,
  required AppColors colors,
  required Brightness brightness,
  double bottomInset = 0,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.view.padding = FakeViewPadding(bottom: bottomInset, top: 24);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPadding);
  await t.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness, extensions: [colors]),
      home: Scaffold(
        body: SingleChildScrollView(
          child: TrendsCard(
            runs: _runs,
            now: _now,
            useMiles: false,
            loadBestEfforts: (_) async => const [],
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  for (final (name, colors, brightness) in [
    ('dark', AppColors.dark, Brightness.dark),
    ('light', AppColors.light, Brightness.light),
  ]) {
    for (final (label, size, inset) in [
      ('320×480 small phone', const Size(320, 480), 0.0),
      ('360×640 with gesture bar', const Size(360, 640), 34.0),
      ('375×667', const Size(375, 667), 0.0),
    ]) {
      testWidgets('$name $label: sheet opens without overflow and every '
          'metric is reachable', (t) async {
        await _pump(
          t,
          size: size,
          colors: colors,
          brightness: brightness,
          bottomInset: inset,
        );
        await t.tap(find.byKey(const Key('trends-metric-button')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('Show trend for'), findsOneWidget);

        // Every metric is in the sheet (built, scrollable into view).
        for (final m in TrendMetric.values) {
          expect(find.byKey(Key('trends-metric-${m.name}')), findsOneWidget);
        }

        // The last metric can be scrolled fully into view above the
        // bottom inset and selected.
        final bestEffort = find.byKey(const Key('trends-metric-bestEffort'));
        await t.scrollUntilVisible(
          bestEffort,
          60,
          scrollable: find.descendant(
            of: find.byKey(const Key('trends-metric-sheet')),
            matching: find.byType(Scrollable),
          ),
        );
        await t.pumpAndSettle();
        final rect = t.getRect(bestEffort);
        expect(rect.bottom, lessThanOrEqualTo(size.height - inset + 0.5));
        await t.tap(bestEffort);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);

        // Selection behaviour unchanged: Best Effort and its distances show.
        expect(find.text('Show trend for'), findsNothing);
        expect(find.text('Best Effort'), findsOneWidget);
        for (final d in DistanceCategory.values) {
          expect(
            find.byKey(Key('trends-be-category-${d.name}')),
            findsOneWidget,
          );
        }
      });
    }
  }
}
