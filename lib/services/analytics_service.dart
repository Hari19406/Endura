// lib/services/analytics_service.dart
//
// Thin wrapper around PostHog. Every analytics event in the app should go
// through here so that:
//   1. Event names live in one place (no typos / drift across screens).
//   2. Every call is wrapped in try/catch — analytics can NEVER crash the app
//      or block a user flow.
//   3. If PostHog wasn't initialised (missing credentials), calls are safe
//      no-ops, matching how the SDK behaves before setup().

import 'package:flutter/foundation.dart';
import 'package:posthog_flutter/posthog_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'crash_breadcrumbs.dart';

class Analytics {
  Analytics._();

  /// Tie all subsequent events to a specific user. Call after sign-in.
  /// Pass only non-identifying properties — never email/name — so the data
  /// left behind after account deletion stays anonymous.
  static Future<void> identify(
    String userId, {
    Map<String, Object>? properties,
  }) async {
    try {
      await Posthog().identify(userId: userId, userProperties: properties);
    } catch (e) {
      debugPrint('[Analytics] identify failed: $e');
    }
  }

  /// Clear the identified user. Call on sign-out so the next user isn't
  /// merged into the previous person's profile.
  static Future<void> reset() async {
    try {
      await Posthog().reset();
    } catch (e) {
      debugPrint('[Analytics] reset failed: $e');
    }
  }

  /// Account deletion: removes this user's PostHog person profile server-side
  /// (Edge Function `delete-analytics-person` holds the personal API key)
  /// while keeping their events as anonymised usage data. Must run BEFORE the
  /// Supabase user is deleted — the function authenticates with their JWT.
  /// Never throws: a failure here must not block the user's account deletion.
  static Future<void> deleteRemotePerson() async {
    try {
      await Supabase.instance.client.functions
          .invoke('delete-analytics-person')
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('[Analytics] deleteRemotePerson failed: $e');
    }
  }

  /// Generic event capture. Prefer the named helpers below where they exist.
  static Future<void> capture(
    String event, {
    Map<String, Object>? properties,
  }) async {
    // Event name only (no properties) so breadcrumbs carry no personal data.
    CrashBreadcrumbs.log('event: $event');
    try {
      await Posthog().capture(eventName: event, properties: properties);
    } catch (e) {
      debugPrint('[Analytics] capture "$event" failed: $e');
    }
  }

  // ── Lifecycle ──────────────────────────────────────────────────────────
  static Future<void> appOpened() => capture('app_opened');

  // ── Run photos ──────────────────────────────────────────────────────────

  /// [source] is where the photos were added: 'summary' or 'detail'.
  static Future<void> runPhotosAdded({
    required int count,
    required String source,
    int unreadable = 0,
    int overCap = 0,
  }) => capture(
    'run_photos_added',
    properties: {
      'count': count,
      'source': source,
      'unreadable': unreadable,
      'over_cap': overCap,
    },
  );

  static Future<void> runPhotoDeleted() => capture('run_photo_deleted');

  static Future<void> runPhotosReordered() => capture('run_photos_reordered');

  /// [own] = the viewer's own run (false = a friend's, from the feed).
  static Future<void> runPhotoOpened({required bool own}) =>
      capture('run_photo_opened', properties: {'own': own});

  // ── Referrals ──────────────────────────────────────────────────────────
  // qualification_completed and reward_granted/failed come from the server,
  // because they happen while the app may be closed. Codes are never sent.
  static Future<void> referralCodeGenerated() =>
      capture('referral_code_generated');

  static Future<void> referralCodeShared() => capture('referral_code_shared');

  static Future<void> referralCodeRedeemed() =>
      capture('referral_code_redeemed');

  static Future<void> referralCodeRejected(String reason) =>
      capture('referral_code_rejected', properties: {'reason': reason});

  // ── Auth ───────────────────────────────────────────────────────────────
  static Future<void> signup(String method) =>
      capture('signup', properties: {'method': method});

  static Future<void> login(String method) =>
      capture('login', properties: {'method': method});

  // ── Onboarding funnel ────────────────────────────────────────────────────
  static Future<void> onboardingStepViewed(String step, int index) => capture(
    'onboarding_step_viewed',
    properties: {'step': step, 'step_index': index},
  );

  static Future<void> onboardingCompleted({
    required String goal,
    required String level,
    required int runsPerWeek,
    required int planWeeks,
  }) => capture(
    'onboarding_completed',
    properties: {
      'goal': goal,
      'level': level,
      'runs_per_week': runsPerWeek,
      'plan_weeks': planWeeks,
    },
  );

  /// First-timer fitness intake: [answer] is a run-capability key
  /// ('under_10' | '10_20' | '20_40' | '40_plus') or `time_` + the pace
  /// distance (e.g. 'time_5k') when they entered a shorter-race time instead.
  static Future<void> onboardingFirstTimerFitness({
    required String goal,
    required String answer,
  }) => capture(
    'onboarding_first_timer_fitness',
    properties: {'goal': goal, 'answer': answer},
  );

  // ── Race details (first page of the "Upcoming race" funnel) ───────────────
  /// Fired on Continue. [weeksOut] is whole weeks to race day (always inside
  /// the distance's 4/5/6/8–20 week window); [hasName] is whether the athlete
  /// typed a name rather than taking the default ("March Half Marathon").
  static Future<void> onboardingRaceDetails({
    required String distance,
    required int weeksOut,
    required bool hasName,
  }) => capture(
    'onboarding_race_details',
    properties: {
      'distance': distance,
      'weeks_out': weeksOut,
      'has_name': hasName,
    },
  );

  // ── Plan reveal ───────────────────────────────────────────────────────────
  // Fired once per onboarding run, on the first successful projection — not on
  // every arrival at the reveal, or returning from an edit would inflate it and
  // destroy the funnel denominator.
  static Future<void> planRevealViewed({
    required String goal,
    required int planWeeks,
    required double peakWeeklyKm,
    required int runsPerWeek,
  }) => capture(
    'plan_reveal_viewed',
    properties: {
      'goal': goal,
      'plan_weeks': planWeeks,
      'peak_weekly_km': peakWeeklyKm.round(),
      'runs_per_week': runsPerWeek,
    },
  );

  static Future<void> planRevealEditTapped(String row) =>
      capture('plan_reveal_edit_tapped', properties: {'row': row});

  /// [changed] is false when the user opened a row and left it as it was —
  /// which tells us the row was confusing rather than wrong.
  static Future<void> planRevealEditReturned({
    required String row,
    required bool changed,
  }) => capture(
    'plan_reveal_edit_returned',
    properties: {'row': row, 'changed': changed},
  );

  /// Latched once per screen visit; firing per touch move would flood PostHog.
  static Future<void> planRevealCurveScrubbed() =>
      capture('plan_reveal_curve_scrubbed');

  // ── Plan ─────────────────────────────────────────────────────────────────
  static Future<void> planCreated({
    required String goal,
    required String level,
  }) => capture('plan_created', properties: {'goal': goal, 'level': level});

  static Future<void> planDaySkipped() => capture('plan_day_skipped');

  // ── Workout engagement ────────────────────────────────────────────────────
  static Future<void> workoutStarted(String workoutType) =>
      capture('workout_started', properties: {'workout_type': workoutType});

  static Future<void> workoutPaused() => capture('workout_paused');
  static Future<void> workoutResumed() => capture('workout_resumed');
  static Future<void> workoutDiscarded() => capture('workout_discarded');

  static Future<void> workoutCompleted({
    required int durationSeconds,
    required double distanceKm,
    required String workoutType,
    required bool isFreeRun,
    String? averagePace,
  }) => capture(
    'workout_completed',
    properties: {
      'duration': durationSeconds,
      'distance': distanceKm,
      'workout_type': workoutType,
      'is_free_run': isFreeRun,
      if (averagePace != null) 'average_pace': averagePace,
    },
  );

  static Future<void> runShared({
    required String workoutType,
    required String source,
    String style = 'classic',
    String template = 'full',
    String action = 'share',
    String? units,
    String? accent,
  }) => capture(
    'run_shared',
    properties: {
      'workout_type': workoutType,
      'source': source,
      'style': style,
      'template': template,
      'action': action,
      'units': ?units,
      'accent': ?accent,
    },
  );

  // ── Revenue ────────────────────────────────────────────────────────────────
  // Every paywall event carries `source` — the entry point that opened it
  // (e.g. 'home_workout_card', 'plan_locked_week') — so the funnel shows
  // which surface actually converts. Purchase events add the plan chosen.

  static Future<void> paywallViewed({required String source}) =>
      capture('paywall_viewed', properties: {'source': source});

  /// Closed without subscribing (close button or back).
  static Future<void> paywallDismissed({required String source}) =>
      capture('paywall_dismissed', properties: {'source': source});

  static Map<String, Object> _plan(
    String source, {
    required String plan,
    required double price,
    required String currency,
    required bool hasTrial,
  }) => {
    'source': source,
    'plan': plan,
    'price': price,
    'currency': currency,
    'has_trial': hasTrial,
  };

  static Future<void> purchaseStarted({
    required String source,
    required String plan,
    required double price,
    required String currency,
    required bool hasTrial,
  }) => capture(
    'purchase_started',
    properties: _plan(
      source,
      plan: plan,
      price: price,
      currency: currency,
      hasTrial: hasTrial,
    ),
  );

  static Future<void> subscriptionStarted({
    required String source,
    required String plan,
    required double price,
    required String currency,
    required bool hasTrial,
  }) => capture(
    'subscription_started',
    properties: _plan(
      source,
      plan: plan,
      price: price,
      currency: currency,
      hasTrial: hasTrial,
    ),
  );

  static Future<void> purchaseCancelled({
    required String source,
    required String plan,
  }) => capture(
    'purchase_cancelled',
    properties: {'source': source, 'plan': plan},
  );

  /// [reason] is a store error code name or 'timeout' / 'unknown'.
  static Future<void> purchaseFailed({
    required String source,
    required String plan,
    required String reason,
  }) => capture(
    'purchase_failed',
    properties: {'source': source, 'plan': plan, 'reason': reason},
  );

  /// [result]: 'restored' | 'none_found' | 'failed'.
  static Future<void> restoreAttempted({
    required String source,
    required String result,
  }) => capture(
    'restore_attempted',
    properties: {'source': source, 'result': result},
  );

  // ── Watch import (Health Connect / Apple Health) ───────────────────────────
  static Future<void> healthImportEnabled({required bool granted}) =>
      capture('health_import_enabled', properties: {'granted': granted});

  static Future<void> healthRunsImported({
    required int count,
    required int withRoute,
    required List<String> sources,
    int failed = 0,
  }) => capture(
    'health_runs_imported',
    properties: {
      'count': count,
      'with_route': withRoute,
      'sources': sources,
      'failed': failed,
    },
  );

  /// One watch run that could not be imported, with the reason shown to the
  /// athlete - so silent import failures show up in PostHog.
  static Future<void> healthRunImportFailed({required String reason}) =>
      capture('health_run_import_failed', properties: {'reason': reason});

  // ── Stats ──────────────────────────────────────────────────────────────────
  static Future<void> statsHeatmapDayTapped({required bool hasRun}) =>
      capture('stats_heatmap_day_tapped', properties: {'has_run': hasRun});

  // ── Run reminders ──────────────────────────────────────────────────────────
  static Future<void> runReminderToggled({required bool on}) =>
      capture('run_reminder_toggled', properties: {'on': on});

  static Future<void> runReminderOpened() => capture('run_reminder_opened');

  /// The weekly "earned week" screen; [source] is 'home' or 'notification'.
  static Future<void> weekReportOpened({
    required String source,
    required bool earned,
  }) => capture(
    'week_report_opened',
    properties: {'source': source, 'earned': earned},
  );

  static Future<void> weekReportToggled({required bool on}) =>
      capture('week_report_toggled', properties: {'on': on});

  /// The one-time "want reminders?" sheet was answered.
  static Future<void> runReminderAsked({required bool accepted}) =>
      capture('run_reminder_asked', properties: {'accepted': accepted});

  // ── Errors ─────────────────────────────────────────────────────────────────
  static Future<void> runSaveFailed(String reason) =>
      capture('run_save_failed', properties: {'reason': reason});

  /// The run-finish celebration was shown. [kind]: 'plan' or 'free'.
  static Future<void> runCelebrationShown({required String kind}) =>
      capture('run_celebration_shown', properties: {'kind': kind});
}
