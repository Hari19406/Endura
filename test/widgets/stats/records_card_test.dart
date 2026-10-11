/// RecordsCard: Personal Records + Best Efforts merged — every metric from
/// both old cards is present, each opens the right leaderboard, units follow
/// the preference.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/pr_engine.dart';
import 'package:run_app/services/best_efforts_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/database_service.dart' show BestEffortRecord;
import 'package:run_app/widgets/stats/records_card.dart';

BestEffortRecord _be(DistanceCategory c, int s) => BestEffortRecord(
  id: 'be-${c.name}',
  runId: 'run-${c.name}',
  category: c,
  elapsedSeconds: s,
  recordedAt: DateTime(2026, 9, 14),
);

final _efforts = {
  DistanceCategory.m400: _be(DistanceCategory.m400, 81),
  DistanceCategory.k1: _be(DistanceCategory.k1, 232),
  DistanceCategory.mi1: _be(DistanceCategory.mi1, 384),
  DistanceCategory.k5: _be(DistanceCategory.k5, 1361),
  DistanceCategory.k10: _be(DistanceCategory.k10, 2878),
  DistanceCategory.half: _be(DistanceCategory.half, 6372),
};

final _runs = [
  Run(distanceKm: 24.1, durationSeconds: 24 * 330, date: DateTime(2026, 9, 21)),
  Run(distanceKm: 5, durationSeconds: 1290, date: DateTime(2026, 10, 2)),
];

Future<List<DistanceCategory>> _pump(
  WidgetTester t, {
  bool useMiles = false,
  double width = 375,
  VoidCallback? onSeeAll,
}) async {
  final taps = <DistanceCategory>[];
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 1400);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: const [AppColors.light]),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: RecordsCard(
            records: PREngine(
              _runs,
              bestEfforts: _efforts,
              useMiles: useMiles,
            ).calculate(),
            bestEfforts: _efforts,
            onCategoryTap: taps.add,
            onSeeAll: onSeeAll ?? () {},
            formatDate: (d) => '${d.day}/${d.month}',
          ),
        ),
      ),
    ),
  );
  return taps;
}

void main() {
  testWidgets('shows every record from both former cards', (t) async {
    await _pump(t);
    // Race distances (were in Personal Records; 5K/10K also in the preview).
    for (final v in ['22:41', '47:58', '1:46:12']) {
      expect(find.text(v), findsOneWidget, reason: v);
    }
    expect(find.text('MARATHON'), findsOneWidget);
    expect(find.text('Not run yet'), findsOneWidget);
    // Paces and dates.
    expect(find.text('4:32 /km'), findsOneWidget);
    expect(find.text('14/9'), findsNWidgets(3));
    // Whole-run records.
    expect(find.text('BEST AVG PACE'), findsOneWidget);
    expect(find.text('4:18'), findsOneWidget);
    expect(find.text('LONGEST RUN'), findsOneWidget);
    expect(find.text('24.1'), findsOneWidget);
    // Shorter Best Efforts (1K and 1 mi were in the old preview).
    for (final v in ['1:21', '3:52', '6:24']) {
      expect(find.text(v), findsOneWidget, reason: v);
    }
    // 3K has no effort yet.
    expect(
      find.descendant(
        of: find.byKey(const Key('records-shorter-k3')),
        matching: find.text('—'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('tiles open the matching leaderboard; See all opens it too', (
    t,
  ) async {
    var seeAll = 0;
    final taps = await _pump(t, onSeeAll: () => seeAll++);
    await t.tap(find.byKey(const Key('records-tile-k10')));
    await t.tap(find.byKey(const Key('records-tile-marathon')));
    await t.tap(find.byKey(const Key('records-shorter-mi1')));
    await t.tap(find.byKey(const Key('records-see-all')));
    expect(taps, [
      DistanceCategory.k10,
      DistanceCategory.marathon,
      DistanceCategory.mi1,
    ]);
    expect(seeAll, 1);
  });

  testWidgets('miles: paces read /mi and the longest run reads mi', (t) async {
    await _pump(t, useMiles: true);
    expect(find.text('7:18 /mi'), findsOneWidget); // 5K: 272.2 s/km
    expect(find.text('15.0'), findsOneWidget); // 24.1 km
    expect(find.text('mi'), findsOneWidget);
    expect(find.text('/mi'), findsOneWidget);
    // Times do not change with units.
    expect(find.text('22:41'), findsOneWidget);
  });

  testWidgets('touch targets: tiles and shorter chips are ≥ 48dp tall', (
    t,
  ) async {
    await _pump(t, width: 320);
    for (final k in [
      'records-tile-k5',
      'records-shorter-m400',
      'records-shorter-k3',
    ]) {
      expect(t.getSize(find.byKey(Key(k))).height, greaterThanOrEqualTo(48));
    }
    expect(
      t.getSize(find.byKey(const Key('records-see-all'))).height,
      greaterThanOrEqualTo(44),
    );
  });
}
