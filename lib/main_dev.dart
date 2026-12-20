// lib/main_dev.dart
//
// Isolated Dev Launcher Menu.
//
// Runs the app straight into a plain list of every screen/flow/component that
// can be instantiated in isolation — no auth gate, no onboarding gate, no
// bottom-nav wiring. Every destination is pushed as its own route so the
// hardware / on-screen back button (plus the floating back button this host
// overlays) returns you to the launcher without restarting the app.
//
//   flutter run -t lib/main_dev.dart --dart-define-from-file=dart_defines.env
//
// The dart-defines are optional: without them, screens that read live Supabase
// data simply render empty instead of crashing.

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'theme/app_theme.dart';
import 'theme/app_colors.dart';
import 'services/theme_service.dart';
import 'utils/temperature_unit.dart';
import 'utils/unit_utils.dart';

import 'engines/config/archetype_table.dart' show ExperienceLevel;
import 'models/activity_telemetry.dart';
import 'models/plan_config_state.dart';
import 'onboarding/free_trial_page.dart';
import 'onboarding/onboarding_screen.dart';
import 'onboarding/plan_reveal_data.dart';
import 'onboarding/plan_reveal_page.dart';
import 'screens/activity_detail_screen.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'screens/run_screen.dart';
import 'screens/you_screen.dart';
import 'screens/paywall_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/invite_friends_screen.dart';
import 'screens/notifications_screen.dart';
import 'services/referral_service.dart';
import 'screens/manage_plan_screen.dart';
import 'screens/feedback_screen.dart';
import 'screens/milestones_screen.dart';
import 'screens/reset_password_screen.dart';
import 'screens/device_pairing_screen.dart';

import 'dev/feed_previews.dart';
import 'widgets/rpe_input_widget.dart';
import 'widgets/run_photos_section.dart';
import 'screens/run_celebration_screen.dart';
import 'screens/week_report_screen.dart';
import 'services/week_report_service.dart';
import 'services/best_efforts_service.dart';
import 'services/user_name_service.dart';
import 'services/cloud_sync_service.dart';
import 'utils/database_service.dart';
import 'widgets/target_pace_indicator.dart';

/// A real 18-week half marathon from the plan engine, so the free trial
/// previews draw the shape an actual plan has rather than invented numbers.
final PlanProjection _trialPreviewPlan = PlanProjection.build(
  OnboardingAnswers(
    goal: 'half_marathon',
    raceName: 'March Half Marathon',
    raceDate: DateTime.now().add(const Duration(days: 18 * 7)),
    experienceRaw: 'regular',
    experienceBridged: 'intermediate',
    raceGoalRaw: 'finish',
    baselineWeeklyKm: 30,
    runsPerWeek: 4,
    selectedDays: const [0, 2, 4, 5],
    longRunDayIndex: 5, // Saturday
    paceDistance: 'half',
    paceDistanceKm: 21.0975,
    currentTimeSec: 6600,
    startDate: DateTime.now(),
    planWeeks: 18,
    vdot: 44,
    vdotProvisional: false,
  ),
);
final List<double> _trialPreviewWeeklyKm = [
  for (final w in _trialPreviewPlan.weeks) w.effectiveKm,
];
final String _trialPreviewSummary =
    '4 runs a week · peaks at ${_trialPreviewPlan.peakWeeklyKm.round()} km · '
    'long runs Saturdays';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();

  // Best-effort: wire Supabase so live-data screens behave like the real app.
  // Missing credentials is fine here — those screens just render empty.
  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  if (supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty) {
    try {
      await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
    } catch (e) {
      debugPrint('[DevLauncher] Supabase init failed: $e');
    }
  } else {
    debugPrint(
      '[DevLauncher] No SUPABASE_* dart-defines — live-data screens will be '
      'empty. Pass --dart-define-from-file=dart_defines.env if you need them.',
    );
  }

  // These back the singletons that many screens touch on first build.
  try {
    await ThemeController.instance.load();
  } catch (e) {
    debugPrint('[DevLauncher] ThemeController.load failed: $e');
  }
  try {
    await UnitUtils.init();
    await TemperatureUnit.init();
  } catch (e) {
    debugPrint('[DevLauncher] UnitUtils.init failed: $e');
  }

  runApp(const DevLauncherApp());
}

class DevLauncherApp extends StatelessWidget {
  const DevLauncherApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance,
      builder: (context, mode, _) {
        return MaterialApp(
          title: 'Endura — Dev Launcher',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          home: const DevLauncherScreen(),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Menu model
// ─────────────────────────────────────────────────────────────────────────────

class _DevEntry {
  final String title;
  final String? subtitle;
  final WidgetBuilder builder;

  const _DevEntry(this.title, this.builder, {this.subtitle});
}

/// A celebration preview; tapping through returns to the launcher.
Widget _celebration(
  BuildContext ctx, {
  required double km,
  required int seconds,
  required String pace,
  required String type,
  bool plan = false,
  CelebrationExtras extras = CelebrationExtras.empty,
}) => RunCelebrationScreen(
  distanceKm: km,
  durationSeconds: seconds,
  averagePace: pace,
  workoutType: type,
  isPlanWorkout: plan,
  weekNumber: plan ? 3 : null,
  todayWeekday: plan ? 4 : null,
  firstName: UserNameService.nameNotifier.value,
  extras: Future.value(extras),
  onContinue: () => Navigator.of(ctx).pop(),
);

class _DevSection {
  final String header;
  final List<_DevEntry> entries;

  const _DevSection(this.header, this.entries);
}

ReferralService _sampleReferralService() {
  String inDays(int days) =>
      DateTime.now().add(Duration(days: days)).toUtc().toIso8601String();
  final codes = <Map<String, dynamic>>[
    {'code': 'END-K7X92P', 'status': 'active', 'expires_at': inDays(30)},
    {'code': 'END-W6D31G', 'status': 'active', 'expires_at': inDays(12)},
    {'code': 'END-F2J75S', 'status': 'active', 'expires_at': inDays(4)},
    {
      'code': 'END-M4T82Q',
      'status': 'redeemed',
      'friend_status': 'awaiting_payment',
    },
    {
      'code': 'END-P9W51X',
      'status': 'redeemed',
      'friend_status': 'qualified',
      'reward_status': 'pending',
      'reward_available_at': inDays(9),
    },
    {
      'code': 'END-H3R62N',
      'status': 'redeemed',
      'friend_status': 'qualified',
      'reward_status': 'granted',
    },
    {'code': 'END-Z8C47L', 'status': 'expired'},
    {'code': 'END-B5V93K', 'status': 'disabled'},
  ];
  return ReferralService(
    currentUserId: () => null,
    refreshEntitlements: () async {},
    rpc: (function, {params}) async => switch (function) {
      'generate_referral_code' => () {
        final code = 'END-N${codes.length}Q84T';
        codes.insert(0, {
          'code': code,
          'status': 'active',
          'expires_at': inDays(30),
        });
        return {'ok': true, 'code': code};
      }(),
      'redeem_referral_code' => {
        'ok': false,
        'reason': params?['p_code'] == 'END-OWN123'
            ? 'own_code'
            : 'invalid_code',
      },
      _ => {
        'ok': true,
        'enabled': true,
        'reward_days': 30,
        'hold_days': 14,
        'code_expiry_days': 30,
        'yearly_limit': 20,
        'used_this_year': 3,
        'max_active_codes': 10,
        'can_redeem': true,
        'successful_referrals': 1,
        'days_earned': 30,
        'codes': codes,
        'rewards': [
          {
            'role': 'referrer',
            'reward_days': 30,
            'reward_status': 'granted',
            'expires_at': inDays(21),
          },
          {'role': 'referrer', 'reward_days': 30, 'reward_status': 'pending'},
          {'role': 'friend', 'reward_days': 30, 'reward_status': 'cancelled'},
        ],
      },
    },
  );
}

/// A sample week for the earned-week screen (the real one needs a Sunday).
WeekReport _sampleWeek(WeekOutcome outcome) {
  final earned = outcome == WeekOutcome.earned;
  final monday = weekReportMonday(DateTime.now());
  return WeekReport(
    weekMonday: monday,
    weekOver: false,
    outcome: outcome,
    ringDone: earned ? 4 : (outcome == WeekOutcome.oneLeft ? 2 : 1),
    ringGoal: earned ? 4 : 3,
    planComplete: earned,
    streakWeeks: earned ? 6 : 5,
    runDays: earned ? 4 : (outcome == WeekOutcome.oneLeft ? 2 : 1),
    weeklyTarget: earned ? 4 : 3,
    runCount: earned ? 4 : (outcome == WeekOutcome.oneLeft ? 2 : 1),
    distanceKm: earned ? 26 : (outcome == WeekOutcome.oneLeft ? 13 : 4),
    movingSeconds: earned
        ? 9660
        : (outcome == WeekOutcome.oneLeft ? 5160 : 1680),
    highlight: switch (outcome) {
      WeekOutcome.earned => const WeekHighlight(
        HighlightKind.newBest,
        category: DistanceCategory.k5,
        seconds: 1634,
      ),
      WeekOutcome.oneLeft => const WeekHighlight(
        HighlightKind.longestRun,
        km: 8,
      ),
      _ => const WeekHighlight(HighlightKind.total, runs: 23, km: 142),
    },
    shelf: [
      for (var i = 5; i >= 0; i--)
        ShelfWeek(
          DateTime(monday.year, monday.month, monday.day - 7 * i),
          i == 0
              ? (earned ? ShelfState.won : ShelfState.open)
              : (i == 3 ? ShelfState.forgiven : ShelfState.won),
        ),
    ],
    next: const NextWeek(runs: 4, km: 29, longKm: 14),
  );
}

final List<_DevSection> _menu = [
  _DevSection('Flows', [
    _DevEntry(
      'Onboarding',
      (_) => OnboardingScreen(onComplete: () {}),
      subtitle: 'Full race-first onboarding sequence (starts at the goal page)',
    ),
    _DevEntry(
      'Re-plan Onboarding',
      (_) => OnboardingScreen(shortenedMode: true, onComplete: () {}),
      subtitle:
          'The "Start your next plan" flow: goal page with the last plan '
          'pre-filled and a "Suggested next" tag',
    ),
    _DevEntry(
      'Preview Reveal Screen (Half Marathon 12-wk)',
      (_) => const _PlanRevealStage(),
      subtitle:
          '12-wk HM · 4 runs/wk · 25 km base · Sat long run — jumps '
          'straight to OPagePlanReveal for tuning',
    ),
    _DevEntry(
      'Preview Reveal Screen (5K 8-wk)',
      (_) => const _PlanRevealStage.fiveK(),
      subtitle:
          '8-wk 5K · 5 runs/wk · 22 km base · Sat long run — inspect the '
          '5K volume wave, long-run cap and VO2/threshold session mix',
    ),
    _DevEntry(
      'Preview Reveal Screen (5K 12-wk)',
      (_) => const _PlanRevealStage.fiveK12(),
      subtitle:
          '12-wk 5K · 5 runs/wk · 24 km base · Sat long run — inspect the '
          '3:1 wave (deloads W4/W8), build/peak W9–11 and the W12 taper',
    ),
    _DevEntry(
      'Preview Reveal Screen (10K 10-wk)',
      (_) => const _PlanRevealStage.tenK(),
      subtitle:
          '10-wk 10K · 5 runs/wk · 28 km base · Sun long run — inspect the '
          '10K volume wave, ≤16 km long-run cap and threshold-led session mix',
    ),
    _DevEntry(
      'Preview Reveal Screen (Marathon 16-wk)',
      (_) => const _PlanRevealStage.marathon(),
      subtitle:
          '16-wk FM · 5 runs/wk · 45 km base · Sun long run — inspect the '
          'marathon volume wave, ≤34 km long-run ceiling, 3-week taper and '
          'MP / sub-threshold session mix',
    ),
  ]),
  _DevSection('Screens', [
    _DevEntry('Auth', (_) => AuthScreen(onAuthenticated: () {})),
    _DevEntry('Home', (_) => const HomeScreen()),
    _DevEntry('Run', (_) => const RunScreen()),
    _DevEntry('You', (_) => const YouScreen()),
    _DevEntry(
      'Feed · mock',
      (_) => const FeedMockPreview(),
      subtitle:
          'Real FeedScreen on mock data — populated + pagination → end, '
          'empty, loading; theme / text size / units / reaction failure',
    ),
    _DevEntry(
      'Feed cards · gallery',
      (_) => const FeedCardsGallery(),
      subtitle:
          'Every card variation — plan, verified, route / no route, '
          'extreme stats, comments, reactions + rollback. No backend writes',
    ),
    _DevEntry(
      'Activity Detail (telemetry)',
      (_) => ActivityDetailScreen(activity: ActivityDetail.mock()),
      subtitle:
          '11.73 km progression run — summary grid, route, training '
          'impact, km splits, scrubbable pace/elevation/HR-zones/cadence charts',
    ),
    _DevEntry('Paywall', (_) => const PaywallScreen()),
    _DevEntry(
      'Free trial page',
      (_) => FreeTrialPage(
        title: '18 weeks to the March Half Marathon',
        summary: _trialPreviewSummary,
        weeklyKm: _trialPreviewWeeklyKm,
        options: const [
          TrialPlanOption(
            label: 'Yearly',
            price: '₹3,650',
            period: 'year',
            perMonth: '₹304/mo',
            fullPrice: '₹5,988',
            badge: 'SAVE 39%',
            trialDays: 7,
          ),
          TrialPlanOption(
            label: 'Monthly',
            price: '₹499',
            period: 'month',
            trialDays: 7,
          ),
        ],
        // Preview only: no store here, so starting just waits a beat.
        onStart: (_) => Future.delayed(const Duration(seconds: 1)),
      ),
      subtitle:
          'Hidden until launch (kFreeTrialPageEnabled) — sample prices; the '
          'live FreeTrialScreen loads them from RevenueCat',
    ),
    _DevEntry(
      'Free trial page (live store)',
      (_) => FreeTrialScreen(
        title: '18 weeks to the March Half Marathon',
        summary: _trialPreviewSummary,
        weeklyKm: _trialPreviewWeeklyKm,
        source: 'dev_launcher',
      ),
      subtitle: 'Real RevenueCat offering + purchase (needs Play Billing)',
    ),
    _DevEntry('Settings', (_) => const SettingsScreen()),
    _DevEntry('Notifications', (_) => const NotificationsScreen()),
    _DevEntry(
      'Invite Friends (sample data)',
      (_) => InviteFriendsScreen(service: _sampleReferralService()),
      subtitle:
          'Older codes, every friend status and reward, no backend needed',
    ),
    _DevEntry('Manage plan', (_) => const ManagePlanScreen()),
    _DevEntry('Feedback', (_) => const FeedbackScreen()),
    _DevEntry(
      'Run photos (latest run)',
      (_) => const _LatestRunPhotos(),
      subtitle: 'Photos card on your newest saved run: add, edit, view',
    ),
    _DevEntry(
      'Milestones',
      (_) => const MilestonesScreen(achievements: []),
      subtitle: 'Rendered with an empty achievement list',
    ),
    _DevEntry('Reset password', (_) => const ResetPasswordScreen()),
    _DevEntry(
      'Device pairing — heart rate',
      (_) => const DevicePairingScreen(deviceType: DeviceType.heartRate),
    ),
    _DevEntry(
      'Device pairing — cadence',
      (_) => const DevicePairingScreen(deviceType: DeviceType.cadence),
    ),
  ]),
  _DevSection('Run finish celebration', [
    _DevEntry(
      'Plan workout (Tempo)',
      (ctx) => _celebration(
        ctx,
        km: 6.0,
        seconds: 1920,
        pace: '5:20',
        type: 'tempo',
        plan: true,
        extras: const CelebrationExtras(
          week: [
            CelebrationDay.done,
            CelebrationDay.rest,
            CelebrationDay.done,
            CelebrationDay.rest,
            CelebrationDay.done,
            CelebrationDay.open,
            CelebrationDay.rest,
          ],
        ),
      ),
      subtitle: "Week dots, today's dot ticks green",
    ),
    _DevEntry(
      'New best (5K)',
      (ctx) => _celebration(
        ctx,
        km: 5.02,
        seconds: 1450,
        pace: '4:49',
        type: 'free',
        extras: const CelebrationExtras(
          newBest: RunBestEffort(
            category: DistanceCategory.k5,
            elapsedSeconds: 1450,
            rank: 1,
            totalEfforts: 6,
            bestSeconds: 1450,
          ),
        ),
      ),
    ),
    _DevEntry(
      'Free run',
      (ctx) => _celebration(
        ctx,
        km: 8.04,
        seconds: 2551,
        pace: '5:17',
        type: 'free',
      ),
    ),
    _DevEntry(
      'Treadmill (no route, no pace)',
      (ctx) => _celebration(
        ctx,
        km: 5.0,
        seconds: 1724,
        pace: '--:--',
        type: 'free',
      ),
    ),
  ]),
  _DevSection('Sunday report', [
    _DevEntry(
      'Week earned',
      (_) => WeekReportScreen(report: _sampleWeek(WeekOutcome.earned)),
      subtitle: 'Ribbon, medal, new best and your weeks',
    ),
    _DevEntry(
      'One run short',
      (_) => WeekReportScreen(report: _sampleWeek(WeekOutcome.oneLeft)),
    ),
    _DevEntry(
      'Quiet week',
      (_) => WeekReportScreen(report: _sampleWeek(WeekOutcome.other)),
    ),
  ]),
  _DevSection('Components', [
    _DevEntry(
      'RpeInputWidget',
      (_) => _ComponentStage(child: RpeInputWidget(onRpeSelected: (_) {})),
    ),
    _DevEntry(
      'TargetPaceIndicator',
      (_) => const _ComponentStage(
        child: TargetPaceIndicator(
          currentPaceSecondsPerKm: 300,
          targetRange: null,
        ),
      ),
    ),
  ]),
];

// ─────────────────────────────────────────────────────────────────────────────
// Launcher screen
// ─────────────────────────────────────────────────────────────────────────────

class DevLauncherScreen extends StatelessWidget {
  const DevLauncherScreen({super.key});

  void _open(BuildContext context, _DevEntry entry) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) =>
            _DevHost(title: entry.title, child: entry.builder(ctx)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = <Widget>[];
    for (final section in _menu) {
      rows.add(_SectionHeader(section.header));
      for (final entry in section.entries) {
        rows.add(
          ListTile(
            title: Text(
              entry.title,
              style: TextStyle(
                color: c.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: entry.subtitle == null
                ? null
                : Text(
                    entry.subtitle!,
                    style: TextStyle(color: c.textTertiary, fontSize: 12),
                  ),
            trailing: Icon(
              PhosphorIconsRegular.caretRight,
              color: c.textTertiary,
            ),
            onTap: () => _open(context, entry),
          ),
        );
      }
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(title: const Text('Dev Launcher')),
      body: ListView(children: rows),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  const _SectionHeader(this.label);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          color: c.accent,
          fontSize: 12,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

/// Wraps every pushed destination so there is always a way back to the
/// launcher, even for screens that render no AppBar of their own.
class _DevHost extends StatelessWidget {
  final String title;
  final Widget child;

  const _DevHost({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: child),
          Positioned(
            left: 8,
            bottom: 8,
            child: SafeArea(
              child: FloatingActionButton.small(
                heroTag: 'dev-back',
                tooltip: 'Back to Dev Launcher ($title)',
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Icon(PhosphorIconsRegular.arrowLeft),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _RevealVariant { halfMarathon12, fiveK8, fiveK12, tenK10, marathon16 }

/// Jumps straight to [OPagePlanReveal] with a pre-populated config so the
/// fine-tune sliders + week-2 preview can be inspected without tapping through
/// onboarding. Variants:
///   • [_RevealVariant.halfMarathon12] — 12-wk HM · 4 runs/wk · 25 km base
///   • [_RevealVariant.fiveK8]         — 8-wk 5K · 5 runs/wk · 22 km base
///   • [_RevealVariant.fiveK12]        — 12-wk 5K · 5 runs/wk · 24 km base
///   • [_RevealVariant.tenK10]         — 10-wk 10K · 5 runs/wk · 28 km base
///   • [_RevealVariant.marathon16]     — 16-wk FM · 5 runs/wk · 45 km base
class _PlanRevealStage extends StatefulWidget {
  final _RevealVariant variant;
  const _PlanRevealStage() : variant = _RevealVariant.halfMarathon12;

  const _PlanRevealStage.fiveK() : variant = _RevealVariant.fiveK8;

  const _PlanRevealStage.fiveK12() : variant = _RevealVariant.fiveK12;

  const _PlanRevealStage.tenK() : variant = _RevealVariant.tenK10;

  const _PlanRevealStage.marathon() : variant = _RevealVariant.marathon16;

  @override
  State<_PlanRevealStage> createState() => _PlanRevealStageState();
}

class _PlanRevealStageState extends State<_PlanRevealStage> {
  late final OnboardingAnswers _answers = switch (widget.variant) {
    _RevealVariant.fiveK12 => OnboardingAnswers(
      goal: '5k',
      raceName: 'Dev 5K (12-wk)',
      raceDate: DateTime.now().add(const Duration(days: 12 * 7)),
      experienceRaw: 'regular',
      experienceBridged: 'intermediate',
      raceGoalRaw: 'target_time',
      targetFinishSec: 21 * 60, // 21:00
      baselineWeeklyKm: 24,
      runsPerWeek: 5,
      selectedDays: const [0, 1, 3, 4, 5], // Mon/Tue/Thu/Fri/Sat
      longRunDayIndex: 5, // Saturday
      paceDistance: '5k',
      paceDistanceKm: 5.0,
      currentTimeSec: 23 * 60, // 23:00 now → 21:00 goal
      startDate: DateTime.now(),
      planWeeks: 12,
      vdot: 47,
      vdotProvisional: false,
    ),
    _RevealVariant.fiveK8 => OnboardingAnswers(
      goal: '5k',
      raceName: 'Dev 5K',
      raceDate: DateTime.now().add(const Duration(days: 8 * 7)),
      experienceRaw: 'regular',
      experienceBridged: 'intermediate',
      raceGoalRaw: 'target_time',
      targetFinishSec: 22 * 60, // 22:00
      baselineWeeklyKm: 22,
      runsPerWeek: 5,
      selectedDays: const [0, 1, 3, 4, 5], // Mon/Tue/Thu/Fri/Sat
      longRunDayIndex: 5, // Saturday
      paceDistance: '5k',
      paceDistanceKm: 5.0,
      currentTimeSec: 24 * 60, // 24:00 now → 22:00 goal
      startDate: DateTime.now(),
      planWeeks: 8,
      vdot: 46,
      vdotProvisional: false,
    ),
    _RevealVariant.tenK10 => OnboardingAnswers(
      goal: '10k',
      raceName: 'Dev 10K',
      raceDate: DateTime.now().add(const Duration(days: 10 * 7)),
      experienceRaw: 'regular',
      experienceBridged: 'intermediate',
      raceGoalRaw: 'target_time',
      targetFinishSec: 46 * 60, // 46:00
      baselineWeeklyKm: 28,
      runsPerWeek: 5,
      selectedDays: const [0, 2, 3, 5, 6], // Mon/Wed/Thu/Sat/Sun
      longRunDayIndex: 6, // Sunday
      paceDistance: '10k',
      paceDistanceKm: 10.0,
      currentTimeSec: 50 * 60, // 50:00 now → 46:00 goal
      startDate: DateTime.now(),
      planWeeks: 10,
      vdot: 45,
      vdotProvisional: false,
    ),
    _RevealVariant.marathon16 => OnboardingAnswers(
      goal: 'marathon',
      raceName: 'Dev Marathon',
      raceDate: DateTime.now().add(const Duration(days: 16 * 7)),
      experienceRaw: 'regular',
      experienceBridged: 'intermediate',
      raceGoalRaw: 'target_time',
      targetFinishSec: 210 * 60, // 3:30:00
      baselineWeeklyKm: 45,
      runsPerWeek: 5,
      selectedDays: const [0, 2, 3, 5, 6], // Mon/Wed/Thu/Sat/Sun
      longRunDayIndex: 6, // Sunday
      paceDistance: 'marathon',
      paceDistanceKm: 42.195,
      currentTimeSec: 225 * 60, // 3:45:00 now → 3:30 goal
      startDate: DateTime.now(),
      planWeeks: 16,
      vdot: 44,
      vdotProvisional: false,
    ),
    _RevealVariant.halfMarathon12 => OnboardingAnswers(
      goal: 'half_marathon',
      raceName: 'Dev Half',
      raceDate: DateTime.now().add(const Duration(days: 12 * 7)),
      experienceRaw: 'regular',
      experienceBridged: 'intermediate',
      raceGoalRaw: 'finish',
      baselineWeeklyKm: 25,
      runsPerWeek: 4,
      selectedDays: const [0, 2, 4, 5], // Mon / Wed / Fri / Sat
      longRunDayIndex: 5, // Saturday
      paceDistance: 'half',
      paceDistanceKm: 21.0975,
      currentTimeSec: 6600, // 1:50:00
      startDate: DateTime.now(),
      planWeeks: 12,
      vdot: 44,
      vdotProvisional: false,
    ),
  };

  late final PlanConfigState _config = switch (widget.variant) {
    _RevealVariant.fiveK12 => PlanConfigState.fromInputs(
      goalType: PlanGoalType.fiveK,
      experience: ExperienceLevel.intermediate,
      vDOT: 47,
      runsPerWeek: 5,
      longRunDay: 6, // Saturday (1 = Mon … 7 = Sun)
      availableDays: const {1, 2, 4, 5, 6},
      durationWeeks: 12,
      currentWeeklyKm: 24,
    ),
    _RevealVariant.fiveK8 => PlanConfigState.fromInputs(
      goalType: PlanGoalType.fiveK,
      experience: ExperienceLevel.intermediate,
      vDOT: 46,
      runsPerWeek: 5,
      longRunDay: 6, // Saturday (1 = Mon … 7 = Sun)
      availableDays: const {1, 2, 4, 5, 6},
      durationWeeks: 8,
      currentWeeklyKm: 22,
    ),
    _RevealVariant.tenK10 => PlanConfigState.fromInputs(
      goalType: PlanGoalType.tenK,
      experience: ExperienceLevel.intermediate,
      vDOT: 45,
      runsPerWeek: 5,
      longRunDay: 7, // Sunday
      availableDays: const {1, 3, 4, 6, 7},
      durationWeeks: 10,
      currentWeeklyKm: 28,
    ),
    _RevealVariant.marathon16 => PlanConfigState.fromInputs(
      goalType: PlanGoalType.marathon,
      experience: ExperienceLevel.intermediate,
      vDOT: 44,
      runsPerWeek: 5,
      longRunDay: 7, // Sunday
      availableDays: const {1, 3, 4, 6, 7},
      durationWeeks: 16,
      currentWeeklyKm: 45,
    ),
    _RevealVariant.halfMarathon12 => PlanConfigState.fromInputs(
      goalType: PlanGoalType.half,
      experience: ExperienceLevel.intermediate,
      vDOT: 44,
      runsPerWeek: 4,
      longRunDay: 6, // Saturday (1 = Mon … 7 = Sun)
      availableDays: const {1, 3, 5, 6},
      durationWeeks: 12,
      currentWeeklyKm: 25,
    ),
  };

  late final PlanProjection? _projection = _safeBuild();

  PlanProjection? _safeBuild() {
    try {
      return PlanProjection.build(_answers);
    } catch (_) {
      return null; // exercise the receipt-only + standalone-sliders path
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.colors.background,
      body: SafeArea(
        child: OPagePlanReveal(
          answers: _answers,
          projection: _projection,
          initialConfig: _config,
          onEdit: (t) => ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('onEdit: ${t.name}'))),
          onGenerate: () => ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('onGenerate — would materialise here'),
            ),
          ),
          onConfigChanged: (c) => debugPrint('[DevLauncher] tuned: $c'),
        ),
      ),
    );
  }
}

/// Neutral backdrop for previewing a single component in isolation.
class _ComponentStage extends StatelessWidget {
  final Widget child;
  const _ComponentStage({required this.child});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.background,
      body: Center(
        child: Padding(padding: const EdgeInsets.all(24), child: child),
      ),
    );
  }
}

/// Dev preview: the PHOTOS card for the newest run on this device.
class _LatestRunPhotos extends StatelessWidget {
  const _LatestRunPhotos();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<RunRecord>>(
      future: DatabaseService.instance.getRecentRuns(limit: 1),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final run = snap.data!.isEmpty ? null : snap.data!.first;
        if (run?.id == null) {
          return const Center(child: Text('No saved runs on this device'));
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            RunPhotosSection(
              localRunId: run!.id,
              cloudRunId: () => CloudSyncService.instance.cloudIdForLocalRun(
                run.id!,
                date: run.date,
                distanceKm: run.distanceKm,
              ),
              source: 'dev',
            ),
          ],
        );
      },
    );
  }
}
