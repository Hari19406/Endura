/// Re-plan (Home → "Start your next plan") opens on the goal page, not the
/// race page, so any goal type can follow any other. The finished goal is
/// highlighted and the natural next one is tagged "SUGGESTED NEXT".
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:run_app/onboarding/next_goal.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _goalTitle = 'What are you\ntraining for?';
const _badge = 'SUGGESTED NEXT';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pump(WidgetTester tester, {required bool replan}) async {
  await tester.binding.setSurfaceSize(const Size(800, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: OnboardingScreen(shortenedMode: replan, onComplete: () {}),
    ),
  );
  await _settle(tester);
}

/// The goal-page row whose label is [label].
Finder _row(String label) => find
    .ancestor(of: find.text(label), matching: find.byType(AnimatedContainer))
    .first;

void main() {
  group('suggestedNextGoal', () {
    test('maps each finished plan to its natural next step', () {
      expect(suggestedNextGoal('intro'), GoalOption.first5k);
      expect(suggestedNextGoal('fitness'), GoalOption.generalFitness);
      expect(suggestedNextGoal('run_faster'), GoalOption.runFaster);
      for (final race in const ['5k', '10k', 'half_marathon', 'marathon']) {
        expect(suggestedNextGoal(race), GoalOption.upcomingRace, reason: race);
      }
      expect(suggestedNextGoal(null), isNull);
      expect(suggestedNextGoal('bogus'), isNull);
    });
  });

  testWidgets('first run: goal page, no suggestion', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester, replan: false);
    expect(find.text(_goalTitle), findsOneWidget);
    expect(find.text(_badge), findsNothing);
  });

  testWidgets('Intro graduate re-plans: goal page, Intro highlighted, first 5K '
      'suggested', (tester) async {
    SharedPreferences.setMockInitialValues({'goal_race': 'intro'});
    await _pump(tester, replan: true);

    expect(find.text(_goalTitle), findsOneWidget);
    expect(find.text('Tell us about\nyour race'), findsNothing);
    expect(find.text(_badge), findsOneWidget);
    expect(
      find.descendant(
        of: _row('Train for your first 5K'),
        matching: find.text(_badge),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _row('Intro to running'),
        matching: find.byIcon(PhosphorIconsRegular.check),
      ),
      findsOneWidget,
    );
  });

  testWidgets('General fitness re-plans into another fitness block', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'goal_race': 'fitness'});
    await _pump(tester, replan: true);

    expect(
      find.descendant(of: _row('General fitness'), matching: find.text(_badge)),
      findsOneWidget,
    );
    await tester.tap(find.text('General fitness').last);
    await _settle(tester);

    var guard = 0;
    while (find.text('How long do you\nwant to train?').evaluate().isEmpty &&
        guard++ < 12) {
      // These prefs hold no saved long-run day (a real re-plan always has
      // one), so pick Saturday when asked.
      for (final pick in const [
        'Regular runner',
        '20–35 km/week',
        'Saturday',
      ]) {
        if (find.text(pick).evaluate().isNotEmpty) {
          await tester.tap(find.text(pick));
          await tester.pump();
        }
      }
      expect(find.text('Tell us about\nyour race'), findsNothing);
      await tester.tap(find.text('Continue'));
      await _settle(tester);
    }
    expect(find.text('How long do you\nwant to train?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a racer re-plans: Upcoming race suggested, last distance '
      'pre-selected, date blank', (tester) async {
    SharedPreferences.setMockInitialValues({'goal_race': 'half_marathon'});
    await _pump(tester, replan: true);

    expect(
      find.descendant(of: _row('Upcoming race'), matching: find.text(_badge)),
      findsOneWidget,
    );
    await tester.tap(find.text('Upcoming race'));
    await _settle(tester);

    expect(find.text('Tell us about\nyour race'), findsOneWidget);
    // Half is pre-selected, so the date field is live but empty.
    expect(
      find.descendant(
        of: find.byType(OPageRaceDetails),
        matching: find.text('Pick a date'),
      ),
      findsOneWidget,
    );
    // Back on the race page returns to the goal page, not out of the flow.
    await tester.tap(find.byIcon(PhosphorIconsRegular.caretLeft));
    await _settle(tester);
    expect(find.text(_goalTitle), findsOneWidget);
  });
}
