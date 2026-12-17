// lib/services/run_reminder_service.dart
//
// "Today: Easy run" reminders, scheduled on the phone itself for the plan's run
// days in the next two weeks. No server: every refresh (Home load, a settings
// change) throws the old set away and writes a new one. If the app isn't opened
// for two weeks they simply run out, so we never nag forever.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../engines/config/workout_template_library.dart' show WorkoutIntent;
import '../engines/memory/engine_memory_service.dart';
import '../engines/plan/materialized_plan.dart';
import '../engines/plan/plan_store.dart';
import '../screens/calendar_day_status.dart';
import '../utils/database_service.dart';
import '../utils/plan_access.dart';
import '../utils/plan_calendar.dart';
import '../utils/unit_utils.dart';
import 'analytics_service.dart';
import 'revenue_cat_service.dart';

/// One reminder to be scheduled.
@immutable
class RunReminder {
  final DateTime at;
  final String title;
  final String body;

  const RunReminder({
    required this.at,
    required this.title,
    required this.body,
  });
}

/// How far ahead reminders are written.
const int kReminderDays = 14;

/// The reminders for [plan] from [now]: one per run day still to be done.
/// Locked weeks say only that it's a run day. [ranToday] drops today's, so a
/// run already logged isn't nagged about.
List<RunReminder> planRunReminders(
  MaterializedPlan plan, {
  required DateTime now,
  required TimeOfDay time,
  required bool useMiles,
  required bool isPro,
  required bool ranToday,
  int days = kReminderDays,
}) {
  final byDate = <DateTime, (MaterializedWeek, MaterializedDay)>{};
  for (final week in plan.weeks) {
    final monday = PlanCalendar.dateFor(plan.builtAt, week.weekNumber, 0);
    for (final d in week.days) {
      byDate[DateTime(monday.year, monday.month, monday.day + d.weekday)] = (
        week,
        d,
      );
    }
  }

  final out = <RunReminder>[];
  for (var i = ranToday ? 1 : 0; i < days; i++) {
    final date = DateTime(now.year, now.month, now.day + i);
    final entry = byDate[date];
    if (entry == null) continue;
    final (week, day) = entry;
    final status = calendarDayStatus(
      day,
      scheduledDate: date,
      now: now,
      planStart: plan.planStartDate,
    );
    if (status != CalendarDayStatus.upcoming) continue;
    final at = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (!at.isAfter(now)) continue;

    if (isPlanWeekLocked(weekNumber: week.weekNumber, isPro: isPro)) {
      out.add(
        RunReminder(
          at: at,
          title: "It's a run day",
          body: 'Open Endura to see your plan.',
        ),
      );
      continue;
    }
    final km = day.plannedKm;
    final distance =
        '${UnitUtils.displayDistance(km, useMiles).toStringAsFixed(1)} '
        '${UnitUtils.unitLabel(useMiles)}';
    out.add(
      RunReminder(
        at: at,
        title: 'Today: ${_runName(day.intent)}',
        body: km > 0
            ? "We've lined up $distance. Tap to see it."
            : 'Tap to see it.',
      ),
    );
  }
  return out;
}

String _runName(WorkoutIntent? intent) => switch (intent) {
  WorkoutIntent.aerobicBase => 'Easy run',
  WorkoutIntent.endurance => 'Long run',
  WorkoutIntent.threshold => 'Tempo run',
  WorkoutIntent.vo2max => 'Intervals',
  WorkoutIntent.speed => 'Speed work',
  WorkoutIntent.raceSpecific => 'Race pace run',
  null => 'Run day',
};

/// The phone's notification system, so tests can stand in for it.
abstract class ReminderNotifier {
  /// Returns true when the app was opened by tapping a reminder.
  Future<bool> init(VoidCallback onTap);
  Future<bool> requestPermission();
  Future<bool> isAllowed();
  Future<void> schedule(int id, RunReminder reminder);
  Future<void> cancel(int id);
}

class _PluginNotifier implements ReminderNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();

  @override
  Future<bool> init(VoidCallback onTap) async {
    tz_data.initializeTimeZones();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_notification'),
        // Never prompt at startup: the Settings switch asks.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (_) => onTap(),
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    return launch?.didNotificationLaunchApp ?? false;
  }

  @override
  Future<bool> requestPermission() async {
    final android = _android;
    if (android != null) {
      final granted = await android.requestNotificationsPermission();
      return granted ?? await isAllowed();
    }
    return await _ios?.requestPermissions(alert: true, sound: true) ?? false;
  }

  @override
  Future<bool> isAllowed() async {
    final android = _android;
    if (android != null) {
      return await android.areNotificationsEnabled() ?? false;
    }
    return (await _ios?.checkPermissions())?.isEnabled ?? false;
  }

  @override
  Future<void> schedule(int id, RunReminder reminder) => _plugin.zonedSchedule(
    id: id,
    title: reminder.title,
    body: reminder.body,
    // A one-off instant, so UTC is exact; no device time-zone name needed.
    scheduledDate: tz.TZDateTime.from(reminder.at, tz.UTC),
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails(
        'run_reminders',
        'Run reminders',
        channelDescription: 'A nudge on your run days',
        importance: Importance.defaultImportance,
      ),
      iOS: DarwinNotificationDetails(),
    ),
    // Inexact: may arrive a few minutes late, needs no exact-alarm access.
    androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
  );

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);
}

class RunReminderService {
  RunReminderService({ReminderNotifier? notifier})
    : _notifier = notifier ?? _PluginNotifier();

  /// Replaceable so screen tests can use a fake phone.
  static RunReminderService instance = RunReminderService();

  static const enabledKey = 'run_reminder_on';
  static const minutesKey = 'run_reminder_minutes';
  static const askedKey = 'run_reminder_asked';
  static const TimeOfDay defaultTime = TimeOfDay(hour: 7, minute: 0);

  /// One notification id per day in the window.
  static const _firstId = 7000;

  final ReminderNotifier _notifier;

  /// Bumped when a reminder is tapped; [takeOpenRequest] claims it.
  final ValueNotifier<int> openRequests = ValueNotifier(0);
  bool _openPending = false;

  Future<void>? _started;
  Future<void> _queue = Future.value();
  MaterializedPlan? _lastPlan;

  /// Call once at app start. Safe to call again.
  Future<void> start() => _started ??= _start();

  Future<void> _start() async {
    try {
      if (await _notifier.init(_onTap)) _onTap();
      // Pro can arrive after the first scheduling; the wording depends on it.
      RevenueCatService.isProNotifier.addListener(() {
        final plan = _lastPlan;
        if (plan != null) unawaited(refresh(plan));
      });
    } catch (e) {
      debugPrint('[RunReminder] start failed: $e');
    }
  }

  void _onTap() {
    _openPending = true;
    openRequests.value++;
    unawaited(Analytics.runReminderOpened());
  }

  bool get hasOpenRequest => _openPending;

  /// True once per tap.
  bool takeOpenRequest() {
    final pending = _openPending;
    _openPending = false;
    return pending;
  }

  Future<bool> isEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(enabledKey) ?? false;

  Future<TimeOfDay> reminderTime() async {
    final minutes = (await SharedPreferences.getInstance()).getInt(minutesKey);
    if (minutes == null) return defaultTime;
    return TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
  }

  /// False when the phone blocks notifications for Endura.
  Future<bool> isAllowed() async {
    try {
      await start();
      return await _notifier.isAllowed();
    } catch (e) {
      debugPrint('[RunReminder] permission check failed: $e');
      return false;
    }
  }

  /// True until the one-time "want reminders?" ask has been shown, while
  /// reminders are off and [plan] still has a run coming up.
  Future<bool> shouldAsk(MaterializedPlan plan) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(askedKey) ?? false) return false;
    if (await isEnabled()) return false;
    return planRunReminders(
      plan,
      now: DateTime.now(),
      time: await reminderTime(),
      useMiles: false,
      isPro: true,
      ranToday: false,
    ).isNotEmpty;
  }

  Future<void> markAsked() async =>
      (await SharedPreferences.getInstance()).setBool(askedKey, true);

  /// Asks for permission and switches reminders on. False if refused.
  Future<bool> enable() async {
    try {
      await start();
      if (!await _notifier.requestPermission()) return false;
    } catch (e) {
      debugPrint('[RunReminder] permission request failed: $e');
      return false;
    }
    await (await SharedPreferences.getInstance()).setBool(enabledKey, true);
    unawaited(Analytics.runReminderToggled(on: true));
    await refreshFromStore();
    return true;
  }

  Future<void> disable() async {
    await (await SharedPreferences.getInstance()).setBool(enabledKey, false);
    unawaited(Analytics.runReminderToggled(on: false));
    await cancelAll();
  }

  Future<void> setTime(TimeOfDay time) async {
    await (await SharedPreferences.getInstance()).setInt(
      minutesKey,
      time.hour * 60 + time.minute,
    );
    await refreshFromStore();
  }

  /// Sign-out and account deletion: nothing may fire for the next person.
  Future<void> clear() async {
    await (await SharedPreferences.getInstance()).remove(enabledKey);
    await cancelAll();
  }

  Future<void> cancelAll() {
    _lastPlan = null;
    return _enqueue(_cancelWindow);
  }

  /// [refresh] for callers that don't already hold the plan.
  Future<void> refreshFromStore() async {
    try {
      final memory = await EngineMemoryService().load();
      if (!memory.hasRacePlan) return cancelAll();
      final plan = await PlanStore.instance.load();
      if (plan != null) await refresh(plan);
    } catch (e) {
      debugPrint('[RunReminder] refresh failed: $e');
    }
  }

  /// Replaces the scheduled reminders with [plan]'s.
  Future<void> refresh(MaterializedPlan plan) {
    _lastPlan = plan;
    return _enqueue(() async {
      if (!await isEnabled()) return;
      await start();
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final reminders = planRunReminders(
        plan,
        now: now,
        time: await reminderTime(),
        useMiles: prefs.getString('distance_unit') == 'miles',
        isPro: RevenueCatService.isProNotifier.value,
        ranToday: await _ranToday(now),
      );
      await _cancelWindow();
      for (var i = 0; i < reminders.length; i++) {
        await _notifier.schedule(_firstId + i, reminders[i]);
      }
    });
  }

  Future<bool> _ranToday(DateTime now) async {
    try {
      final runs = await DatabaseService.instance.getAllRuns();
      return runs.any(
        (r) =>
            r.date.year == now.year &&
            r.date.month == now.month &&
            r.date.day == now.day,
      );
    } catch (e) {
      debugPrint('[RunReminder] run lookup failed: $e');
      return false;
    }
  }

  Future<void> _cancelWindow() async {
    await start();
    for (var i = 0; i < kReminderDays; i++) {
      await _notifier.cancel(_firstId + i);
    }
  }

  /// One write at a time; a failure never blocks the next.
  Future<void> _enqueue(Future<void> Function() job) =>
      _queue = _queue.then((_) async {
        try {
          await job();
        } catch (e) {
          debugPrint('[RunReminder] $e');
        }
      });
}
