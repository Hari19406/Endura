/// Race vs first-timer vs General-fitness copy for the Home header countdown
/// and Max's post-run race-proximity lines. Racers must keep the original copy
/// exactly; first-timers (no real race) read "your first 5K"; General fitness
/// shows no countdown at all.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart'
    show WorkoutIntent;
import 'package:run_app/services/coach_message_builder.dart';
import 'package:run_app/utils/plan_goal_copy.dart';

void main() {
  group('planGoalKindFor', () {
    test('a listed or manual race is a race', () {
      expect(
        planGoalKindFor(
          goalRace: '10k',
          isFirstTimeRunner: false,
          hasRaceId: true,
        ),
        PlanGoalKind.race,
      );
      // Manually entered race: no race_id, but not a first-timer.
      expect(
        planGoalKindFor(
          goalRace: '10k',
          isFirstTimeRunner: false,
          hasRaceId: false,
        ),
        PlanGoalKind.race,
      );
    });

    test('a first-timer needs the flag AND no race_id', () {
      expect(
        planGoalKindFor(
          goalRace: '5k',
          isFirstTimeRunner: true,
          hasRaceId: false,
        ),
        PlanGoalKind.firstTimer,
      );
      expect(
        planGoalKindFor(
          goalRace: '5k',
          isFirstTimeRunner: true,
          hasRaceId: true,
        ),
        PlanGoalKind.race,
      );
    });

    test('fitness is fitness regardless of the other flags', () {
      expect(
        planGoalKindFor(
          goalRace: 'fitness',
          isFirstTimeRunner: true,
          hasRaceId: false,
        ),
        PlanGoalKind.fitness,
      );
    });
  });

  group('goalCountdownText', () {
    String? racer(int d) => goalCountdownText(
      kind: PlanGoalKind.race,
      daysToGo: d,
      goalLabel: '5K',
    );
    String? firstTimer(int d) => goalCountdownText(
      kind: PlanGoalKind.firstTimer,
      daysToGo: d,
      goalLabel: '5K',
    );

    test('racer copy is unchanged for 0 / 1 / N days', () {
      expect(racer(0), 'Race day — 5K!');
      expect(racer(1), '1 day to 5K');
      expect(racer(84), '84 days to 5K');
    });

    test('first-timer copy names their first race for 0 / 1 / N days', () {
      expect(firstTimer(0), "Today's the day: your first 5K!");
      expect(firstTimer(1), '1 day to your first 5K');
      expect(firstTimer(84), '84 days to your first 5K');
    });

    test('fitness and past dates show no countdown', () {
      expect(
        goalCountdownText(
          kind: PlanGoalKind.fitness,
          daysToGo: 10,
          goalLabel: 'General fitness',
        ),
        isNull,
      );
      expect(racer(-1), isNull);
      expect(firstTimer(-3), isNull);
    });
  });

  group('calendarDaysUntil', () {
    test('counts calendar days, not 24-hour blocks', () {
      final race = DateTime(2026, 10, 18);
      // Evening before a midnight race date: still 1 day, not 0.
      expect(calendarDaysUntil(race, DateTime(2026, 10, 17, 21, 30)), 1);
      // On the day itself (after midnight): 0.
      expect(calendarDaysUntil(race, DateTime(2026, 10, 18, 7)), 0);
      expect(calendarDaysUntil(race, DateTime(2026, 10, 19, 7)), -1);
      expect(calendarDaysUntil(race, DateTime(2026, 7, 26, 12)), 84);
    });
  });

  group('homeHeaderSubtitle', () {
    final now = DateTime(2026, 10, 17, 9);
    String sub(PlanGoalKind kind, DateTime? date, [String label = '5K']) =>
        homeHeaderSubtitle(
          dateLabel: 'Saturday, Oct 17',
          now: now,
          goalDate: date,
          kind: kind,
          goalLabel: label,
        );

    test('date • countdown for racers and first-timers', () {
      expect(
        sub(PlanGoalKind.race, DateTime(2026, 10, 18)),
        'Saturday, Oct 17 • 1 day to 5K',
      );
      expect(
        sub(PlanGoalKind.firstTimer, DateTime(2026, 10, 17)),
        "Saturday, Oct 17 • Today's the day: your first 5K!",
      );
    });

    test('date only for fitness, no date, or a past date', () {
      expect(
        sub(PlanGoalKind.fitness, DateTime(2026, 12, 1), 'General fitness'),
        'Saturday, Oct 17',
      );
      expect(sub(PlanGoalKind.race, null), 'Saturday, Oct 17');
      expect(sub(PlanGoalKind.race, DateTime(2026, 10, 1)), 'Saturday, Oct 17');
    });
  });

  test('goalDisplayLabel covers every goal key', () {
    expect(goalDisplayLabel('5k'), '5K');
    expect(goalDisplayLabel('10k'), '10K');
    expect(goalDisplayLabel('half_marathon'), 'Half Marathon');
    expect(goalDisplayLabel('marathon'), 'Marathon');
    expect(goalDisplayLabel('fitness'), 'General fitness');
  });

  group('post-run race-proximity copy', () {
    // runCount 4 → _pick index 1 (the line that carries the day count).
    String msg({
      required PlanGoalKind kind,
      required int days,
      String label = '5K',
    }) => CoachMessageBuilder().buildPostRunMessage(
      intent: WorkoutIntent.aerobicBase,
      rpe: 4,
      distanceKm: 5,
      totalRunsCompleted: 4,
      daysUntilRace: days,
      goalKind: kind,
      goalLabel: label,
    );

    test('racers keep the original wording', () {
      expect(msg(kind: PlanGoalKind.race, days: 5), startsWith('5 days out. '));
      expect(
        msg(kind: PlanGoalKind.race, days: 0),
        startsWith('Race day tomorrow. '),
      );
      expect(
        msg(kind: PlanGoalKind.race, days: 14),
        startsWith('14 days to race day — '),
      );
    });

    test('first-timers hear about their first race, not "race day"', () {
      expect(
        msg(kind: PlanGoalKind.firstTimer, days: 5),
        startsWith('5 days to your first 5K. '),
      );
      expect(
        msg(kind: PlanGoalKind.firstTimer, days: 0, label: 'Half Marathon'),
        startsWith('Your first Half Marathon is tomorrow. '),
      );
      expect(
        msg(kind: PlanGoalKind.firstTimer, days: 14),
        startsWith('14 days to your first 5K — '),
      );
      for (final d in [0, 1, 5, 14, 21]) {
        expect(
          msg(kind: PlanGoalKind.firstTimer, days: d).toLowerCase(),
          isNot(contains('race day')),
          reason: '$d days',
        );
      }
    });

    test('a fitness plan never gets race-proximity copy', () {
      for (final d in [0, 5, 14]) {
        final m = msg(kind: PlanGoalKind.fitness, days: d).toLowerCase();
        expect(m, isNot(contains('race')), reason: '$d days');
        expect(m, isNot(contains('days out')), reason: '$d days');
      }
    });
  });
}
