/// Plan overview audit fixes: summary card ("Week N of M"), legend, Manage
/// button in the app bar.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/race_plan.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/screens/plan_overview_screen.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

RacePlan _plan(DateTime createdAt) => RacePlan(
  goalRace: '10k',
  raceDate: createdAt.add(const Duration(days: 12 * 7)),
  createdAt: createdAt,
  startingWeeklyKm: 25,
  experienceLevel: 'intermediate',
  weeks: [
    for (var w = 1; w <= 12; w++)
      WeekTarget(
        week: w,
        targetKm: 25 + w.toDouble(),
        phase: w <= 4 ? TrainingPhase.base : TrainingPhase.build,
        qualityCount: 1,
        hasLongRun: true,
        longRunKm: 10,
        keySession: 'tempo',
      ),
  ],
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('summary card, legend and Manage button', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 900);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    // Created 15 days ago → week 3 of 12.
    final created = DateTime.now().subtract(const Duration(days: 15));
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          extensions: const [AppColors.dark],
        ),
        home: PlanOverviewScreen(
          racePlan: _plan(created),
          useMiles: false,
          trainingDayIndices: const [0, 2, 4, 6],
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const Key('plan-overview-summary')), findsOneWidget);
    expect(find.text('10K plan'), findsOneWidget);
    expect(find.textContaining('of 12'), findsOneWidget);
    expect(find.byKey(const Key('plan-overview-legend')), findsOneWidget);
    expect(find.text('Intervals'), findsOneWidget);
    expect(find.text('Missed'), findsOneWidget);
    final manage = find.byKey(const Key('plan-overview-manage'));
    expect(manage, findsOneWidget);
    expect(t.getSize(manage).height, greaterThanOrEqualTo(48));
  });
}
