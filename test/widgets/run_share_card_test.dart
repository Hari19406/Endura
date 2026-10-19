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
}
