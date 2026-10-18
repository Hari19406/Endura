/// "Upcoming race" race-details page: the athlete enters distance, date and an
/// optional name (the race list and its guessed-date presets are gone).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';
import 'package:run_app/onboarding/plan_reveal_data.dart';
import 'package:run_app/onboarding/plan_reveal_page.dart';
import 'package:run_app/onboarding/race_details.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _onRaceDetails(String text) => find.descendant(
  of: find.byType(OPageRaceDetails),
  matching: find.text(text),
);

OnboardingAnswers _answers({
  String goal = 'half_marathon',
  String? raceName = 'Kashmir Half',
  bool isFirstTimer = false,
}) => OnboardingAnswers(
  goal: goal,
  raceName: raceName,
  raceDate: DateTime(2027, 3, 14),
  experienceRaw: 'regular',
  experienceBridged: 'intermediate',
  raceGoalRaw: 'finish',
  baselineWeeklyKm: 30,
  runsPerWeek: 4,
  selectedDays: const [0, 2, 4, 5],
  longRunDayIndex: 5,
  paceDistance: 'half',
  paceDistanceKm: 21.0975,
  currentTimeSec: 6600,
  startDate: DateTime(2026, 10, 19),
  planWeeks: 20,
  vdot: 44,
  vdotProvisional: false,
  isFirstTimer: isFirstTimer,
);

void main() {
  final today = DateTime(2026, 10, 18); // a Sunday

  group('date window', () {
    test('earliest date = the distance minimum (4/5/6/8 weeks)', () {
      expect(earliestRaceDate('5k', today), DateTime(2026, 11, 15));
      expect(earliestRaceDate('10k', today), DateTime(2026, 11, 22));
      expect(earliestRaceDate('half_marathon', today), DateTime(2026, 11, 29));
      expect(earliestRaceDate('marathon', today), DateTime(2026, 12, 13));
    });

    test('latest date = 20 weeks for every distance', () {
      expect(latestRaceDate(today), DateTime(2027, 3, 7));
      expect(kRaceMaxWeeks, 20);
    });

    test('window edges are inclusive; outside is rejected', () {
      final first = earliestRaceDate('marathon', today);
      final last = latestRaceDate(today);
      expect(raceDateInWindow('marathon', first, today), isTrue);
      expect(raceDateInWindow('marathon', last, today), isTrue);
      expect(
        raceDateInWindow(
          'marathon',
          first.subtract(const Duration(days: 1)),
          today,
        ),
        isFalse,
      );
      expect(
        raceDateInWindow('marathon', last.add(const Duration(days: 1)), today),
        isFalse,
      );
      // A 2-week race is never offered for any distance.
      for (final d in kRaceDistances) {
        expect(
          raceDateInWindow(d, today.add(const Duration(days: 14)), today),
          isFalse,
          reason: d,
        );
      }
    });

    test('weeks away and the plan summary line', () {
      final d = DateTime(2027, 2, 14);
      expect(weeksAway(d, today), 17);
      expect(
        raceDateSummary(d, today),
        "17 weeks away. We'll build a 17-week plan to get you there.",
      );
      expect(
        raceDateSummary(today.add(const Duration(days: 56)), today),
        "8 weeks away. We'll build an 8-week plan to get you there.",
      );
    });

    test('a distance change clears a date that is now too close', () {
      final fourWeeks = today.add(const Duration(days: 28));
      expect(dateClearedNotice('5k', fourWeeks, today), isNull);
      expect(
        dateClearedNotice('marathon', fourWeeks, today),
        'A marathon needs at least 8 weeks of training. Pick a later date.',
      );
      expect(dateClearedNotice('marathon', null, today), isNull);
    });
  });

  group('race name', () {
    test('default = month + distance', () {
      expect(
        defaultRaceName('half_marathon', DateTime(2027, 3, 14)),
        'March Half Marathon',
      );
      expect(defaultRaceName('10k', DateTime(2027, 6, 1)), 'June 10K');
      expect(
        defaultRaceName('marathon', DateTime(2026, 12, 6)),
        'December Marathon',
      );
      expect(defaultRaceName('5k', DateTime(2027, 5, 9)), 'May 5K');
    });

    test('typed name wins; blank or spaces fall back to the default', () {
      final d = DateTime(2027, 3, 14);
      expect(
        resolvedRaceName('  Kashmir Half ', 'half_marathon', d),
        'Kashmir Half',
      );
      expect(
        resolvedRaceName('   ', 'half_marathon', d),
        'March Half Marathon',
      );
      expect(resolvedRaceName(null, 'half_marathon', d), 'March Half Marathon');
    });
  });

  group('reveal Race row', () {
    test('a racer gets an editable Race row first', () {
      final rows = buildReceiptRows(_answers(), null, useMiles: false);
      expect(rows.first.label, 'Race');
      expect(rows.first.value, 'Half · 14 Mar · Kashmir Half');
      expect(rows.first.editTarget, PlanEditTarget.race);
    });

    test('first-timers and open goals have no race to edit', () {
      for (final a in [
        _answers(isFirstTimer: true),
        _answers(goal: 'fitness', raceName: null),
        _answers(goal: 'run_faster', raceName: null),
      ]) {
        final rows = buildReceiptRows(a, null, useMiles: false);
        expect(rows.any((r) => r.label == 'Race'), isFalse, reason: a.goal);
      }
    });
  });

  group('race edit follow-ups', () {
    PlanEditFollowUp? followUp({
      String raceGoal = 'finish',
      int? targetFinish,
      bool planStartNeedsConfirming = false,
    }) => planEditFollowUp(
      edited: PlanEditTarget.race,
      raceGoal: raceGoal,
      timeToBeatSec: null,
      targetFinishSec: targetFinish,
      needsTargetTime: raceGoal == 'pr' || raceGoal == 'target_time',
      longRunDayIndex: 5,
      daysNeedConfirming: false,
      planStartNeedsConfirming: planStartNeedsConfirming,
    );

    test('name-only edit goes straight back', () {
      expect(followUp(), isNull);
    });

    test('distance change with a target re-asks the target time', () {
      expect(
        followUp(raceGoal: 'target_time', targetFinish: null),
        PlanEditFollowUp.targetTime,
      );
    });

    test('a new date re-asks the plan start', () {
      expect(
        followUp(planStartNeedsConfirming: true),
        PlanEditFollowUp.planStart,
      );
    });
  });

  testWidgets('end to end: a 4-week 5K offers only "Start today", and the '
      'Race row edits the race and comes back', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: OnboardingScreen(onComplete: () {})),
    );
    await _settle(tester);

    await tester.tap(find.text('Upcoming race'));
    await _settle(tester);

    // Continue does nothing until distance and date are set.
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(find.text('Tell us about\nyour race'), findsOneWidget);

    await tester.tap(_onRaceDetails('5K'));
    await tester.pump();
    await tester.tap(_onRaceDetails('Pick a date'));
    await _settle(tester);
    await tester.tap(find.text('OK')); // default = earliest date (4 weeks)
    await _settle(tester);
    expect(
      _onRaceDetails(
        "4 weeks away. We'll build a 4-week plan to get you there.",
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Continue'));
    await _settle(tester);

    // Walk forward to the plan-start page.
    var guard = 0;
    while (find.text('When do you want\nto start?').evaluate().isEmpty &&
        guard++ < 12) {
      for (final pick in const [
        'Regular runner',
        'Just complete it',
        '20–35 km/week',
      ]) {
        if (find.text(pick).evaluate().isNotEmpty) {
          await tester.tap(find.text(pick));
          await tester.pump();
        }
      }
      await tester.tap(find.text('Continue'));
      await _settle(tester);
    }
    expect(find.text('When do you want\nto start?'), findsOneWidget);

    // Starting next Monday would leave < 4 weeks: not offered.
    expect(find.text('Start today'), findsOneWidget);
    expect(
      find.textContaining(RegExp(r'^Start (Mon|Tue|Wed|Thu|Fri|Sat|Sun)$')),
      findsNothing,
    );
    expect(find.text('4 wk'), findsOneWidget);

    await tester.tap(find.text('4 wk'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await _settle(tester);

    // Reveal: the Race row names the race by default.
    final now = DateTime.now();
    final race = earliestRaceDate('5k', DateTime(now.year, now.month, now.day));
    // (The reveal header and the typical-week legend also mention the race /
    // "Race"; the receipt row is the one reading "5K · <date> · <name>".)
    final row5k = find.textContaining(' · ${defaultRaceName('5k', race)}');
    expect(row5k, findsOneWidget);
    expect(find.textContaining(RegExp(r'^5K · ')), findsOneWidget);

    // Edit the race: switch to 10K. The 4-week date is too close for a 10K,
    // so it is cleared and picked again; the new date re-asks the start.
    await tester.tap(row5k);
    await _settle(tester);
    expect(find.text('Tell us about\nyour race'), findsOneWidget);
    await tester.tap(_onRaceDetails('10K'));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(OPageRaceDetails),
        matching: find.textContaining('needs at least 5 weeks'),
      ),
      findsOneWidget,
    );
    await tester.tap(_onRaceDetails('Pick a date'));
    await _settle(tester);
    await tester.tap(find.text('OK'));
    await _settle(tester);
    await tester.tap(find.text('Back to plan'));
    await _settle(tester);

    expect(find.text('When do you want\nto start?'), findsOneWidget);
    await tester.tap(find.text('5 wk'));
    await tester.pump();
    await tester.tap(find.text('Back to plan'));
    await _settle(tester);

    final race10k = earliestRaceDate(
      '10k',
      DateTime(now.year, now.month, now.day),
    );
    expect(
      find.textContaining(' · ${defaultRaceName('10k', race10k)}'),
      findsOneWidget,
    );
    expect(find.textContaining(RegExp(r'^10K · ')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
