/// Every share template lays out without overflow — including the barcode
/// (scaled to card width) and the brand footer — at the fixed 360x640 card
/// size and when the preview is shrunk into a small viewport.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/services/share_context_loader.dart';
import 'package:run_app/widgets/run_share_card.dart';

final _data = ShareRunData(
  distanceKm: 42.19,
  averagePace: '5:12',
  durationSeconds: 3 * 3600 + 42 * 60 + 10,
  date: DateTime(2026, 9, 20),
  workoutType: 'long',
  gpsPoints: const [
    {'lat': 18.52, 'lng': 73.85},
    {'lat': 18.53, 'lng': 73.86},
  ],
  useMiles: true,
  elevationGainM: 214,
  // Marathon-length splits exercise the receipt's 5-split grouping.
  splits: [
    for (var i = 0; i < 42; i++) ShareSplit(distanceKm: 1, seconds: 300 + i),
    ShareSplit(distanceKm: 0.19, seconds: 58),
  ],
  elevationProfileM: [for (var i = 0; i < 400; i++) 880 + (i % 37) * 1.5],
  rpe: 9,
  isPersonalBest: true,
  calories: 2890,
  avgHeartRate: 158,
);

/// Plan context so Plan Progress renders its plan (not running-log) layout.
const _context = ShareRunContext(
  plan: SharePlanProgress(
    week: 12,
    totalWeeks: 24,
    phase: TrainingPhase.build,
    daysToRace: 101,
    raceLabel: 'HALF MARATHON',
    isCutbackWeek: false,
  ),
  runNumber: 57,
  runNumberThisYear: 57,
);

void main() {
  Future<void> pumpStats(WidgetTester tester, ShareRunData data) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: FittedBox(
              child: RunShareCard(
                data: data,
                template: ShareCardTemplate.verticalStats,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  testWidgets('verticalStats shows all six metrics when the run has them', (
    tester,
  ) async {
    await pumpStats(tester, _data);
    for (final label in [
      'DISTANCE',
      'TIME',
      'PACE',
      'ELEV GAIN',
      'CALORIES',
      'AVG HR',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('158 bpm'), findsOneWidget);
  });

  testWidgets('verticalStats leaves out metrics the run does not have', (
    tester,
  ) async {
    await pumpStats(
      tester,
      ShareRunData(
        distanceKm: 5,
        averagePace: '5:00',
        durationSeconds: 1500,
        date: DateTime(2026, 11, 21),
        workoutType: 'easy',
        gpsPoints: const [],
        useMiles: false,
        calories: 380,
      ),
    );
    expect(find.text('CALORIES'), findsOneWidget);
    expect(find.text('ELEV GAIN'), findsNothing);
    expect(find.text('AVG HR'), findsNothing);
  });

  testWidgets('splitReceipt renders a run with no recorded splits', (
    tester,
  ) async {
    final shortRun = ShareRunData(
      distanceKm: 0.1,
      averagePace: '11:06',
      durationSeconds: 68,
      date: DateTime(2026, 9, 11, 12, 58),
      workoutType: 'easy',
      gpsPoints: const [],
      useMiles: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: FittedBox(
              child: RunShareCard(
                data: shortRun,
                template: ShareCardTemplate.splitReceipt,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    // No split block — just the totals.
    expect(find.text('SPLIT'), findsNothing);
    expect(find.text('TOTAL'), findsOneWidget);
    expect(find.text('AVG PACE'), findsOneWidget);
  });

  for (final t in ShareCardTemplate.values) {
    testWidgets('${t.name} lays out without overflow in a small viewport', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: FittedBox(
                child: RunShareCard(
                  data: _data,
                  template: t,
                  runContext: _context,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  }

  group('Split Strips / Split Columns', () {
    ShareRunData run(
      List<int> secs, {
      double partialKm = 0,
      int partialSec = 0,
    }) {
      final km = secs.length + partialKm;
      final total = secs.fold(0, (a, s) => a + s) + partialSec;
      return ShareRunData(
        distanceKm: km,
        averagePace: '5:00',
        durationSeconds: total,
        date: DateTime(2026, 11, 2, 6, 10),
        workoutType: 'free',
        gpsPoints: const [],
        useMiles: false,
        splits: [
          for (final s in secs) ShareSplit(distanceKm: 1, seconds: s),
          if (partialKm > 0)
            ShareSplit(distanceKm: partialKm, seconds: partialSec),
        ],
      );
    }

    Future<void> pump(
      WidgetTester tester,
      ShareRunData data,
      ShareCardTemplate template,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RunShareCard(data: data, template: template),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    testWidgets('strips: one row per km plus the partial, km title', (
      tester,
    ) async {
      await pump(
        tester,
        run([305, 290, 282, 279, 318, 303], partialKm: 0.1, partialSec: 33),
        ShareCardTemplate.splitStrips,
      );
      expect(find.text('KM Splits'), findsOneWidget);
      for (final k in ['1', '2', '3', '4', '5', '6', '0.1']) {
        expect(find.text(k), findsOneWidget);
      }
      expect(find.text('4:39'), findsOneWidget); // km 4, the fastest
    });

    testWidgets('strips: only the first of tied fastest kms is highlighted', (
      tester,
    ) async {
      await pump(
        tester,
        run([300, 280, 290, 280]),
        ShareCardTemplate.splitStrips,
      );
      expect(find.byKey(const Key('split-strips-fastest')), findsOneWidget);
      final fastPace = tester
          .widgetList<Text>(find.text('4:40'))
          .map((t) => t.style?.color)
          .toList();
      // km 2 is accent, km 4 (same pace) stays white.
      expect(fastPace.first, const Color(0xFFFFB300));
      expect(fastPace.last, Colors.white);
    });

    testWidgets('strips: a marathon stays in one column', (tester) async {
      await pump(
        tester,
        run(
          [for (var i = 0; i < 42; i++) 300 + i % 9],
          partialKm: 0.2,
          partialSec: 60,
        ),
        ShareCardTemplate.splitStrips,
      );
      expect(find.text('1'), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      expect(find.text('0.2'), findsOneWidget);
    });

    testWidgets('strips: past 50 splits rows merge into 5 km blocks', (
      tester,
    ) async {
      await pump(
        tester,
        run([for (var i = 0; i < 60; i++) 330 + i % 7]),
        ShareCardTemplate.splitStrips,
      );
      expect(find.text('1–5'), findsOneWidget);
      expect(find.text('56–60'), findsOneWidget);
      expect(find.text('1'), findsNothing);
    });

    testWidgets('columns: short run labels each column, no legend', (
      tester,
    ) async {
      await pump(
        tester,
        run([301, 298, 296, 299, 291]),
        ShareCardTemplate.splitColumns,
      );
      expect(find.text('AVG PACE'), findsOneWidget);
      expect(find.byKey(const Key('split-columns-avg')), findsOneWidget);
      expect(find.text('4:51'), findsOneWidget);
      expect(find.textContaining('FASTEST'), findsNothing);
    });

    testWidgets('columns: long run swaps column labels for a legend', (
      tester,
    ) async {
      await pump(
        tester,
        run([for (var i = 0; i < 21; i++) 320 - (i == 6 ? 15 : 0) + i % 3]),
        ShareCardTemplate.splitColumns,
      );
      expect(find.text('FASTEST · KM 7'), findsOneWidget);
      expect(find.textContaining('SLOWEST · KM'), findsOneWidget);
    });
  });

  testWidgets('the exported card ignores the phone text size', (tester) async {
    Future<Size> sizeAt(double scale) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (c, w) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: w!,
          ),
          home: Center(
            child: RunShareCard(
              data: _data,
              template: ShareCardTemplate.bigNumber,
            ),
          ),
        ),
      );
      return tester.getSize(find.text('ENDURA').first);
    }

    expect(await sizeAt(2), await sizeAt(1));
  });
}
