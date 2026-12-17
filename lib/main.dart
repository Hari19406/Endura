import 'package:flutter/material.dart';
import 'screens/main_screen.dart';
import 'services/first_run_service.dart';
import 'onboarding/onboarding_screen.dart';
import 'utils/database_service.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'screens/auth_screen.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'screens/reset_password_screen.dart';
import 'dart:async';
import 'package:posthog_flutter/posthog_flutter.dart';
import 'services/analytics_service.dart';
import 'services/revenue_cat_service.dart';
import 'services/best_efforts_rebuild_service.dart';
import 'services/elevation_gain_backfill_service.dart';
import 'services/profile_service.dart';
import 'services/push_notification_service.dart';
import 'services/referral_service.dart';
import 'services/hydration_service.dart';
import 'services/theme_service.dart';
import 'theme/app_theme.dart';
import 'theme/app_colors.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'services/push_router.dart';
import 'services/run_reminder_service.dart';
import 'utils/temperature_unit.dart';
import 'utils/unit_utils.dart';

Future<T?> safeSupabaseCall<T>(Future<T> Function() call) async {
  try {
    return await call();
  } catch (e) {
    debugPrint('[Supabase] Safe call caught: $e');
    return null;
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();

  await Firebase.initializeApp();
  await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(
    !kDebugMode,
  );
  FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
  // Uncaught async errors usually leave the app running (e.g. a failed plugin
  // call), so they're non-fatal; real crashes are still reported natively.
  PlatformDispatcher.instance.onError = (error, stack) {
    FirebaseCrashlytics.instance.recordError(error, stack);
    return true;
  };

  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  debugPrint('[Startup] SUPABASE_URL="$supabaseUrl"');
  debugPrint('[Startup] SUPABASE_ANON_KEY length=${supabaseAnonKey.length}');

  if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) {
    const debugMessage =
        'Supabase credentials missing.\n\n'
        'Run with: flutter build/run --dart-define-from-file=dart_defines.env';
    await FirebaseCrashlytics.instance.recordError(
      Exception(debugMessage),
      null,
      fatal: true,
    );
    runApp(_StartupErrorApp(debugMessage: debugMessage));
    return;
  }

  try {
    await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
    debugPrint('[Startup] Supabase initialized successfully');
  } catch (e) {
    debugPrint('[Startup] Supabase.initialize() failed: $e');
    await FirebaseCrashlytics.instance.recordError(e, null, fatal: true);
    runApp(_StartupErrorApp(debugMessage: 'Supabase init failed:\n$e'));
    return;
  }

  const posthogApiKey = String.fromEnvironment('POSTHOG_API_KEY');
  const posthogHost = String.fromEnvironment('POSTHOG_HOST');

  if (posthogApiKey.isNotEmpty && posthogHost.isNotEmpty) {
    await Posthog().setup(
      PostHogConfig(posthogApiKey)
        ..host = posthogHost
        ..debug = false
        ..captureApplicationLifecycleEvents = true,
    );
    debugPrint('[Startup] PostHog initialized');

    // If a user is already logged in at cold start, tie events to them
    // immediately (the auth listener's initialSession event also covers this,
    // but doing it here avoids a race for the very first app_opened event).
    final existingUser = Supabase.instance.client.auth.currentUser;
    if (existingUser != null) {
      await Analytics.identify(existingUser.id);
    }
    await Analytics.appOpened();
  } else {
    debugPrint('[Startup] PostHog skipped — missing credentials');
  }

  // Load the saved theme preference before first frame to avoid a flash.
  await ThemeController.instance.load();
  await UnitUtils.init();
  await TemperatureUnit.init();

  runApp(const MyApp());
}

class _StartupErrorApp extends StatelessWidget {
  final String debugMessage;
  const _StartupErrorApp({required this.debugMessage});

  @override
  Widget build(BuildContext context) {
    final displayMessage = kDebugMode
        ? debugMessage
        : "We couldn't start Endura. Please try again later.";
    return MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  PhosphorIconsRegular.warningCircle,
                  size: 48,
                  color: Colors.red,
                ),
                const SizedBox(height: 16),
                Text(
                  displayMessage,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance,
      builder: (context, mode, _) {
        return MaterialApp(
          // App-wide handles so a tapped push can open a screen.
          navigatorKey: appNavigatorKey,
          scaffoldMessengerKey: appMessengerKey,
          title: 'Endura',
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          home: const AppInitializer(),
          debugShowCheckedModeBanner: false,
        );
      },
    );
  }
}

class AppInitializer extends StatefulWidget {
  const AppInitializer({super.key});

  @override
  State<AppInitializer> createState() => _AppInitializerState();
}

class _AppInitializerState extends State<AppInitializer> {
  FirstRunService? _firstRunService;
  bool _initDone = false;
  bool _initError = false;
  StreamSubscription? _authSubscription;

  @override
  void initState() {
    super.initState();
    _initialize();
    _listenAuthEvents();
    _listenPushMessages();
  }

  /// Foreground banner, background tap and cold-start tap all route through
  /// [PushRouter] (cheer/comment → the run, follow → the profile).
  void _listenPushMessages() {
    PushRouter.start();
    RunReminderService.instance.start();
  }

  Future<void> _initialize() async {
    try {
      final service = await FirstRunService.create();
      await DatabaseService.instance.migrateFromSharedPreferences();

      // Best Efforts: one-time (version-flagged) rebuild from the runs already
      // stored on this device. Fire-and-forget — it waits a few seconds, works
      // in small batches, and never blocks or fails app start.
      // Elevation: one-time (version-flagged) correction of stored elevation
      // gain from each run's track samples. Same fire-and-forget contract.
      ElevationGainBackfillService.instance
          .backfillIfNeeded()
          .then((result) {
            // Lifetime elevation on the public profile follows the runs.
            if (result != null && result.runsUpdated > 0) {
              ProfileService.instance.refreshRunAggregates();
            }
          })
          .catchError((Object e) {
            debugPrint('[Startup] elevation backfill error: $e');
          });

      BestEffortsRebuildService.instance
          .rebuildIfNeeded()
          .then((result) {
            // The rebuild can change PRs; keep the public aggregates matching.
            if (result != null) ProfileService.instance.refreshRunAggregates();
          })
          .catchError((Object e) {
            debugPrint('[Startup] best-efforts rebuild error: $e');
          });

      // RevenueCat init — only if user is already logged in at startup
      final user = Supabase.instance.client.auth.currentUser;
      if (user != null) {
        try {
          await RevenueCatService.init(user.id);
          debugPrint('[Startup] RevenueCat initialized');
        } catch (e) {
          // Never block app entry on billing; paywall retries on open.
          debugPrint('[Startup] WARNING: RevenueCat init failed: $e');
        }
        // Sync plan state: backfill Supabase for existing users, restore for new devices
        ProfileService.instance.syncPlanState().catchError(
          (e) => debugPrint('[Startup] syncPlanState error: $e'),
        );
        // Save the FCM token only if notifications are already allowed; the
        // permission prompt comes after the first saved run.
        PushNotificationService.instance.syncTokenIfPermitted().catchError(
          (e) => debugPrint('[Startup] push token sync error: $e'),
        );
      }
      if (mounted) {
        setState(() {
          _firstRunService = service;
          _initDone = true;
        });
      }
    } catch (e, stack) {
      debugPrint('[AppInitializer] Init error: $e');
      FirebaseCrashlytics.instance.recordError(
        e,
        stack,
        reason: 'app_init_failed',
        fatal: true,
      );
      if (mounted) setState(() => _initError = true);
    }
  }

  void _listenAuthEvents() {
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((
      data,
    ) async {
      final event = data.event;
      debugPrint('[Auth] Event: $event');

      if (event == AuthChangeEvent.passwordRecovery) {
        if (mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const ResetPasswordScreen()),
          );
        }
        return;
      }

      // AFTER
      if (event == AuthChangeEvent.signedIn ||
          event == AuthChangeEvent.initialSession) {
        final user = Supabase.instance.client.auth.currentUser;
        if (user != null) {
          try {
            await RevenueCatService.init(user.id);
          } catch (e) {
            debugPrint('[Auth] WARNING: RevenueCat init failed: $e');
          }
          // A referral reward may have been granted while the app was closed.
          // Best-effort and never throws, so it can't hold up sign-in.
          if (referralsLive) {
            unawaited(ReferralService.instance.syncEntitlementIfNeeded());
          }
          await Analytics.identify(user.id);
          FirebaseCrashlytics.instance.setUserIdentifier(user.id);
          // Pull the account's saved theme preference (new-device restore).
          final profile = await ProfileService.instance.fetchProfile();
          await ThemeController.instance.applyFromRemote(profile?.themeMode);
          PushNotificationService.instance.syncTokenIfPermitted().catchError(
            (e) => debugPrint('[Auth] push token sync error: $e'),
          );
          // Offline-first: hydrate local state on a fresh device + flush any
          // queued shoe edits.
          HydrationService.instance.hydrateOnLogin().catchError(
            (e) => debugPrint('[Auth] hydrateOnLogin error: $e'),
          );
        }
      }

      if (event == AuthChangeEvent.signedOut) {
        // Drop Pro before anyone else can sign in on this device.
        await RevenueCatService.logOut();
        await Analytics.reset();
        await FirebaseCrashlytics.instance.setUserIdentifier('');
      }
      if (mounted) setState(() {});
    }, onError: (e) => debugPrint('[Auth] Stream error: $e'));
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  /// Fades between stages (sign-in → onboarding → app) instead of a hard
  /// cut — onboarding is always dark, so a light-mode Home would otherwise
  /// flash in.
  @override
  Widget build(BuildContext context) {
    final stage = _buildStage(context);
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    return AnimatedSwitcher(
      duration: Duration(milliseconds: reduceMotion ? 0 : 450),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: KeyedSubtree(key: ValueKey(stage.runtimeType), child: stage),
    );
  }

  Widget _buildStage(BuildContext context) {
    // Still initializing
    if (!_initDone && !_initError) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    // Init failed
    if (_initError) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                PhosphorIconsRegular.warningCircle,
                size: 48,
                color: context.colors.danger,
              ),
              const SizedBox(height: 16),
              Text(
                'Failed to initialize app',
                style: TextStyle(
                  fontSize: 16,
                  color: context.colors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () {
                  setState(() {
                    _initError = false;
                    _initDone = false;
                  });
                  _initialize();
                },
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    // ── STEP 1: Must have a session ──
    final session = Supabase.instance.client.auth.currentSession;
    debugPrint(
      '[AppInitializer] session=${session != null ? "active" : "null"}',
    );

    if (session == null) {
      return AuthScreen(
        onAuthenticated: () {
          if (mounted) setState(() {});
        },
      );
    }

    // ── STEP 2: Must complete onboarding ──
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      return AuthScreen(
        onAuthenticated: () {
          if (mounted) setState(() {});
        },
      );
    }
    final onboardingDone = _firstRunService?.isOnboardingCompleted() ?? false;
    debugPrint('[AppInitializer] onboardingDone=$onboardingDone');

    if (!onboardingDone) {
      return OnboardingScreen(
        onComplete: () async {
          await _firstRunService?.markOnboardingCompleted();
          if (mounted) setState(() {});
        },
      );
    }

    // ── STEP 3: All good ──
    return const MainScreen();
  }
}
