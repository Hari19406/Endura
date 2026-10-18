/// Regression: a first-timer who finished a plan has a real (non-provisional)
/// VDOT in engine memory. Re-planning via Home → OnboardingScreen(shortenedMode)
/// used to re-apply their saved "how long can you run nonstop" answer, because
/// the capability branch of _computeVdot ran before the re-plan branch — the
/// earned vDOT 36 was reset to the old 30–34 estimate.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';
import 'package:run_app/onboarding/replan_vdot.dart';
import 'package:run_app/onboarding/run_capability.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

({int vdot, bool provisional}) _vdot(WidgetTester tester) =>
    (tester.state(find.byType(OnboardingScreen)) as dynamic).debugVdot
        as ({int vdot, bool provisional});

/// What a first-timer's prefs look like after finishing their first plan:
/// the capability answer and the wheel's placeholder time were saved by
/// onboarding (vdot_is_provisional true at the time), and engine memory has
/// since earned a real VDOT from their runs.
Map<String, Object> _formerFirstTimer({required bool memoryProvisional}) => {
  'is_first_time_runner': true,
  'run_capability': RunCapability.twentyTo40.key, // → vDOT 32
  'race_experience': 'just_starting',
  'race_goal': 'finish',
  'goal_race': '5k',
  'pace_distance': '5k',
  'pace_hours': 0,
  'pace_minutes': 30,
  'pace_seconds': 0,
  'vdot_score': 32,
  'vdot_is_provisional': true,
  'engine_memory_v2': jsonEncode({
    'vdotScore': memoryProvisional ? 32 : 36,
    'vdotIsProvisional': memoryProvisional,
  }),
};

Future<void> _pumpReplan(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(800, 2000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(home: OnboardingScreen(shortenedMode: true, onComplete: () {})),
  );
  await _settle(tester);
}

void main() {
  group('keepsEarnedVdot', () {
    test('a re-plan keeps a real VDOT until a new time is typed', () {
      expect(
        keepsEarnedVdot(
          replanning: true,
          storedVdotProvisional: false,
          newTimeEntered: false,
        ),
        isTrue,
      );
      expect(
        keepsEarnedVdot(
          replanning: true,
          storedVdotProvisional: false,
          newTimeEntered: true,
        ),
        isFalse,
      );
    });

    test('a provisional VDOT or a first onboarding is never kept', () {
      expect(
        keepsEarnedVdot(
          replanning: true,
          storedVdotProvisional: true,
          newTimeEntered: false,
        ),
        isFalse,
      );
      expect(
        keepsEarnedVdot(
          replanning: false,
          storedVdotProvisional: false,
          newTimeEntered: false,
        ),
        isFalse,
      );
    });
  });

  testWidgets('re-plan: an earned VDOT beats the saved run-capability answer', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(
      _formerFirstTimer(memoryProvisional: false),
    );
    await _pumpReplan(tester);

    final v = _vdot(tester);
    expect(v.vdot, 36);
    expect(v.provisional, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('re-plan: a still-provisional VDOT lets the capability answer '
      'seed the plan', (tester) async {
    SharedPreferences.setMockInitialValues(
      _formerFirstTimer(memoryProvisional: true),
    );
    await _pumpReplan(tester);

    final v = _vdot(tester);
    expect(v.vdot, RunCapability.twentyTo40.vdot);
    expect(v.provisional, isTrue);
  });

  testWidgets('re-plan: picking a real race makes it a race plan and keeps '
      'the earned VDOT', (tester) async {
    SharedPreferences.setMockInitialValues(
      _formerFirstTimer(memoryProvisional: false),
    );
    await _pumpReplan(tester);

    // Re-plan opens on the goal page: Upcoming race, then a real 10K.
    await tester.tap(find.text('Upcoming race'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), 'My First Real 10K');
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(OPageRaceDetails),
        matching: find.text('10K'),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Pick a date'));
    await _settle(tester);
    await tester.tap(find.text('OK'));
    await _settle(tester);
    await tester.tap(find.text('Continue'));
    await _settle(tester);

    // No longer a first-timer: the experience question is asked again
    // instead of being skipped by the stale first-timer flag.
    expect(find.text("What's your\n10K experience?"), findsOneWidget);
    final v = _vdot(tester);
    expect(v.vdot, 36);
    expect(v.provisional, isFalse);
    expect(tester.takeException(), isNull);
  });
}
