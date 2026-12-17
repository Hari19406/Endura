/// Run reminders: which days get one, what it says, and the on/off switch.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/config/workout_template_library.dart';
import 'package:run_app/engines/plan/materialized_plan.dart';
import 'package:run_app/models/training_phase.dart';
import 'package:run_app/services/run_reminder_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_reminder_notifier.dart';

final _monday = DateTime(2026, 11, 2);
const _seven = TimeOfDay(hour: 7, minute: 0);

/// Weeks of Tuesday tempo + Saturday long run, from [_monday].
MaterializedPlan _plan({
  int weeks = 4,
  DayCompletion? firstTuesday,
  DateTime? builtAt,
}) =>
    MaterializedPlan(
      planId: 'p',
      builtAt: builtAt ?? _monday,
      builtFromVdot: 45,
      inputsFingerprint: 'fp',
      ladderState: const {},
      weeks: [
        for (var w = 0; w < weeks; w++)
          MaterializedWeek(
            weekNumber: w + 1,
            phase: TrainingPhase.build,
            targetKm: 20,
            isCutback: false,
            isFrozen: false,
            days: [
              for (var d = 0; d < 7; d++)
                MaterializedDay(
                  weekday: d,
                  slot: d == 1 || d == 5
                      ? MaterializedSlot.quality1
                      : MaterializedSlot.rest,
                  intent: d == 1
                      ? WorkoutIntent.threshold
                      : d == 5
                      ? WorkoutIntent.endurance
                      : null,
                  completion: w == 0 && d == 1 ? firstTuesday : null,
                ),
            ],
          ),
      ],
    );

List<RunReminder> _plan14(
  MaterializedPlan plan, {
  DateTime? now,
  bool isPro = true,
  bool ranToday = false,
}) => planRunReminders(
  plan,
  now: now ?? DateTime(2026, 11, 2, 6),
  time: _seven,
  useMiles: false,
  isPro: isPro,
  ranToday: ranToday,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('planRunReminders', () {
    test('one per run day in two weeks, at the chosen time', () {
      final r = _plan14(_plan());
      expect(r.map((e) => e.at), [
        DateTime(2026, 11, 3, 7),
        DateTime(2026, 11, 7, 7),
        DateTime(2026, 11, 10, 7),
        DateTime(2026, 11, 14, 7),
      ]);
      expect(r.first.title, 'Today: Tempo run');
      expect(r[1].title, 'Today: Long run');
    });

    test('a finished day gets none', () {
      final r = _plan14(
        _plan(firstTuesday: DayCompletion(completedAt: _monday, actualKm: 5)),
      );
      expect(r.first.at, DateTime(2026, 11, 7, 7));
    });

    test("today's is dropped once its time passed or a run is logged", () {
      final tuesday = DateTime(2026, 11, 3, 8);
      expect(_plan14(_plan(), now: tuesday).first.at, DateTime(2026, 11, 7, 7));
      final early = DateTime(2026, 11, 3, 6);
      expect(
        _plan14(_plan(), now: early, ranToday: true).first.at,
        DateTime(2026, 11, 7, 7),
      );
    });

    test('locked weeks only say it is a run day', () {
      final r = _plan14(_plan(), now: DateTime(2026, 11, 16, 6), isPro: false);
      expect(r, isNotEmpty);
      expect(r.map((e) => e.title).toSet(), {"It's a run day"});
    });

    test('nothing after the plan ends', () {
      expect(_plan14(_plan(weeks: 1), now: DateTime(2026, 12, 1)), isEmpty);
    });
  });

  group('RunReminderService', () {
    late FakeReminderNotifier phone;
    late RunReminderService service;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      phone = FakeReminderNotifier();
      service = RunReminderService(notifier: phone);
    });

    test('off by default: a refresh schedules nothing', () async {
      await service.refresh(_plan());
      expect(await service.isEnabled(), isFalse);
      expect(phone.scheduled, isEmpty);
    });

    test('asks once, only with reminders off and a run coming', () async {
      final now = DateTime.now();
      final live = _plan(
        builtAt: DateTime(now.year, now.month, now.day - (now.weekday - 1)),
      );
      expect(await service.shouldAsk(live), isTrue);
      expect(await service.shouldAsk(_plan(builtAt: DateTime(2020))), isFalse);

      await service.markAsked();
      expect(await service.shouldAsk(live), isFalse);

      SharedPreferences.setMockInitialValues({
        RunReminderService.enabledKey: true,
      });
      expect(await service.shouldAsk(live), isFalse);
    });

    test('a refused permission leaves it off', () async {
      phone.allow = false;
      expect(await service.enable(), isFalse);
      expect(await service.isEnabled(), isFalse);
    });

    test('7 AM unless changed', () async {
      expect(await service.reminderTime(), _seven);
      await service.setTime(const TimeOfDay(hour: 18, minute: 30));
      expect(
        await service.reminderTime(),
        const TimeOfDay(hour: 18, minute: 30),
      );
    });

    test('clear cancels everything and switches off', () async {
      expect(await service.enable(), isTrue);
      phone.scheduled[7000] = RunReminder(at: _monday, title: 't', body: 'b');
      await service.clear();
      expect(phone.scheduled, isEmpty);
      expect(await service.isEnabled(), isFalse);
    });

    test('a tap is claimed once', () async {
      await service.start();
      phone.tap();
      expect(service.takeOpenRequest(), isTrue);
      expect(service.takeOpenRequest(), isFalse);
    });
  });
}
