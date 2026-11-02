/// Layout sweep for the redesigned You → Stats cards at the two target phone
/// widths, in dark and light: any RenderFlex overflow fails the test. Also
/// covers Weather collapsed-by-default, the Trends metric selector / tap
/// readout, and the Stats chart colours actually used on the bars.
library;

import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/pr_engine.dart';
import 'package:run_app/services/best_efforts_service.dart';
import 'package:run_app/services/weather_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/database_service.dart' show BestEffortRecord;
import 'package:run_app/utils/observed_performance.dart';
import 'package:run_app/utils/trend_analytics.dart';
import 'package:run_app/utils/weather_analytics.dart';
import 'package:run_app/widgets/observed_performance_card.dart';
import 'package:run_app/widgets/stats/records_card.dart';
import 'package:run_app/widgets/stats/stats_card.dart';
import 'package:run_app/widgets/stats/week_hero_card.dart';
import 'package:run_app/widgets/trends_card.dart';
import 'package:run_app/widgets/weather_performance_card.dart';

final _now = DateTime(2026, 10, 11, 12);

final _trendRuns = [
  for (var w = 0; w < 30; w++)
    TrendRun(
      date: _now.subtract(Duration(days: w * 6)),
      distanceKm: 8 + (w % 5) * 2.5,
      movingTimeSeconds: ((8 + (w % 5) * 2.5) * 330).round(),
      elevationGain: 60,
      avgHr: w % 4 == 0 ? null : 148,
    ),
];

List<WeatherRun> _wx(int n, double temp, int secs) => [
  for (var i = 0; i < n; i++)
    WeatherRun(
      tempC: temp,
      humidityPercent: 70,
      condition: i.isEven ? WeatherCondition.clear : WeatherCondition.rain,
      distanceKm: 10,
      movingTimeSeconds: secs,
      avgHr: 150,
    ),
];

BestEffortRecord _be(DistanceCategory c, int s) => BestEffortRecord(
  id: c.name,
  runId: c.name,
  category: c,
  elapsedSeconds: s,
  recordedAt: DateTime(2026, 9, 14),
);

final _efforts = {
  DistanceCategory.m400: _be(DistanceCategory.m400, 81),
  DistanceCategory.k1: _be(DistanceCategory.k1, 232),
  DistanceCategory.mi1: _be(DistanceCategory.mi1, 384),
  DistanceCategory.k3: _be(DistanceCategory.k3, 760),
  DistanceCategory.k5: _be(DistanceCategory.k5, 1361),
  DistanceCategory.k10: _be(DistanceCategory.k10, 2878),
  DistanceCategory.half: _be(DistanceCategory.half, 6372),
  DistanceCategory.marathon: _be(DistanceCategory.marathon, 13998),
};

Widget _screen({
  required AppColors colors,
  required Brightness brightness,
  required bool useMiles,
  Future<List<ObservedEffort>>? observed,
}) => MaterialApp(
  theme: ThemeData(brightness: brightness, extensions: [colors]),
  home: Scaffold(
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        WeekHeroCard(
          weekStart: DateTime(2026, 9, 28),
          dayKm: const [16.2, 0, 18.0, 15.1, 0, 0, 34.1],
          totalSeconds: 9 * 3600 + 59 * 60,
          runCount: 4,
          previousWeekKm: 28.3,
          isCurrentWeek: false,
          todayIndex: 6,
          useMiles: useMiles,
          onPreviousWeek: () {},
          onNextWeek: () {},
          onCurrentWeek: () {},
        ),
        const SizedBox(height: 12),
        TrendsCard(
          runs: _trendRuns,
          now: _now,
          useMiles: useMiles,
          loadBestEfforts: (_) async => const [],
        ),
        const SizedBox(height: 12),
        RecordsCard(
          records: PREngine(
            [
              Run(
                distanceKm: 42.4,
                durationSeconds: 14100,
                date: DateTime(2026, 9, 1),
              ),
            ],
            bestEfforts: _efforts,
            useMiles: useMiles,
          ).calculate(),
          bestEfforts: _efforts,
          onCategoryTap: (_) {},
          onSeeAll: () {},
          formatDate: (d) => '${d.day} Sep 2026',
        ),
        const SizedBox(height: 12),
        ObservedPerformanceCard(
          now: _now,
          loadEfforts: (_) =>
              observed ??
              Future.value([
                for (final c in ObservedPerformance.targets)
                  ObservedEffort(
                    category: c,
                    seconds: _efforts[c]!.elapsedSeconds,
                    date: DateTime(2026, 9, 14),
                  ),
              ]),
          bests: {
            for (final e in _efforts.entries) e.key: e.value.elapsedSeconds,
          },
          onRaceHistory: () {},
        ),
        const SizedBox(height: 12),
        WeatherPerformanceCard(
          runs: [..._wx(6, 22, 3300), ..._wx(6, 27, 3450)],
          useMiles: useMiles,
        ),
      ],
    ),
  ),
);

Future<void> _size(WidgetTester t, double width) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 4000);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

void main() {
  for (final width in [320.0, 375.0]) {
    for (final (name, colors, brightness) in [
      ('dark', AppColors.dark, Brightness.dark),
      ('light', AppColors.light, Brightness.light),
    ]) {
      for (final miles in [false, true]) {
        testWidgets(
          '${width.toInt()}dp $name ${miles ? 'mi' : 'km'}: no overflow, '
          'populated, weather expanded',
          (t) async {
            await _size(t, width);
            await t.pumpWidget(
              _screen(colors: colors, brightness: brightness, useMiles: miles),
            );
            await t.pumpAndSettle();
            await t.tap(find.byKey(const Key('weather-toggle')));
            await t.pumpAndSettle();
            await t.tap(find.byKey(const Key('weather-about')));
            await t.pumpAndSettle();
            expect(find.byKey(const Key('weather-chart-note')), findsOneWidget);
            expect(t.takeException(), isNull);
          },
        );
      }

      testWidgets('${width.toInt()}dp $name: loading Current Performance', (
        t,
      ) async {
        await _size(t, width);
        final pending = Completer<List<ObservedEffort>>();
        await t.pumpWidget(
          _screen(
            colors: colors,
            brightness: brightness,
            useMiles: false,
            observed: pending.future,
          ),
        );
        await t.pump();
        expect(find.byKey(const Key('observed-loading-k5')), findsOneWidget);
        expect(t.takeException(), isNull);
        pending.complete(const []);
        await t.pumpAndSettle();
      });
    }
  }

  testWidgets('Weather starts collapsed: summary only, analytics on tap', (
    t,
  ) async {
    await _size(t, 375);
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppColors.dark]),
        home: Scaffold(
          body: SingleChildScrollView(
            child: WeatherPerformanceCard(
              runs: [..._wx(6, 22, 3300), ..._wx(6, 27, 3450)],
              useMiles: false,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byKey(const Key('weather-heat-impact-text')), findsOneWidget);
    expect(find.byKey(const Key('weather-run-count')), findsOneWidget);
    expect(find.byType(LineChart), findsNothing);
    expect(find.byKey(const Key('weather-view-tempPace')), findsNothing);
    expect(find.byKey(const Key('weather-disclaimer')), findsNothing);

    await t.tap(find.byKey(const Key('weather-toggle')));
    await t.pumpAndSettle();
    expect(find.byType(LineChart), findsOneWidget);
    expect(find.byKey(const Key('weather-view-tempHr')), findsOneWidget);
    expect(find.byKey(const Key('weather-condition-rain')), findsOneWidget);

    await t.tap(find.byKey(const Key('weather-toggle')));
    await t.pumpAndSettle();
    expect(find.byType(LineChart), findsNothing);
  });

  group('Trends', () {
    Future<void> pumpTrends(WidgetTester t, Brightness b, AppColors c) async {
      await _size(t, 375);
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: b, extensions: [c]),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TrendsCard(
                runs: _trendRuns,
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

    testWidgets('one metric selector opens a sheet of all seven metrics', (
      t,
    ) async {
      await pumpTrends(t, Brightness.dark, AppColors.dark);
      expect(find.byKey(const Key('trends-metric-pace')), findsNothing);
      await t.tap(find.byKey(const Key('trends-metric-button')));
      await t.pumpAndSettle();
      for (final m in TrendMetric.values) {
        expect(find.byKey(Key('trends-metric-${m.name}')), findsOneWidget);
      }
      await t.tap(find.byKey(const Key('trends-metric-elevation')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('trends-metric-pace')), findsNothing);
      expect(find.text('Elevation'), findsOneWidget);
    });

    testWidgets('latest bucket is highlighted; tapping a bar reads it out', (
      t,
    ) async {
      await pumpTrends(t, Brightness.light, AppColors.light);
      List<Color> colors() => [
        for (final g
            in t.widget<BarChart>(find.byType(BarChart)).data.barGroups)
          g.barRods.single.color!,
      ];
      expect(colors().last, StatsPalette.lightChart);
      expect(
        colors().take(7).every((c) => c == StatsPalette.lightChartPast),
        isTrue,
      );
      final readout = t.widget<Text>(find.byKey(const Key('trends-readout')));
      expect(readout.data, startsWith('Week of 5 Oct'));

      // Tap the first of 8 bars.
      final chart = t.getRect(find.byType(BarChart));
      await t.tapAt(Offset(chart.left + chart.width / 16, chart.center.dy));
      await t.pumpAndSettle();
      expect(colors().first, StatsPalette.lightChart);
      expect(colors().last, StatsPalette.lightChartPast);
      expect(
        t.widget<Text>(find.byKey(const Key('trends-readout'))).data,
        startsWith('Week of 17 Aug'),
      );
    });

    testWidgets('totals get a dashed average line', (t) async {
      await pumpTrends(t, Brightness.dark, AppColors.dark);
      final lines = t
          .widget<BarChart>(find.byType(BarChart))
          .data
          .extraLinesData
          .horizontalLines;
      expect(lines, hasLength(1));
      expect(lines.single.dashArray, isNotNull);
    });

    testWidgets('range control segments fill the 44dp header row', (t) async {
      await pumpTrends(t, Brightness.dark, AppColors.dark);
      // The header row is 44 tall; each segment is ≥ 40 wide.
      for (final r in TrendRange.values) {
        final size = t.getSize(find.byKey(Key('trends-range-${r.label}')));
        expect(size.width, greaterThanOrEqualTo(40));
      }
      expect(
        t.getSize(find.byKey(const Key('trends-metric-button'))).height,
        greaterThanOrEqualTo(44),
      );
    });
  });

  // StatsCard doesn't clip, so an unclipped chip row painted chips that had
  // scrolled out of view across the card border and the screen.
  testWidgets('StatsChipRow clips chips to the card content', (t) async {
    t.view.physicalSize = const Size(360, 200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: StatsChipRow(
              chips: [
                for (var i = 0; i < 12; i++)
                  SizedBox(width: 80, height: 32, child: Text('chip $i')),
              ],
            ),
          ),
        ),
      ),
    );
    final scroll = t.widget<SingleChildScrollView>(
      find.descendant(
        of: find.byType(StatsChipRow),
        matching: find.byType(SingleChildScrollView),
      ),
    );
    expect(scroll.clipBehavior, isNot(Clip.none));
  });

  test('WeatherAnalytics fixture has a heat impact (sanity)', () {
    final r = WeatherAnalytics.analyze([
      ..._wx(6, 22, 3300),
      ..._wx(6, 27, 3450),
    ]);
    expect(r.heatImpact, isNotNull);
  });
}
