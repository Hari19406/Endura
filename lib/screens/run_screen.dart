import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'dart:async';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'foreground_task_handler.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;
import '../utils/database_service.dart';
import '../screens/run_screen_summary.dart';
import '../screens/pre_run_briefing_screen.dart';
import '../screens/pre_run_check.dart';
import '../screens/paywall_screen.dart';
import '../services/revenue_cat_service.dart';
import '../services/audio_cue_service.dart';
import '../services/shoe_service.dart';
import '../services/push_notification_service.dart';
import '../services/coach_message_builder.dart' as message;
import '../widgets/target_pace_indicator.dart';
import '../widgets/workout_step_hud.dart';
import '../models/scheduled_workout_context.dart';
import '../engines/plan/plan_store.dart';
import '../engines/pace_engine.dart';
import '../engines/config/workout_template_library.dart';
import '../services/analytics_service.dart';
import '../services/ble_connection_state.dart';
import '../services/ble_heart_rate_service.dart';
import '../services/ble_cadence_service.dart';
import '../services/health_bridge_service.dart';
import '../services/hr_session.dart';
import '../utils/hr_analytics.dart';
import '../utils/elevation_gain.dart';
import '../utils/gap_calculator.dart';
import '../services/run_ingestion_service.dart';
import '../services/screen_awake.dart';
import '../models/run_weather.dart';
import '../services/weather_service.dart';
import '../theme/app_colors.dart';
import '../config/map_config.dart';
import '../utils/map_tile_support.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import '../utils/run_title.dart';
import 'run_celebration_screen.dart';
import '../services/user_name_service.dart';
import '../utils/plan_access.dart';
import '../utils/unit_utils.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/map_attribution.dart';
import '../widgets/run_map_heading.dart';
import '../widgets/run_stat_row.dart';
import '../utils/map_heading.dart';

enum RunMode { warmup, mainSet, cooldown }

enum RunState { ready, running, paused }

enum PermissionStatus {
  granted,
  denied,
  deniedForever,
  serviceDisabled,
  checking,
}

class RunScreen extends StatefulWidget {
  final message.CoachMessage? activeCoachMessage;
  final VoidCallback? onWorkoutCompleted;

  /// The plan slot this run fulfils, when started from a scheduled workout.
  /// Null for ad-hoc / free runs (bottom-nav quick start) — see
  /// [ScheduledWorkoutContext]. Drives the in-run step HUD and the completion
  /// link written on save.
  final ScheduledWorkoutContext? scheduledContext;

  /// Incremented by the shell when the Coach tab's "Free Run" button is tapped.
  /// While this screen is in the ready state, a bump starts an unguided run.
  final ValueNotifier<int>? freeRunSignal;

  /// Fired whenever tracking starts/stops (i.e. [RunState] crosses in or out
  /// of [RunState.ready]), so the root shell can disable swipe-to-switch-tabs
  /// while a run is actually in progress — a horizontal swipe over the live
  /// map must pan the map, not flip to another tab.
  final ValueChanged<bool>? onTrackingActiveChanged;

  /// Whether the Record tab is the visible page of the root shell. The
  /// pre-run GPS warm-up only runs while this is true (the tab stays alive
  /// off-screen). Defaults to true for standalone use.
  final bool isTabActive;

  const RunScreen({
    super.key,
    this.activeCoachMessage,
    this.onWorkoutCompleted,
    this.scheduledContext,
    this.freeRunSignal,
    this.onTrackingActiveChanged,
    this.isTabActive = true,
  });

  @override
  State<RunScreen> createState() => _RunScreenState();
}

class _RunScreenState extends State<RunScreen>
    with
        WidgetsBindingObserver,
        TickerProviderStateMixin,
        AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  RunState _runState = RunState.ready;

  void _notifyTrackingActive() {
    widget.onTrackingActiveChanged?.call(_runState != RunState.ready);
  }

  PermissionStatus _permissionStatus = PermissionStatus.checking;

  int _seconds = 0;

  /// Wall-clock instant up to which [_seconds] has been accounted for while
  /// running; null when not running. [_seconds] is derived from this rather
  /// than by counting timer ticks, because ticks are suspended while the
  /// screen is off / app is backgrounded but GPS keeps adding distance —
  /// which stamped km splits and track samples with a lagging clock.
  DateTime? _clockMark;

  /// Folds whole seconds elapsed on the wall clock since [_clockMark] into
  /// [_seconds], keeping the sub-second remainder. Call before reading
  /// [_seconds] anywhere that can run while ticks are suspended.
  void _syncClock() {
    final mark = _clockMark;
    if (mark == null) return;
    final whole = DateTime.now().difference(mark).inSeconds;
    if (whole > 0 && whole < 86400) {
      _seconds += whole;
      _clockMark = mark.add(Duration(seconds: whole));
    }
  }

  double _distance = 0.0;
  double _pendingDistance = 0.0;
  Timer? _timer;
  StreamSubscription<Position>? _positionStream;
  Position? _lastPosition;

  /// Pre-run GPS warm-up: open only while this tab is visible, the app is
  /// foregrounded and the screen is ready with permission.
  late final GpsWarmupGate _warmup = GpsWarmupGate(
    openStream: () => Geolocator.getPositionStream(
      locationSettings: GpsWarmupGate.locationSettings,
    ),
    onPosition: _onWarmupPosition,
    onError: (e) => debugPrint('Warmup GPS error: $e'),
    tabActive: widget.isTabActive,
  );

  /// One tile provider for the life of this screen (not one per rebuild).
  final OwnedNetworkTileProvider _tileProvider = OwnedNetworkTileProvider();

  /// A failed tile is reported once per session, not once per tile.
  final TileErrorReporter _tileErrors = TileErrorReporter(
    (error, stack) => FirebaseCrashlytics.instance.recordError(
      error,
      stack,
      reason: 'maptiler_tile_load_failed',
      fatal: false,
    ),
  );

  final PaceEngine _paceEngine = PaceEngine();
  PaceSnapshot _paceSnapshot = PaceSnapshot(
    currentPaceSecondsPerKm: 0,
    smoothedPaceSecondsPerKm: 0,
    averagePaceSecondsPerKm: 0,
    isStale: false,
    isGpsSpeed: false,
    timestamp: DateTime.now(),
  );

  final MapController _mapController = MapController();
  final List<LatLng> _routePoints = [];
  LatLng? _currentLocation;
  bool _userHasPannedMap = false;

  // ── Heading-up map ────────────────────────────────────────────────────────
  // A per-frame ticker eases the heading, the dot position and the camera, so
  // the map turns smoothly instead of stepping once per GPS fix.

  /// Where the dot sits on the map, as a fraction of the map height from the
  /// top (the camera centre is shifted ahead so you see more road in front).
  static const double _dotScreenFraction = 0.62;

  /// Seconds for the heading-up / north-up rotation blend.
  static const double _orientBlendSeconds = 0.6;

  final HeadingSmoother _headingSmoother = HeadingSmoother();
  final ValueNotifier<MapHeadingFrame?> _mapFrame = ValueNotifier(null);
  StreamSubscription<CompassEvent>? _compassSub;
  DateTime? _lastCompassAt;
  DateTime? _lastCourseAt;
  Ticker? _mapTicker;
  Duration _lastMapTick = Duration.zero;
  bool _mapReady = false;
  bool _northUp = false;

  /// 1 = heading-up, 0 = north-up; moves linearly, eased when applied.
  double _orientBlend = 1.0;
  double _shownHeading = 0.0;
  LatLng? _displayPos;
  LatLng? _fixPos;
  DateTime _fixAt = DateTime.now();
  double _fixEastMps = 0.0;
  double _fixNorthMps = 0.0;
  LatLng? _lastFollowCenter;
  LatLng? _lastAppliedCenter;
  double _lastAppliedRotation = double.nan;
  // Pointer bookkeeping so a pinch is never mistaken for a drag: the first
  // finger of a pinch lands slightly before the second and would otherwise
  // look like a one-finger pan and pause following.
  int _pointersDown = 0;
  bool _multiTouchGesture = false;
  double _dragTravel = 0.0;
  static const double _dragPauseThreshold = 10.0;

  /// True right after follow resumes: the map turns back to the heading over
  /// a fraction of a second instead of snapping.
  bool _easeRotationBack = false;
  final _kalmanLat = _KalmanFilter();
  final _kalmanLng = _KalmanFilter();

  bool _voiceCoachingEnabled = false;
  int _lastAnnouncedKm = 0;

  // ── Splits (main-set phase only, matches saved distance/duration) ──
  final List<Map<String, dynamic>> _splits = [];
  int _lastSplitKm = 0;

  // ── Wall-clock elapsed time (incl. pauses) — never cancelled on pause,
  // unlike `_timer`/`_seconds` which are effectively "moving time". ───────
  int _elapsedSeconds = 0;
  Timer? _elapsedTimer;

  // ── Fine-grained time-series for pace-trend/elevation/HR/cadence charts,
  // main-set phase only, same scoping as elevation gain/splits. ──────────
  final List<Map<String, dynamic>> _trackSamples = [];
  int _lastTrackSampleT = 0;
  double _lastTrackSampleD = 0;

  // ── Live vitals: real BLE/Health Connect/HealthKit data only, never
  // estimated. Null fields simply mean "no source connected". ────────────
  // HR validation, freshness and avg/peak live in HrSession (see
  // services/hr_session.dart); it only counts readings while [_isCountingHr].
  final HrSession _hrSession = HrSession();
  int? _latestCadence;
  int? _peakCadenceSeen;
  final List<int> _cadenceSamplesForAvg = [];
  StreamSubscription<int>? _hrSub;
  StreamSubscription<BleConnectionState>? _hrConnSub;
  StreamSubscription<int>? _cadenceSub;
  Timer? _healthPollTimer;

  DateTime? _lastGPSUpdate;
  Timer? _gpsMonitorTimer;
  bool _isGPSSignalLost = false;

  // ignore: unused_field
  DateTime? _backgroundTime;
  // ignore: unused_field
  bool _wasRunningBeforeBackground = false;
  DateTime? _runStartTime;

  /// Weather lookup kicked off when the run begins (cache-first, so normally no
  /// extra request after the pre-run briefing). Awaited - briefly - at save.
  Future<WeatherSnapshot?>? _startWeatherFetch;

  String _distanceUnit = 'km';

  bool _isFirstRun = true;
  bool _showRunTypeChoice = false;
  bool _isFreeRun = false;
  bool _workoutReadyToStart = false;
  message.CoachMessage? _activeCoachMessage;

  // ── Start countdown ─────────────────────────────────────────────────────────
  bool _showCountdown = false;
  int _countdownIndex = 0;
  Timer? _countdownTimer;
  Completer<void>? _countdownCompleter;
  static const List<String> _countdownSteps = ['3', '2', '1', 'GO!'];

  // ── Phase management ────────────────────────────────────────────────────────
  RunMode _currentPhase = RunMode.warmup;
  int _mainPhaseStartSeconds = 0;
  double _mainPhaseStartDistanceM = 0.0;
  int _cooldownPhaseStartSeconds = 0;
  double _cooldownPhaseStartDistanceM = 0.0;
  bool _phaseMilestoneReached = false;

  double _capturedMainDistanceM = 0.0;
  int _capturedMainSeconds = 0;
  String _capturedMainPace = '--:--';
  List<LatLng> _capturedMainRoute = [];

  static const int _warmupCooldownDurationSeconds = 600; // 10 min

  // ── Scheduled-workout step HUD (manual advance) ───────────────────────────
  /// 0-based index into [ScheduledWorkoutContext.blocks]. Advanced only by the
  /// "Next Step" button — no GPS auto-advance.
  int _stepIndex = 0;

  /// Main-phase distance ([_phaseDistanceM] while in [RunMode.mainSet]) at the
  /// moment the current step started — lets the foreground notification show
  /// an estimated remaining distance for the active step.
  double _stepStartDistanceM = 0.0;

  /// Periodically pushes distance/pace/step state to SharedPreferences so the
  /// foreground-service isolate ([RunTrackingTaskHandler]) can render it in
  /// the live notification. Throttled to match the isolate's own 5s poll.
  Timer? _notifSyncTimer;

  ScheduledWorkoutContext? get _sched => widget.scheduledContext;

  bool get _hasStructuredSteps =>
      !_isFreeRun && (_sched?.hasStructuredSteps ?? false);

  void _advanceStep() {
    final blocks = _sched?.blocks;
    if (blocks == null || _stepIndex >= blocks.length - 1) return;
    HapticFeedback.selectionClick();
    setState(() {
      _stepIndex++;
      _stepStartDistanceM = _phaseDistanceM;
    });
    _syncForegroundNotificationState();
  }

  static String _blockTypeLabel(BlockType t) => switch (t) {
    BlockType.warmup => 'Warm-up',
    BlockType.cooldown => 'Cool-down',
    BlockType.recovery => 'Recovery',
    BlockType.main => 'Interval',
  };

  /// Pushes the latest distance/pace/step snapshot to SharedPreferences for
  /// the foreground-service notification to pick up on its next poll.
  Future<void> _syncForegroundNotificationState() async {
    if (_runState == RunState.ready) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'run_state',
        _runState == RunState.paused ? 'paused' : 'running',
      );
      await prefs.setString('distance_unit', _distanceUnit);
      final pace = _paceSnapshot.smoothedPaceSecondsPerKm > 0
          ? _paceSnapshot.smoothedPaceSecondsPerKm.round()
          : 0;
      await prefs.setInt('rolling_pace_sec_per_km', pace);

      if (_hasStructuredSteps) {
        final blocks = _sched!.blocks;
        final idx = _stepIndex.clamp(0, blocks.length - 1);
        final block = blocks[idx];
        await prefs.setInt('step_index', idx);
        await prefs.setInt('step_total', blocks.length);
        await prefs.setString(
          'step_label',
          block.label ?? _blockTypeLabel(block.type),
        );
        await prefs.setBool('step_is_rpe', block.isRpeOnly);
        if (block.isRpeOnly) {
          await prefs.remove('step_target_min');
          await prefs.remove('step_target_max');
        } else {
          await prefs.setInt('step_target_min', block.paceMinSecondsPerKm);
          await prefs.setInt('step_target_max', block.paceMaxSecondsPerKm);
        }
        final remainingM =
            (block.totalDistanceKm * 1000) -
            (_phaseDistanceM - _stepStartDistanceM);
        await prefs.setDouble(
          'step_remaining_m',
          remainingM < 0 ? 0 : remainingM,
        );
      } else {
        await prefs.remove('step_total');
        await prefs.remove('step_label');
        await prefs.remove('step_target_min');
        await prefs.remove('step_target_max');
        await prefs.remove('step_remaining_m');
      }
    } catch (e) {
      debugPrint('Error syncing notification state: $e');
    }
  }

  void _startNotifSyncTimer() {
    _notifSyncTimer?.cancel();
    _syncForegroundNotificationState();
    _notifSyncTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _syncForegroundNotificationState(),
    );
  }

  void _onForegroundTaskData(Object data) {
    if (data is! Map) return;
    switch (data['action']) {
      case 'pause_resume':
        if (_runState == RunState.running) {
          _pauseTracking();
        } else if (_runState == RunState.paused) {
          _resumeTracking();
        }
        _syncForegroundNotificationState();
        break;
      case 'next_step':
        if (_hasStructuredSteps) _advanceStep();
        break;
    }
  }

  // ── Resolved workout helpers ──────────────────────────────────────────────
  ResolvedWorkout? get _workout =>
      _isFreeRun ? null : _activeCoachMessage?.resolvedWorkout;

  bool get _hasWarmup =>
      (_activeCoachMessage?.hasWarmupCooldown ?? false) &&
      (_workout?.blocks.any((b) => b.type == BlockType.warmup) ?? false);

  bool get _hasCooldown =>
      (_activeCoachMessage?.hasWarmupCooldown ?? false) &&
      (_workout?.blocks.any((b) => b.type == BlockType.cooldown) ?? false);

  bool get _isLastPhase =>
      _currentPhase == RunMode.cooldown ||
      (_currentPhase == RunMode.mainSet && !_hasCooldown);

  int get _phaseElapsedSeconds {
    switch (_currentPhase) {
      case RunMode.warmup:
        return _seconds;
      case RunMode.mainSet:
        return _seconds - _mainPhaseStartSeconds;
      case RunMode.cooldown:
        return _seconds - _cooldownPhaseStartSeconds;
    }
  }

  double get _phaseDistanceM {
    switch (_currentPhase) {
      case RunMode.warmup:
        return _distance;
      case RunMode.mainSet:
        return _distance - _mainPhaseStartDistanceM;
      case RunMode.cooldown:
        return _distance - _cooldownPhaseStartDistanceM;
    }
  }

  int get _phaseCountdownSeconds {
    if (_currentPhase == RunMode.mainSet) return 0;
    return (_warmupCooldownDurationSeconds - _phaseElapsedSeconds).clamp(
      0,
      _warmupCooldownDurationSeconds,
    );
  }

  /// Total distance of work blocks in meters (the main set target).
  double? get _mainTargetDistanceM {
    final workBlocks = _workout?.blocks.where((b) => b.type == BlockType.main);
    if (workBlocks == null) return null;
    double total = 0;
    for (final b in workBlocks) {
      total += b.totalDistanceKm * 1000;
    }
    return total > 0 ? total : null;
  }

  /// Target pace range for the main set — extracted from work blocks.
  /// Used by TargetPaceIndicator widget.
  message.PaceRange? get _targetPaceRange {
    if (_currentPhase != RunMode.mainSet) return null;
    final workBlocks = _workout?.blocks.where((b) => b.type == BlockType.main);
    if (workBlocks == null) return null;
    final nonRpe = workBlocks.where((b) => !b.isRpeOnly);
    if (nonRpe.isEmpty) return null;
    final fastest = nonRpe
        .map((b) => b.paceMinSecondsPerKm)
        .reduce((a, b) => a < b ? a : b);
    final slowest = nonRpe
        .map((b) => b.paceMaxSecondsPerKm)
        .reduce((a, b) => a > b ? a : b);

    final intent = _activeCoachMessage?.workoutIntent;
    if ((intent == WorkoutIntent.aerobicBase ||
            intent == WorkoutIntent.endurance) &&
        (slowest - fastest) >= 30) {
      final ceiling = (fastest / 5).round() * 5;
      return message.PaceRange(
        minSecondsPerKm: ceiling,
        maxSecondsPerKm: slowest,
      );
    }

    return message.PaceRange(
      minSecondsPerKm: fastest,
      maxSecondsPerKm: slowest,
    );
  }

  String get _phaseName {
    if (_isFreeRun) return 'FREE RUN';
    switch (_currentPhase) {
      case RunMode.warmup:
        return 'WARMUP';
      case RunMode.mainSet:
        return 'MAIN SET';
      case RunMode.cooldown:
        return 'COOLDOWN';
    }
  }

  Color get _phaseColor {
    final c = context.colors;
    switch (_currentPhase) {
      case RunMode.warmup:
        return c.success;
      case RunMode.mainSet:
        return c.accent;
      case RunMode.cooldown:
        return c.workoutLong;
    }
  }

  /// Readable text/icon color on top of [_phaseColor] — the phase colors span
  /// near-black (light theme main set) to near-white (dark theme main set).
  Color get _onPhaseColor =>
      ThemeData.estimateBrightnessForColor(_phaseColor) == Brightness.dark
      ? Colors.white
      : Colors.black87;

  String get _milestoneHint {
    switch (_currentPhase) {
      case RunMode.warmup:
        return 'Warmup done — tap Next for Main Set';
      case RunMode.mainSet:
        return _isLastPhase
            ? 'Run done — tap Finish'
            : 'Main set done — tap Next for Cooldown';
      case RunMode.cooldown:
        return 'Cooldown done — tap Finish';
    }
  }

  @override
  void didUpdateWidget(RunScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isTabActive != oldWidget.isTabActive) {
      _warmup.setTabActive(widget.isTabActive);
      if (widget.isTabActive &&
          _permissionStatus == PermissionStatus.granted &&
          _currentLocation == null) {
        _getCurrentLocation();
      }
    }
    if (widget.activeCoachMessage != oldWidget.activeCoachMessage &&
        _runState == RunState.ready) {
      setState(() => _activeCoachMessage = widget.activeCoachMessage);
    }
  }

  @override
  void initState() {
    super.initState();
    _activeCoachMessage = widget.activeCoachMessage;
    WidgetsBinding.instance.addObserver(this);
    _currentPhase = _hasWarmup ? RunMode.warmup : RunMode.mainSet;
    _distanceUnit = UnitUtils.useMilesNotifier.value ? 'miles' : 'km';
    UnitUtils.useMilesNotifier.addListener(_onUnitPrefChanged);
    widget.freeRunSignal?.addListener(_onExternalFreeRun);
    FlutterForegroundTask.addTaskDataCallback(_onForegroundTaskData);
    _loadSettings();
    _checkPermissions();
    _startCompassTracking();
    _mapTicker = createTicker(_onMapTick)..start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
        _handleAppBackground();
        break;
      case AppLifecycleState.resumed:
        _handleAppForeground();
        break;
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        break;
    }
  }

  void _handleAppBackground() {
    debugPrint('App going to background');
    _warmup.setForeground(false);
    _wasRunningBeforeBackground = _runState == RunState.running;
    _backgroundTime = DateTime.now();
    if (_runState == RunState.running) {
      _timer?.cancel();
      _timer = null;
      _gpsMonitorTimer?.cancel();
      _gpsMonitorTimer = null;
    }
  }

  void _handleAppForeground() async {
    debugPrint('App returning to foreground');
    if (!mounted) return;
    _warmup.setForeground(true);
    if (_runStartTime != null && _runState == RunState.running) {
      setState(_syncClock);
      _resumeTimersAfterBackground();
    }
    _backgroundTime = null;
    _wasRunningBeforeBackground = false;
    if (_permissionStatus == PermissionStatus.granted &&
        _currentLocation == null) {
      _getCurrentLocation();
    }
  }

  void _resumeTimersAfterBackground() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted && _runState == RunState.running) {
        setState(() {
          _syncClock();
          _paceSnapshot = _paceEngine.tick(_seconds);
        });
        _checkPhaseMilestone();
      }
    });
    _startGPSMonitoring();
  }

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? historyJson = prefs.getString('run_history');
      _voiceCoachingEnabled = prefs.getBool('voice_coaching') ?? false;
      await AudioCueService.instance.initialize(enabled: _voiceCoachingEnabled);
      if (mounted) {
        setState(() {
          _isFirstRun = (historyJson == null || historyJson.isEmpty);
        });
      }
    } catch (e) {
      debugPrint('Error loading settings: $e');
    }
  }

  void _onUnitPrefChanged() {
    if (mounted) {
      setState(
        () => _distanceUnit = UnitUtils.useMilesNotifier.value ? 'miles' : 'km',
      );
    }
    _syncForegroundNotificationState();
  }

  void _startCompassTracking() {
    final events = FlutterCompass.events;
    if (events == null) return;
    _compassSub = events.listen((event) {
      // headingForCameraMode is the azimuth for a phone held upright, which is
      // how it is carried while running; fall back to the flat heading.
      final heading = event.headingForCameraMode ?? event.heading;
      if (heading == null) return;
      final now = DateTime.now();
      final last = _lastCompassAt;
      _lastCompassAt = now;
      final dt = last == null
          ? 0.05
          : now.difference(last).inMicroseconds / 1e6;
      _headingSmoother.addCompass(heading, dt);
    }, onError: (_) {});
  }

  /// Feeds the GPS course to the heading smoother (it corrects compass bias
  /// while running and is the only source on phones with no compass).
  void _feedGpsCourse(Position position) {
    final now = DateTime.now();
    final last = _lastCourseAt;
    _lastCourseAt = now;
    final dt = last == null ? 1.0 : now.difference(last).inMicroseconds / 1e6;
    final valid = position.heading >= 0 && position.speed >= 0.5;
    _headingSmoother.addGpsCourse(
      valid ? position.heading : null,
      position.speed,
      dt,
    );
  }

  /// Records the latest GPS fix for the map ticker: the dot is eased toward it
  /// and extrapolated along the current course until the next fix arrives.
  void _registerFix(LatLng point, Position position) {
    _fixPos = point;
    _fixAt = DateTime.now();
    if (position.heading >= 0 && position.speed >= 0.5) {
      final rad = position.heading * math.pi / 180;
      _fixEastMps = math.sin(rad) * position.speed;
      _fixNorthMps = math.cos(rad) * position.speed;
    } else {
      _fixEastMps = 0;
      _fixNorthMps = 0;
    }
    final anchor = _lastFollowCenter;
    if (_userHasPannedMap &&
        anchor != null &&
        Geolocator.distanceBetween(
              anchor.latitude,
              anchor.longitude,
              point.latitude,
              point.longitude,
            ) >
            100 &&
        mounted) {
      _resumeFollow();
    }
  }

  /// Runs every frame: eases heading, dot position and camera, then applies
  /// one combined move + rotate to the map.
  void _onMapTick(Duration elapsed) {
    final dt = ((elapsed - _lastMapTick).inMicroseconds / 1e6)
        .clamp(0.0, 0.1)
        .toDouble();
    _lastMapTick = elapsed;
    if (dt <= 0 || !_mapReady || !mounted) return;
    final fix = _fixPos ?? _currentLocation;
    if (fix == null) return;

    final heading = _headingSmoother.update(dt);
    if (heading != null) _shownHeading = heading;
    final signedHeading = wrapDegrees(_shownHeading);

    final blendTarget = _northUp ? 0.0 : 1.0;
    final step = dt / _orientBlendSeconds;
    if (_orientBlend < blendTarget) {
      _orientBlend = math.min(blendTarget, _orientBlend + step);
    } else if (_orientBlend > blendTarget) {
      _orientBlend = math.max(blendTarget, _orientBlend - step);
    }
    final k = smoothstep01(_orientBlend);
    final targetRotation = -k * signedHeading;
    // While the runner has dragged the map away, rotation is frozen so the map
    // does not turn under their finger. When following resumes it eases back.
    final rotationStep = resolveMapRotation(
      target: targetRotation,
      last: _lastAppliedRotation.isNaN ? null : _lastAppliedRotation,
      panned: _userHasPannedMap,
      easingBack: _easeRotationBack,
      dtSeconds: dt,
    );
    final mapRotation = rotationStep.rotation;
    _easeRotationBack = rotationStep.easingBack;

    final age = (DateTime.now().difference(_fixAt).inMicroseconds / 1e6)
        .clamp(0.0, 1.2)
        .toDouble();
    final predicted = deadReckon(
      fix,
      eastMps: _fixEastMps,
      northMps: _fixNorthMps,
      seconds: age,
    );
    final shown = _displayPos ?? predicted;
    final a = 1 - math.exp(-dt / 0.25);
    final pos = LatLng(
      shown.latitude + (predicted.latitude - shown.latitude) * a,
      shown.longitude + (predicted.longitude - shown.longitude) * a,
    );
    _displayPos = pos;

    try {
      final camera = _mapController.camera;
      if (!_userHasPannedMap) {
        final height = camera.nonRotatedSize.y;
        var center = pos;
        if (height > 0 && height < 5000) {
          final offsetM =
              (_dotScreenFraction - 0.5) *
              height *
              metersPerPixel(pos.latitude, camera.zoom);
          center = offsetLatLng(pos, normalizeDegrees(-mapRotation), offsetM);
        }
        final last = _lastAppliedCenter;
        final moved =
            last == null ||
            (last.latitude - center.latitude).abs() > 1e-9 ||
            (last.longitude - center.longitude).abs() > 1e-9;
        final turned = (_lastAppliedRotation - mapRotation).abs() > 0.01;
        if (moved || turned || _lastAppliedRotation.isNaN) {
          _mapController.moveAndRotate(center, camera.zoom, mapRotation);
          _lastAppliedCenter = center;
          _lastAppliedRotation = mapRotation;
        }
        _lastFollowCenter = pos;
      }
    } catch (_) {
      return;
    }

    final prev = _mapFrame.value;
    // Where a world bearing lands on screen = bearing + map rotation.
    final beam = wrapDegrees(signedHeading + mapRotation);
    if (prev == null ||
        prev.northUp != _northUp ||
        (prev.mapRotation - mapRotation).abs() > 0.01 ||
        (prev.beamAngle - beam).abs() > 0.01 ||
        prev.position != pos) {
      _mapFrame.value = MapHeadingFrame(
        position: pos,
        mapRotation: mapRotation,
        beamAngle: beam,
        topBearing: normalizeDegrees(-mapRotation),
        northUp: _northUp,
      );
    }
  }

  /// Resumes following the runner after a pause (re-center, or running 100 m
  /// away). Rotation eases back to the heading rather than snapping.
  void _resumeFollow() {
    _easeRotationBack = true;
    if (mounted) {
      setState(() => _userHasPannedMap = false);
    } else {
      _userHasPannedMap = false;
    }
  }

  void _toggleMapOrientation() {
    HapticFeedback.selectionClick();
    setState(() => _northUp = !_northUp);
  }

  Future<void> _initForegroundTask() async {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'run_tracker_channel',
        channelName: 'Run Tracking',
        channelDescription: 'Notification for active run tracking',
        onlyAlertOnce: true,
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(5000),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        allowWakeLock: false,
        allowWifiLock: false,
      ),
    );
  }

  Future<void> _startForegroundTask() async {
    if (await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.startService(
      serviceId: 256,
      notificationTitle: 'Endura · Run in progress',
      notificationText: 'tracking distance and pace',
      notificationButtons: const [
        NotificationButton(id: 'pause_resume', text: 'Pause'),
      ],
      callback: startCallback,
    );
  }

  Future<void> _stopForegroundTask() async {
    _notifSyncTimer?.cancel();
    _notifSyncTimer = null;
    await FlutterForegroundTask.stopService();
  }

  double _convertDistance(double meters) {
    double km = meters / 1000;
    if (_distanceUnit == 'miles') return km * 0.621371;
    return km;
  }

  String _getDistanceLabel() => _distanceUnit == 'miles' ? 'mi' : 'km';

  String _displayPace(double paceSecondsPerKm) {
    if (paceSecondsPerKm <= 0 ||
        paceSecondsPerKm.isInfinite ||
        paceSecondsPerKm.isNaN) {
      return '--:--';
    }
    final displaySeconds = UnitUtils.displayPaceSeconds(
      paceSecondsPerKm,
      _distanceUnit == 'miles',
    );
    if (displaySeconds > 5999) return '99:59';
    return UnitUtils.formatSeconds(displaySeconds.round());
  }

  Future<void> _checkPermissions() async {
    if (!mounted) return;
    setState(() => _permissionStatus = PermissionStatus.checking);
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted)
          setState(() => _permissionStatus = PermissionStatus.serviceDisabled);
        return;
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        if (mounted)
          setState(() => _permissionStatus = PermissionStatus.denied);
        return;
      }
      if (permission == LocationPermission.deniedForever) {
        if (mounted)
          setState(() => _permissionStatus = PermissionStatus.deniedForever);
        return;
      }
      if (mounted) {
        setState(() => _permissionStatus = PermissionStatus.granted);
        _getCurrentLocation();
      }
    } catch (e) {
      debugPrint('Error checking permissions: $e');
      if (mounted) setState(() => _permissionStatus = PermissionStatus.denied);
    }
  }

  Future<void> _requestPermission() async {
    if (_permissionStatus == PermissionStatus.deniedForever) {
      bool opened = await Geolocator.openAppSettings();
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Can\'t open settings. Please turn on location yourself.',
            ),
            backgroundColor: context.colors.workoutTempo,
          ),
        );
      }
      return;
    }
    if (_permissionStatus == PermissionStatus.serviceDisabled) {
      bool opened = await Geolocator.openLocationSettings();
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Can\'t open settings. Please turn on location yourself.',
            ),
            backgroundColor: context.colors.workoutTempo,
          ),
        );
      }
      await Future.delayed(const Duration(seconds: 1));
      _checkPermissions();
      return;
    }
    try {
      LocationPermission permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        if (mounted)
          setState(() => _permissionStatus = PermissionStatus.denied);
        return;
      }
      if (permission == LocationPermission.deniedForever) {
        if (mounted)
          setState(() => _permissionStatus = PermissionStatus.deniedForever);
        return;
      }
      if (mounted) {
        setState(() => _permissionStatus = PermissionStatus.granted);
        _getCurrentLocation();
      }
    } catch (e) {
      debugPrint('Error requesting permission: $e');
    }
  }

  Future<void> _getCurrentLocation() async {
    if (_permissionStatus != PermissionStatus.granted) return;
    _startGpsWarmup();
    try {
      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      if (mounted) {
        setState(() {
          _currentLocation = LatLng(position.latitude, position.longitude);
          if (_runState == RunState.ready) _warmupAccuracyM = position.accuracy;
        });
      }
    } catch (e) {
      debugPrint('Error getting current location: $e');
    }
  }

  void _startGpsWarmup() => _warmup.setEnabled(true);

  /// Accuracy (metres) of the latest warm-up fix, null until we have one.
  /// Drives the "Finding GPS… / GPS ready" pill above Start.
  double? _warmupAccuracyM;

  _GpsReadiness get _gpsReadiness {
    final acc = _warmupAccuracyM;
    if (acc == null || acc <= 0 || acc > 60) return _GpsReadiness.searching;
    return acc <= 20 ? _GpsReadiness.ready : _GpsReadiness.weak;
  }

  void _onWarmupPosition(Position position) {
    if (mounted && _runState == RunState.ready) {
      final newLoc = LatLng(position.latitude, position.longitude);
      setState(() {
        _currentLocation = newLoc;
        _warmupAccuracyM = position.accuracy;
      });
      _registerFix(newLoc, position);
    }
  }

  void _stopGpsWarmup() => _warmup.setEnabled(false);

  Future<bool?> _confirmStartWithoutGps() {
    final weak = _gpsReadiness == _GpsReadiness.weak;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          weak ? 'GPS signal is weak' : 'GPS not ready yet',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Your distance and pace may be off until we get a strong signal. '
          'Waiting a few seconds in the open usually helps.',
          style: TextStyle(fontSize: 14, color: context.colors.textSecondary),
        ),
        actions: [
          TextButton(
            key: const Key('run-gps-wait'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Wait',
              style: TextStyle(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          TextButton(
            key: const Key('run-gps-start-anyway'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              'Start anyway',
              style: TextStyle(
                color: context.colors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGpsReadinessPill() {
    final c = context.colors;
    final readiness = _gpsReadiness;
    final (String label, Color color) = switch (readiness) {
      _GpsReadiness.ready => ('GPS ready', c.success),
      // Amber for "usable but not great" — same amber as the tempo token.
      _GpsReadiness.weak => ('Weak GPS signal', c.workoutTempo),
      _GpsReadiness.searching => ('Finding GPS…', c.textSecondary),
    };
    return Semantics(
      liveRegion: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        key: const Key('run-gps-pill'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: c.surface.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (readiness == _GpsReadiness.searching)
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: color,
                ),
              )
            else
              Icon(PhosphorIconsFill.gpsFix, size: 14, color: color),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _startTracking() async {
    if (_runState != RunState.ready) return;
    if (_permissionStatus != PermissionStatus.granted) {
      _requestPermission();
      return;
    }

    // Starting before GPS has a good fix means the first stretch of distance
    // and pace can be off — say so, but let the runner decide.
    if (_gpsReadiness != _GpsReadiness.ready) {
      final startAnyway = await _confirmStartWithoutGps();
      if (startAnyway != true || !mounted || _runState != RunState.ready) {
        return;
      }
    }

    await _runCountdown();
    if (!mounted || _runState != RunState.ready) return;
    await _executeStartTracking();
  }

  Future<void> _runCountdown() {
    _countdownCompleter = Completer<void>();
    setState(() {
      _showCountdown = true;
      _countdownIndex = 0;
    });
    HapticFeedback.lightImpact();
    _countdownTimer = Timer.periodic(const Duration(milliseconds: 800), (
      timer,
    ) {
      if (_countdownIndex >= _countdownSteps.length - 1) {
        _completeCountdown();
      } else if (mounted) {
        setState(() => _countdownIndex++);
        HapticFeedback.lightImpact();
      }
    });
    return _countdownCompleter!.future;
  }

  void _completeCountdown() {
    final wasCounting = _countdownTimer != null || _showCountdown;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (mounted) setState(() => _showCountdown = false);
    if (wasCounting) HapticFeedback.mediumImpact();
    if (_countdownCompleter != null && !_countdownCompleter!.isCompleted) {
      _countdownCompleter!.complete();
    }
  }

  void _skipCountdown() => _completeCountdown();

  Future<void> _executeStartTracking() async {
    _runStartTime = DateTime.now();
    _startWeatherFetch = WeatherService.getCurrentWeather().catchError(
      (_) => null,
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'run_start_time',
        _runStartTime!.millisecondsSinceEpoch,
      );
      await prefs.setInt('background_elapsed_seconds', 0);
      await prefs.setDouble('run_distance_meters', 0.0);
    } catch (e) {
      debugPrint('Error saving start time: $e');
    }

    await _initForegroundTask();
    await _startForegroundTask();
    _stopGpsWarmup();
    // Settings → "Keep screen on during runs" (held while running/paused).
    unawaited(ScreenAwake.holdForRun());

    if (mounted) {
      setState(() {
        _runState = RunState.running;
        _seconds = 0;
        _distance = 0.0;
        _pendingDistance = 0.0;
        _lastPosition = null;
        _kalmanLat.reset();
        _kalmanLng.reset();
        _paceEngine.reset();
        _paceSnapshot = PaceSnapshot(
          currentPaceSecondsPerKm: 0,
          smoothedPaceSecondsPerKm: 0,
          averagePaceSecondsPerKm: 0,
          isStale: false,
          isGpsSpeed: false,
          timestamp: DateTime.now(),
        );
        _routePoints.clear();
        _isGPSSignalLost = false;
        _lastGPSUpdate = DateTime.now();
        _lastFollowCenter = null;
        _userHasPannedMap = false;
        _currentPhase = _hasWarmup ? RunMode.warmup : RunMode.mainSet;
        _mainPhaseStartSeconds = 0;
        _mainPhaseStartDistanceM = 0.0;
        _cooldownPhaseStartSeconds = 0;
        _cooldownPhaseStartDistanceM = 0.0;
        _phaseMilestoneReached = false;
        _stepIndex = 0;
        _stepStartDistanceM = 0.0;
        _capturedMainDistanceM = 0.0;
        _capturedMainSeconds = 0;
        _capturedMainPace = '--:--';
        _capturedMainRoute = [];
        _splits.clear();
        _lastSplitKm = 0;
        _elapsedSeconds = 0;
        _trackSamples.clear();
        _lastTrackSampleT = 0;
        _lastTrackSampleD = 0;
        _hrSession.reset();
        _latestCadence = null;
        _peakCadenceSeen = null;
        _cadenceSamplesForAvg.clear();
      });
      _notifyTrackingActive();
    }
    _startNotifSyncTimer();

    AudioCueService.instance.announceRunStart();
    await Analytics.workoutStarted(
      _activeCoachMessage != null
          ? _resolveWorkoutType(_activeCoachMessage!.workoutIntent)
          : 'free',
    );
    _startGPSMonitoring();
    _startVitalsTracking();

    _clockMark = DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted && _runState == RunState.running) {
        setState(() {
          _syncClock();
          _paceSnapshot = _paceEngine.tick(_seconds);
        });
        _checkPhaseMilestone();
      }
    });

    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted &&
          (_runState == RunState.running || _runState == RunState.paused)) {
        setState(() => _elapsedSeconds++);
      }
    });

    try {
      _positionStream =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.bestForNavigation,
              distanceFilter: 0,
            ),
          ).listen(
            (Position position) {
              if (_runState != RunState.running) return;
              _syncClock();
              _lastGPSUpdate = DateTime.now();
              if (_isGPSSignalLost && mounted)
                setState(() => _isGPSSignalLost = false);
              if (position.accuracy > 60) return;

              if (_lastPosition != null) {
                final timeDelta = position.timestamp
                    .difference(_lastPosition!.timestamp)
                    .inSeconds;
                if (timeDelta > 0) {
                  final quickDistance = Geolocator.distanceBetween(
                    _lastPosition!.latitude,
                    _lastPosition!.longitude,
                    position.latitude,
                    position.longitude,
                  );
                  if (quickDistance / timeDelta > 12.0) return;
                }
              }

              final smoothedLat = _kalmanLat.filter(position.latitude);
              final smoothedLng = _kalmanLng.filter(position.longitude);
              final LatLng newPoint = LatLng(smoothedLat, smoothedLng);

              if (_lastPosition != null) {
                final double distanceInMeters = Geolocator.distanceBetween(
                  _lastPosition!.latitude,
                  _lastPosition!.longitude,
                  position.latitude,
                  position.longitude,
                );

                // Heading is eased per frame by the map ticker; the GPS course
                // only corrects the compass (see HeadingSmoother).
                _feedGpsCourse(position);

                if (mounted &&
                    _runState == RunState.running &&
                    !_isGPSSignalLost) {
                  _pendingDistance += distanceInMeters;
                  if (_pendingDistance >= 1) {
                    final validDistance = _pendingDistance;
                    _pendingDistance = 0;
                    setState(() {
                      _distance += validDistance;
                      _paceSnapshot = _paceEngine.addPoint(
                        GpsPoint(
                          lat: position.latitude,
                          lng: position.longitude,
                          accuracy: position.accuracy,
                          speed: position.speed,
                          timestamp: position.timestamp,
                        ),
                        _distance,
                        _seconds,
                      );
                      _routePoints.add(newPoint);
                      _currentLocation = newPoint;
                    });
                    _registerFix(newPoint, position);
                    SharedPreferences.getInstance().then(
                      (prefs) =>
                          prefs.setDouble('run_distance_meters', _distance),
                    );
                    final kmCompleted = (_distance / 1000).floor();
                    if (kmCompleted > _lastAnnouncedKm && kmCompleted > 0) {
                      _lastAnnouncedKm = kmCompleted;
                      AudioCueService.instance.announceKilometre(
                        kmCompleted: kmCompleted,
                        paceString: _paceSnapshot.formattedAverage,
                        elapsedSeconds: _seconds,
                      );
                    }
                    if (_currentPhase == RunMode.mainSet) {
                      // ── Track-sample capture: every ~15s of phase time or
                      // ~150m of phase distance, whichever first — bounds
                      // sample count for pace-trend/elevation/HR/cadence
                      // charts and feeds Best Efforts. Taken AFTER `_distance`
                      // is updated so `d` and `t` describe the same instant
                      // (capturing before made every `d` lag one GPS step). ──
                      final sampleT = _phaseElapsedSeconds;
                      final sampleD = _phaseDistanceM;
                      if (sampleT - _lastTrackSampleT >= 15 ||
                          sampleD - _lastTrackSampleD >= 150) {
                        _trackSamples.add({
                          't': sampleT,
                          'd': sampleD,
                          'alt': position.altitude,
                          'pace': _paceSnapshot.smoothedPaceSecondsPerKm > 0
                              ? _paceSnapshot.smoothedPaceSecondsPerKm
                              : null,
                          'hr': _hrSession.currentOrNull(DateTime.now()),
                          'cad': _latestCadence,
                        });
                        _lastTrackSampleT = sampleT;
                        _lastTrackSampleD = sampleD;
                      }

                      final phaseKm = (_phaseDistanceM / 1000).floor();
                      if (phaseKm > _lastSplitKm) {
                        _lastSplitKm = phaseKm;
                        _splits.add({
                          'km': phaseKm,
                          'seconds': _phaseElapsedSeconds,
                        });
                      }
                    }
                    _checkPhaseMilestone();
                  } else {
                    setState(() {
                      _currentLocation = newPoint;
                    });
                    _registerFix(newPoint, position);
                  }
                }
              } else {
                if (mounted) {
                  setState(() {
                    _routePoints.add(newPoint);
                    _currentLocation = newPoint;
                    _mapController.move(newPoint, 16.0);
                    _displayPos = newPoint;
                    _lastFollowCenter = newPoint;
                  });
                  _registerFix(newPoint, position);
                }
              }
              _lastPosition = position;
            },
            onError: (error) {
              debugPrint('GPS error: ${error.toString()}');
              if (mounted && !_isGPSSignalLost)
                setState(() => _isGPSSignalLost = true);
            },
            cancelOnError: false,
          );
    } catch (e) {
      debugPrint('Error starting position stream: $e');
    }
  }

  void _startGPSMonitoring() {
    _gpsMonitorTimer?.cancel();
    _gpsMonitorTimer = Timer.periodic(const Duration(seconds: 2), (timer) {
      if (_runState != RunState.running) {
        timer.cancel();
        return;
      }
      if (_lastGPSUpdate != null) {
        final secondsSinceLastUpdate = DateTime.now()
            .difference(_lastGPSUpdate!)
            .inSeconds;
        if (secondsSinceLastUpdate > 10 && !_isGPSSignalLost && mounted)
          setState(() => _isGPSSignalLost = true);
      }
    });
  }

  /// Subscribes to whatever live HR/cadence sources are available for this
  /// run — BLE first, falling back to a coarse Health Connect/HealthKit poll
  /// for HR only if no BLE monitor connects within a few seconds. Never
  /// estimates a value: fields stay null when nothing is connected.
  /// HR counts toward avg/peak only while running in the main set — the same
  /// window as distance, pace and the track samples (not warmup, cooldown or
  /// a pause).
  bool get _isCountingHr =>
      _runState == RunState.running && _currentPhase == RunMode.mainSet;

  void _startVitalsTracking() {
    _hrSub?.cancel();
    _hrSub = BleHeartRateService.instance.bpmStream.listen((bpm) {
      _hrSession.onReading(
        bpm,
        DateTime.now(),
        source: HrSourceKind.ble,
        counting: _isCountingHr,
      );
      _healthPollTimer?.cancel();
      _healthPollTimer = null;
    });

    // A dropped strap must not keep feeding its last bpm into samples.
    _hrConnSub?.cancel();
    _hrConnSub = BleHeartRateService.instance.connectionStream.listen((state) {
      if (state == BleConnectionState.disconnected) {
        _hrSession.invalidateCurrent(HrSourceKind.ble);
      }
    });

    _cadenceSub?.cancel();
    _cadenceSub = BleCadenceService.instance.cadenceStream.listen((spm) {
      _latestCadence = spm;
      _peakCadenceSeen = _peakCadenceSeen == null
          ? spm
          : (spm > _peakCadenceSeen! ? spm : _peakCadenceSeen);
      _cadenceSamplesForAvg.add(spm);
    });

    BleHeartRateService.instance.reconnectToLastKnownDevice();
    BleCadenceService.instance.reconnectToLastKnownDevice();

    Future.delayed(const Duration(seconds: 5), () {
      if (!mounted || _runState != RunState.running) return;
      if (BleHeartRateService.instance.lastBpm != null) return;
      _healthPollTimer?.cancel();
      _healthPollTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
        if (BleHeartRateService.instance.lastBpm != null) {
          _healthPollTimer?.cancel();
          return;
        }
        final hasPermission = await HealthBridgeService.instance
            .hasPermissions();
        if (!hasPermission) return;
        final bpm = await HealthBridgeService.instance.fetchAverageHeartRate(
          DateTime.now().subtract(const Duration(seconds: 35)),
          DateTime.now(),
        );
        if (bpm != null) {
          _hrSession.onReading(
            bpm,
            DateTime.now(),
            source: HrSourceKind.healthPoll,
            counting: _isCountingHr,
          );
        }
      });
    });
  }

  void _pauseTracking() {
    if (_runState != RunState.running) return;
    HapticFeedback.lightImpact();
    _syncClock();
    _clockMark = null;
    _timer?.cancel();
    _timer = null;
    _gpsMonitorTimer?.cancel();
    _gpsMonitorTimer = null;
    if (mounted)
      setState(() {
        _runState = RunState.paused;
        _isGPSSignalLost = false;
        _wasRunningBeforeBackground = false;
        _backgroundTime = null;
      });
    _syncForegroundNotificationState();
    Analytics.workoutPaused();
  }

  void _resumeTracking() {
    if (_runState != RunState.paused) return;
    HapticFeedback.lightImpact();
    if (mounted)
      setState(() {
        _runState = RunState.running;
        _lastGPSUpdate = DateTime.now();
        _isGPSSignalLost = false;
        _wasRunningBeforeBackground = false;
        _backgroundTime = null;
      });
    _syncForegroundNotificationState();
    Analytics.workoutResumed();
    _startGPSMonitoring();
    _clockMark = DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted && _runState == RunState.running) {
        setState(() {
          _syncClock();
          _paceSnapshot = _paceEngine.tick(_seconds);
        });
        _checkPhaseMilestone();
      }
    });
  }

  Future<void> _finishRun() async {
    if (_runState != RunState.paused) return;

    _timer?.cancel();
    _timer = null;
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _hrSub?.cancel();
    _hrConnSub?.cancel();
    _hrSub = null;
    _cadenceSub?.cancel();
    _cadenceSub = null;
    _healthPollTimer?.cancel();
    _healthPollTimer = null;
    _positionStream?.cancel();
    _positionStream = null;
    _gpsMonitorTimer?.cancel();
    _gpsMonitorTimer = null;
    await _stopForegroundTask();
    unawaited(ScreenAwake.release());

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('run_start_time');
      await prefs.remove('background_elapsed_seconds');
    } catch (e) {
      debugPrint('Error clearing tracking preferences: $e');
    }

    if (_currentPhase == RunMode.mainSet) {
      _capturedMainDistanceM = _distance - _mainPhaseStartDistanceM;
      _capturedMainSeconds = _seconds - _mainPhaseStartSeconds;
      _capturedMainPace = _calcPhasePace(
        _capturedMainDistanceM,
        _capturedMainSeconds,
      );
      _capturedMainRoute = List<LatLng>.from(_routePoints);
    }

    final warmupSeconds = _hasWarmup ? _mainPhaseStartSeconds : 0;
    final cooldownSeconds = _currentPhase == RunMode.cooldown
        ? _seconds - _cooldownPhaseStartSeconds
        : 0;
    final runDate = DateTime.now();
    final capturedWorkoutType = (!_isFreeRun && _activeCoachMessage != null)
        ? _resolveWorkoutType(_activeCoachMessage!.workoutIntent)
        : 'free';
    // Default name for the run: the planned workout ("Week 3 · Cruise
    // Intervals") or time of day for a free run. The summary screen lets the
    // athlete rename it before tapping Done.
    final runTitle = RunTitle.resolve(
      startedAt: runDate.subtract(Duration(seconds: _capturedMainSeconds)),
      isFreeRun: _isFreeRun,
      workoutName: _activeCoachMessage?.workoutTitle,
      weekNumber: _sched?.weekNumber,
    );
    var runSaved = false;
    int? savedRunId;
    Future<int?> Function()? retrySave;
    if (_capturedMainDistanceM >= 80) {
      try {
        await AudioCueService.instance.announceRunComplete(
          distanceKm: _capturedMainDistanceM / 1000,
          averagePace: _capturedMainPace,
          elapsedSeconds: _capturedMainSeconds,
        );
      } catch (e) {
        debugPrint('[run save] completion cue skipped: $e');
      }

      try {
        FirebaseCrashlytics.instance.setCustomKey(
          'run_distance_km',
          (_capturedMainDistanceM / 1000).toStringAsFixed(2),
        );
        FirebaseCrashlytics.instance.setCustomKey(
          'run_duration_s',
          _capturedMainSeconds.toString(),
        );
        FirebaseCrashlytics.instance.setCustomKey(
          'run_workout_type',
          capturedWorkoutType,
        );
        FirebaseCrashlytics.instance.setCustomKey(
          'run_is_free',
          _isFreeRun.toString(),
        );
      } catch (_) {}

      // Build the record. Everything here is enrichment: if any one piece
      // fails, that field is left empty — it never stops the run being saved.
      var polyline = '';
      try {
        polyline = encodeRouteToPolyline(
          _capturedMainRoute
              .map((p) => {'lat': p.latitude, 'lng': p.longitude})
              .toList(),
        );
      } catch (e) {
        debugPrint('[run save] route encode skipped: $e');
      }
      // Convert cumulative km markers into per-split durations for storage.
      // A duplicate GPS timestamp, a hardware clock stutter, or a corrected
      // (out-of-order) km crossing can make two consecutive markers land on
      // — or before — the same cumulative second, which would otherwise
      // store a zero or negative split duration and render as an
      // impossible "0:00" (or negative) pace downstream. Floor any such
      // delta to the run's own overall average pace for that one split
      // instead, and never let a single bad marker corrupt every split
      // after it by keeping `prevSplitSeconds` monotonically increasing.
      final capturedSplits = <Map<String, dynamic>>[];
      int prevSplitSeconds = 0;
      final fallbackSplitSeconds = _capturedMainDistanceM > 0
          ? (_capturedMainSeconds / (_capturedMainDistanceM / 1000)).round()
          : 0;
      for (final s in _splits) {
        final cumSeconds = s['seconds'] as int;
        var deltaSeconds = cumSeconds - prevSplitSeconds;
        if (deltaSeconds <= 0) {
          deltaSeconds = fallbackSplitSeconds > 0 ? fallbackSplitSeconds : 1;
        }
        capturedSplits.add({'km': s['km'], 'seconds': deltaSeconds});
        if (cumSeconds > prevSplitSeconds) prevSplitSeconds = cumSeconds;
      }

      final capturedTrackSamples = List<Map<String, dynamic>>.from(
        _trackSamples,
      );

      // Health Connect/HealthKit backfill — authoritative reconciliation
      // over the main-set wall-clock window. Best-effort: failures leave
      // any BLE-derived averages untouched.
      List<HealthHrSample> healthHrBackfill = [];
      try {
        if (await HealthBridgeService.instance.hasPermissions()) {
          final mainSetStart = runDate.subtract(
            Duration(seconds: _capturedMainSeconds),
          );
          healthHrBackfill = await HealthBridgeService.instance
              .fetchHeartRateSeries(mainSetStart, runDate);
        }
      } catch (e) {
        debugPrint('[run save] HR backfill skipped: $e');
      }

      // Live readings (main set only, 30–230 bpm) win; the Health
      // Connect/HealthKit backfill is only used when none were counted, and
      // goes through the same validity filter.
      int? avgHr = _hrSession.avg;
      int? peakHr = _hrSession.peak;
      if (avgHr == null && healthHrBackfill.isNotEmpty) {
        final backfill = HrAnalytics.summary([
          for (final s in healthHrBackfill) HrPoint(bpm: s.bpm),
        ]);
        avgHr = backfill?.avg;
        peakHr = backfill?.peak;
      }

      int? avgCadence;
      int? peakCadence;
      if (_cadenceSamplesForAvg.isNotEmpty) {
        avgCadence =
            (_cadenceSamplesForAvg.reduce((a, b) => a + b) /
                    _cadenceSamplesForAvg.length)
                .round();
        peakCadence = _peakCadenceSeen;
      }
      // else leave both null — no phone-accelerometer estimation, by
      // project decision.

      String? gapAveragePace;
      try {
        final gapAvgSecPerKm = GapCalculator.averageGapSecPerKm(
          capturedTrackSamples,
        );
        if (gapAvgSecPerKm != null) {
          gapAveragePace = _formatPaceFromSeconds(gapAvgSecPerKm);
        }
      } catch (e) {
        debugPrint('[run save] GAP skipped: $e');
      }

      // Ascent comes from the cleaned track samples at save time (null =
      // no usable altitude, stored as 0 = unknown), never from raw fixes.
      double elevationGain = 0;
      try {
        elevationGain =
            ElevationGain.fromTrackSamples(capturedTrackSamples) ?? 0;
      } catch (e) {
        debugPrint('[run save] elevation skipped: $e');
      }

      // Weather around the run (never blocks or fails the save): the lookup
      // started with the run, accepted only if observed near the run's
      // window. Indoor / route-less runs get none.
      RunWeather? runWeather;
      try {
        runWeather = await RunWeatherCapture.resolve(
          startFetch: _startWeatherFetch,
          fallbackFetch: WeatherService.getCurrentWeather,
          startedAt:
              _runStartTime ??
              runDate.subtract(Duration(seconds: _capturedMainSeconds)),
          endedAt: runDate,
          hasRoute: polyline.isNotEmpty,
        );
      } catch (e) {
        debugPrint('[run save] weather skipped: $e');
      }

      // The pair this run counts toward (default, or the only active one);
      // the athlete can change it on the activity screen.
      String? shoeId;
      try {
        shoeId = (await ShoeService.instance.shoeForNewRun())?.id;
      } catch (e) {
        debugPrint('[run save] shoe lookup skipped: $e');
      }
      final newRun = RunRecord(
        distanceKm: _capturedMainDistanceM / 1000,
        averagePace: _capturedMainPace,
        durationSeconds: _capturedMainSeconds,
        date: runDate,
        routePolyline: polyline,
        workoutType: capturedWorkoutType,
        elevationGain: elevationGain,
        splits: capturedSplits,
        elapsedSeconds: _elapsedSeconds > 0 ? _elapsedSeconds : null,
        avgHeartRate: avgHr,
        peakHeartRate: peakHr,
        avgCadence: avgCadence,
        peakCadence: peakCadence,
        gapAveragePace: gapAveragePace,
        trackSamples: capturedTrackSamples,
        scheduledDayId: _isFreeRun ? null : _sched?.dayId,
        title: runTitle,
        weather: runWeather,
        shoeId: shoeId,
      );

      // The save itself. Kept as a closure so the summary screen can retry
      // the exact same run if it fails. Returns the local row id, or null.
      final isFreeRun = _isFreeRun;
      final sched = _sched;
      final mainDistanceM = _capturedMainDistanceM;
      final mainSeconds = _capturedMainSeconds;
      final mainPace = _capturedMainPace;
      Future<int?> saveRun() async {
        int insertedId;
        try {
          // Store + sync + best efforts + shoe mileage + profile aggregates —
          // the same path imported watch runs take.
          insertedId = await RunIngestionService.instance.ingest(newRun);
          if (insertedId <= 0) {
            throw StateError('insertRun returned $insertedId');
          }
        } catch (e, stack) {
          debugPrint('Error saving run: $e');
          try {
            FirebaseCrashlytics.instance.recordError(
              e,
              stack,
              reason: 'run_save_failed',
              fatal: false,
            );
            Analytics.runSaveFailed(e.toString());
          } catch (_) {}
          return null;
        }
        runSaved = true;

        // Link the completed run straight onto the plan day — no post-hoc
        // fuzzy distance scan. Best-effort; never blocks the summary.
        if (!isFreeRun && sched != null) {
          try {
            final km = mainDistanceM / 1000;
            final paceSecPerKm = km > 0 ? (mainSeconds / km).round() : null;
            await PlanStore.instance.markDayCompleted(
              weekNumber: sched.weekNumber,
              weekday: sched.weekday,
              actualKm: km,
              actualPaceSecPerKm: paceSecPerKm,
              runId: insertedId.toString(),
              completedAt: runDate,
            );
          } catch (e) {
            debugPrint('[run save] plan-day link skipped: $e');
          }
        }

        try {
          await Analytics.workoutCompleted(
            durationSeconds: mainSeconds,
            distanceKm: double.parse((mainDistanceM / 1000).toStringAsFixed(2)),
            workoutType: capturedWorkoutType,
            isFreeRun: isFreeRun,
            averagePace: mainPace,
          );
        } catch (e) {
          debugPrint('[run save] analytics skipped: $e');
        }
        return insertedId;
      }

      savedRunId = await saveRun();
      if (savedRunId != null) {
        try {
          await _showCSCalibrationPromptIfNeeded();
        } catch (e) {
          debugPrint('[run save] CS calibration prompt skipped: $e');
        }
      } else {
        retrySave = saveRun;
      }
    }

    if (mounted) {
      Widget summary() => RunSummaryScreen(
        distanceKm: _capturedMainDistanceM / 1000,
        durationSeconds: _capturedMainSeconds,
        averagePace: _capturedMainPace,
        routePoints: _capturedMainRoute,
        runDate: runDate,
        warmupDurationSeconds: warmupSeconds,
        cooldownDurationSeconds: cooldownSeconds,
        savedRunId: savedRunId,
        onRetrySave: retrySave,
        onDone: () async {
          widget.onWorkoutCompleted?.call();
          Navigator.popUntil(context, (route) => route.isFirst);
          await _resetToReady();
          // First saved run: offer social push notifications (once).
          if (runSaved && mounted) {
            await PushNotificationService.instance.maybeAskAfterRun(context);
          }
        },
        onDiscard: () async {
          Navigator.pop(context);
          await Analytics.workoutDiscarded();
          await _resetToReady();
        },
        activeCoachMessage: _isFreeRun ? null : _activeCoachMessage,
        isFreeRun: _isFreeRun,
        scheduledWorkoutLinked: !_isFreeRun && _sched != null,
        scheduledContext: _isFreeRun ? null : _sched,
        initialTitle: runTitle,
        scheduledWeekNumber: _sched?.weekNumber,
      );

      // A saved run gets the finish celebration first; it hands over to the
      // summary (sliding up) on the athlete's tap. Failed saves skip it.
      final celebrateId = savedRunId;
      if (celebrateId != null) {
        final isPlan = !_isFreeRun && _sched != null;
        final extras = loadCelebrationExtras(
          runId: celebrateId,
          weekNumber: isPlan ? _sched!.weekNumber : null,
        );
        Navigator.push(
          context,
          PageRouteBuilder<void>(
            transitionDuration: const Duration(milliseconds: 300),
            pageBuilder: (_, _, _) => RunCelebrationScreen(
              distanceKm: _capturedMainDistanceM / 1000,
              durationSeconds: _capturedMainSeconds,
              averagePace: _capturedMainPace,
              workoutType: capturedWorkoutType,
              isPlanWorkout: isPlan,
              weekNumber: isPlan ? _sched!.weekNumber : null,
              todayWeekday: isPlan ? _sched!.weekday : null,
              firstName: UserNameService.nameNotifier.value,
              extras: extras,
              onContinue: () => Navigator.pushReplacement(
                context,
                slideUpRoute<void>((_) => summary()),
              ),
            ),
            transitionsBuilder: (_, animation, _, child) =>
                FadeTransition(opacity: animation, child: child),
          ),
        );
      } else {
        Navigator.push(context, MaterialPageRoute(builder: (_) => summary()));
      }
    }
  }

  /// Map WorkoutIntent to the string stored in RunRecord.
  String _resolveWorkoutType(WorkoutIntent intent) {
    return switch (intent) {
      WorkoutIntent.threshold => 'tempo',
      WorkoutIntent.vo2max => 'interval',
      WorkoutIntent.speed => 'interval',
      WorkoutIntent.raceSpecific => 'tempo',
      WorkoutIntent.endurance => 'long',
      WorkoutIntent.aerobicBase => 'easy',
    };
  }

  // ── Phase management ────────────────────────────────────────────────────────

  /// Average of the main set pace range formatted for TTS, e.g. "5 minutes 30 seconds".
  String? get _mainSetTargetPaceForSpeech {
    final workBlocks = _workout?.blocks.where((b) => b.type == BlockType.main);
    if (workBlocks == null || workBlocks.isEmpty) return null;
    final nonRpe = workBlocks.where((b) => !b.isRpeOnly).toList();
    if (nonRpe.isEmpty) return null;
    final fastest = nonRpe
        .map((b) => b.paceMinSecondsPerKm)
        .reduce((a, b) => a < b ? a : b);
    final slowest = nonRpe
        .map((b) => b.paceMaxSecondsPerKm)
        .reduce((a, b) => a > b ? a : b);
    final avg = ((fastest + slowest) / 2).round();
    final mins = avg ~/ 60;
    final secs = avg % 60;
    if (secs == 0) return '$mins minutes';
    return '$mins minutes $secs seconds';
  }

  void _advancePhase() {
    if (_currentPhase == RunMode.warmup) {
      final paceStr = _mainSetTargetPaceForSpeech;
      setState(() {
        _mainPhaseStartSeconds = _seconds;
        _mainPhaseStartDistanceM = _distance;
        _currentPhase = RunMode.mainSet;
        _phaseMilestoneReached = false;
        _stepIndex = 0;
        _stepStartDistanceM = 0.0;
        _splits.clear();
        _lastSplitKm = 0;
        _trackSamples.clear();
        _lastTrackSampleT = 0;
        _lastTrackSampleD = 0;
      });
      AudioCueService.instance.announceMainSetStart(targetPace: paceStr);
    } else if (_currentPhase == RunMode.mainSet) {
      _capturedMainDistanceM = _distance - _mainPhaseStartDistanceM;
      _capturedMainSeconds = _seconds - _mainPhaseStartSeconds;
      _capturedMainPace = _calcPhasePace(
        _capturedMainDistanceM,
        _capturedMainSeconds,
      );
      _capturedMainRoute = List<LatLng>.from(_routePoints);
      setState(() {
        _cooldownPhaseStartSeconds = _seconds;
        _cooldownPhaseStartDistanceM = _distance;
        _currentPhase = RunMode.cooldown;
        _phaseMilestoneReached = false;
      });
      AudioCueService.instance.announceCooldownStart();
    }
  }

  void _tapNext() {
    _advancePhase();
    if (_runState == RunState.paused) _resumeTracking();
  }

  void _checkPhaseMilestone() {
    if (_phaseMilestoneReached) return;
    bool hit = false;
    if (_currentPhase == RunMode.warmup || _currentPhase == RunMode.cooldown) {
      hit = _phaseCountdownSeconds <= 0;
    } else if (_currentPhase == RunMode.mainSet) {
      final target = _mainTargetDistanceM;
      if (target != null) hit = _phaseDistanceM >= target;
    }
    if (hit) {
      setState(() => _phaseMilestoneReached = true);
      HapticFeedback.heavyImpact();
    }
  }

  String _calcPhasePace(double distanceM, int seconds) {
    if (distanceM < 1 || seconds <= 0) return '--:--';
    final secsPerKm = (seconds / (distanceM / 1000)).round();
    final mins = secsPerKm ~/ 60;
    final secs = secsPerKm % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  String _formatPaceFromSeconds(double secPerKm) {
    final rounded = secPerKm.round();
    final mins = rounded ~/ 60;
    final secs = rounded % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  /// Distance split into the big number and its small unit suffix. With a
  /// main-set target the suffix carries it ("/5.0 km").
  ({String value, String unit}) _distanceParts() {
    if (_runState == RunState.ready) {
      return (value: '0.00', unit: _getDistanceLabel());
    }
    final phaseKm = _convertDistance(_phaseDistanceM);
    final label = _getDistanceLabel();
    if (_currentPhase == RunMode.mainSet) {
      final target = _mainTargetDistanceM;
      if (target != null) {
        final targetConverted = _convertDistance(target);
        return (
          value: phaseKm.toStringAsFixed(2),
          unit: '/${targetConverted.toStringAsFixed(1)} $label',
        );
      }
    }
    return (value: phaseKm.toStringAsFixed(2), unit: label);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    UnitUtils.useMilesNotifier.removeListener(_onUnitPrefChanged);
    widget.freeRunSignal?.removeListener(_onExternalFreeRun);
    FlutterForegroundTask.removeTaskDataCallback(_onForegroundTaskData);
    _timer?.cancel();
    _elapsedTimer?.cancel();
    _notifSyncTimer?.cancel();
    _hrSub?.cancel();
    _hrConnSub?.cancel();
    _cadenceSub?.cancel();
    _healthPollTimer?.cancel();
    _positionStream?.cancel();
    _warmup.dispose();
    _tileProvider.close();
    _gpsMonitorTimer?.cancel();
    _countdownTimer?.cancel();
    _mapTicker?.dispose();
    _compassSub?.cancel();
    _mapFrame.dispose();
    _stopForegroundTask();
    ScreenAwake.release();
    AudioCueService.instance.dispose();
    super.dispose();
  }

  String _formatTime(int seconds) {
    int hours = seconds ~/ 3600;
    int minutes = (seconds % 3600) ~/ 60;
    int secs = seconds % 60;
    if (hours > 0)
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
    return '${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  // ── Build methods (ALL UI UNCHANGED from original) ──────────────────────────

  /// Re-center: puts the map back on the runner and resumes following.
  /// Highlighted once the runner has panned away.
  void _recenterMap() {
    if (_currentLocation == null || !mounted) return;
    HapticFeedback.selectionClick();
    _resumeFollow();
    // The map ticker puts the camera back on the dot on the next frame.
    _lastFollowCenter = _currentLocation;
  }

  Widget _buildRecenterButton() {
    final c = context.colors;
    final panned = _userHasPannedMap;
    return Tooltip(
      message: panned ? 'Re-center map' : 'Map is following you',
      child: Semantics(
        button: true,
        label: panned ? 'Re-center map' : 'Map is following you',
        excludeSemantics: true,
        child: GestureDetector(
          key: const Key('run-recenter'),
          onTap: _recenterMap,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: panned ? c.accent : c.surface,
              shape: BoxShape.circle,
              border: Border.all(color: panned ? c.accent : c.border),
            ),
            child: Icon(
              panned
                  ? PhosphorIconsBold.crosshair
                  : PhosphorIconsRegular.crosshair,
              size: 22,
              color: panned ? c.onAccent : c.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  /// In-run voice coaching on/off — the same preference as Settings.
  Future<void> _toggleVoiceCoaching() async {
    HapticFeedback.selectionClick();
    final enabled = !_voiceCoachingEnabled;
    setState(() => _voiceCoachingEnabled = enabled);
    // Turning on mid-run may be the first time TTS is set up this session.
    if (enabled) {
      unawaited(AudioCueService.instance.initialize(enabled: true));
    } else {
      AudioCueService.instance.setEnabled(false);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('voice_coaching', enabled);
    } catch (e) {
      debugPrint('[run] voice coaching pref not saved: $e');
    }
  }

  Widget _buildVoiceButton() {
    final c = context.colors;
    final on = _voiceCoachingEnabled;
    return Tooltip(
      message: on ? 'Mute voice coaching' : 'Turn on voice coaching',
      child: Semantics(
        button: true,
        toggled: on,
        label: 'Voice coaching',
        excludeSemantics: true,
        child: GestureDetector(
          key: const Key('run-voice-toggle'),
          onTap: _toggleVoiceCoaching,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: c.surface,
              shape: BoxShape.circle,
              border: Border.all(color: c.border),
            ),
            child: Icon(
              on
                  ? PhosphorIconsRegular.speakerHigh
                  : PhosphorIconsRegular.speakerSlash,
              size: 22,
              color: on ? c.textPrimary : c.textTertiary,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_permissionStatus != PermissionStatus.granted &&
        _runState == RunState.ready) {
      return Scaffold(body: _buildPermissionError());
    }
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Height of the floating glass nav (MainScreen extends the body behind
    // it) — bottom-anchored controls sit above it.
    final navInset = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      body: Stack(
        children: [
          _currentLocation == null
              ? const Center(child: CircularProgressIndicator())
              : Listener(
                  // A one-finger drag (and only that) stops auto-follow until
                  // the runner taps Re-center or moves 100 m+ away. Zooming
                  // (pinch, double-tap) keeps following: the ticker re-centres
                  // on the dot every frame at the new zoom.
                  onPointerDown: (_) {
                    _pointersDown++;
                    if (_pointersDown == 1) {
                      _multiTouchGesture = false;
                      _dragTravel = 0;
                    } else {
                      _multiTouchGesture = true;
                    }
                  },
                  onPointerMove: (event) {
                    if (_pointersDown != 1 || _multiTouchGesture) return;
                    _dragTravel += event.delta.distance;
                    if (_dragTravel > _dragPauseThreshold &&
                        !_userHasPannedMap &&
                        mounted) {
                      setState(() => _userHasPannedMap = true);
                    }
                  },
                  onPointerUp: (_) =>
                      _pointersDown = math.max(0, _pointersDown - 1),
                  onPointerCancel: (_) =>
                      _pointersDown = math.max(0, _pointersDown - 1),
                  child: FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: _currentLocation!,
                      initialZoom: 17.5,
                      minZoom: 10.0,
                      maxZoom: 18.0,
                      // Rotation is driven by the heading, so two-finger twist is off.
                      // Twist is off (the heading drives rotation) and so is
                      // two-finger pan: a pinch only zooms, around the dot.
                      interactionOptions: InteractionOptions(
                        flags:
                            InteractiveFlag.all &
                            ~InteractiveFlag.rotate &
                            ~InteractiveFlag.pinchMove,
                      ),
                      onMapReady: () => _mapReady = true,
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: mapTilerStreetsUrl(isDark: isDark),
                        userAgentPackageName: mapUserAgentPackageName,
                        maxZoom: 19,
                        subdomains: const ['a', 'b', 'c'],
                        tileProvider: _tileProvider,
                        errorTileCallback: (tile, error, stack) =>
                            _tileErrors.report(error, stack),
                      ),
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: _routePoints,
                            strokeWidth: 4.0,
                            color: c.accent,
                            borderStrokeWidth: 2.0,
                            borderColor: c.onAccent,
                          ),
                        ],
                      ),
                      if (_currentLocation != null)
                        ValueListenableBuilder<MapHeadingFrame?>(
                          valueListenable: _mapFrame,
                          builder: (context, frame, _) => MarkerLayer(
                            markers: [
                              Marker(
                                point: frame?.position ?? _currentLocation!,
                                width: HeadingDotMarker.size,
                                height: HeadingDotMarker.size,
                                // Counter-rotate so the dot stays upright on a
                                // turning map; the beam is angled explicitly.
                                rotate: true,
                                child: HeadingDotMarker(
                                  beamAngle: frame?.beamAngle ?? 0,
                                ),
                              ),
                            ],
                          ),
                        ),
                      MapAttribution(bottomInset: navInset),
                    ],
                  ),
                ),
          if (_isFirstRun && _runState == RunState.ready)
            _buildWelcomeCard()
          else
            Positioned(top: 60, left: 20, right: 20, child: _buildStatsCard()),
          if (_currentLocation != null && !_showRunTypeChoice)
            Positioned(
              bottom: (_runState == RunState.paused ? 140 : 110) + navInset,
              right: 20,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_runState != RunState.ready) ...[
                    _buildVoiceButton(),
                    const SizedBox(height: 10),
                  ],
                  MapCompassBadge(
                    frame: _mapFrame,
                    onTap: _toggleMapOrientation,
                  ),
                  const SizedBox(height: 10),
                  _buildRecenterButton(),
                ],
              ),
            ),
          Positioned(
            bottom: 24 + navInset,
            left: 20,
            right: 20,
            child: _buildActionButtons(),
          ),
          if (_runState == RunState.running) _buildGPSLostBanner(),
          if (_showCountdown) _buildCountdownOverlay(),
        ],
      ),
    );
  }

  Widget _buildCountdownOverlay() {
    final step = _countdownSteps[_countdownIndex];
    final isGo = step == 'GO!';
    return Positioned.fill(
      child: Semantics(
        button: true,
        label: 'Skip countdown',
        child: GestureDetector(
          onTap: _skipCountdown,
          child: Container(
            color: Colors.black.withValues(alpha: 0.78),
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  transitionBuilder: (child, anim) => ScaleTransition(
                    scale: anim,
                    child: FadeTransition(opacity: anim, child: child),
                  ),
                  child: Text(
                    step,
                    key: ValueKey(_countdownIndex),
                    style: TextStyle(
                      fontSize: isGo ? 72 : 96,
                      fontWeight: FontWeight.w800,
                      color: isGo ? context.colors.accent : Colors.white,
                      letterSpacing: -1,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Tap to skip',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPermissionError() {
    IconData icon;
    String title;
    String bodyMessage;
    String buttonText;
    switch (_permissionStatus) {
      case PermissionStatus.checking:
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      case PermissionStatus.serviceDisabled:
        icon = PhosphorIconsRegular.gpsSlash;
        title = 'Location is off';
        bodyMessage = 'Turn on location to track your runs.';
        buttonText = 'Turn on location';
      case PermissionStatus.denied:
        icon = PhosphorIconsRegular.gpsSlash;
        title = 'Location needed';
        bodyMessage =
            'We need location to track your runs and show your route.';
        buttonText = 'Allow location';
      case PermissionStatus.deniedForever:
        icon = PhosphorIconsRegular.gear;
        title = 'Location blocked';
        bodyMessage =
            'You permanently blocked location access. To fix this:\n\n1. Tap "Open settings" below\n2. Tap "Permissions"\n3. Tap "Location"\n4. Select "While using the app"';
        buttonText = 'Open settings';
      default:
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final c = context.colors;
    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          'Endura',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: c.textPrimary,
            fontSize: 16,
            letterSpacing: -0.3,
          ),
        ),
        centerTitle: true,
        elevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(40.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 48, color: c.textTertiary),
              const SizedBox(height: 24),
              Text(
                title,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                bodyMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  color: c.textSecondary,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _requestPermission,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: c.accent,
                    foregroundColor: c.onAccent,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  child: Text(
                    buttonText,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (_permissionStatus == PermissionStatus.deniedForever)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _checkPermissions,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      side: BorderSide(color: c.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'I\'ve updated settings, check again',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                )
              else
                TextButton(
                  onPressed: _checkPermissions,
                  style: TextButton.styleFrom(foregroundColor: c.textSecondary),
                  child: const Text('Check again'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWelcomeCard() {
    final c = context.colors;
    return Positioned(
      top: 60,
      left: 20,
      right: 20,
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Ready to run?',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 16),
            _buildWelcomeTip('Tap Start to begin'),
            const SizedBox(height: 8),
            _buildWelcomeTip('We\'ll track your route'),
            const SizedBox(height: 8),
            _buildWelcomeTip('Pause anytime you need'),
            if (_targetPaceRange != null && _guidedWorkoutUnlocked) ...[
              const SizedBox(height: 16),
              Container(height: 1, color: c.divider),
              const SizedBox(height: 16),
              _buildWelcomeTip(
                'Today\'s target: ${PaceComparator.formatRange(_targetPaceRange!, useMiles: _distanceUnit == 'miles')}',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWelcomeTip(String text) {
    final c = context.colors;
    return Row(
      children: [
        Container(
          width: 4,
          height: 4,
          decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 13, color: c.textSecondary, height: 1.4),
          ),
        ),
      ],
    );
  }

  Widget _buildStatsCard() {
    final isActive = _runState != RunState.ready;
    final isWarmupOrCooldown = _currentPhase != RunMode.mainSet;
    final showPaceIndicator = _currentPhase == RunMode.mainSet && isActive;

    final c = context.colors;
    final distanceParts = _distanceParts();
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          if (_runState == RunState.paused)
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                border: Border.all(color: c.textPrimary),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: c.textPrimary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'PAUSED',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                      letterSpacing: 1,
                    ),
                  ),
                ],
              ),
            ),
          if (_runState == RunState.running && _isGPSSignalLost)
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                border: Border.all(color: c.danger),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: c.danger,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'GPS LOST',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.danger,
                      letterSpacing: 1,
                    ),
                  ),
                ],
              ),
            ),
          if (isActive) ...[
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _phaseColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: _phaseColor.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Text(
                    _phaseName,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _phaseColor,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          RunStatRow(
            stats: [
              RunStat(
                label: isWarmupOrCooldown ? 'COUNTDOWN' : 'TIME',
                value: isWarmupOrCooldown && isActive
                    ? _formatTime(_phaseCountdownSeconds)
                    : _formatTime(_seconds),
                valueColor:
                    isWarmupOrCooldown &&
                        isActive &&
                        _phaseCountdownSeconds == 0
                    ? c.success
                    : null,
              ),
              RunStat(
                label: 'DISTANCE',
                value: distanceParts.value,
                unit: distanceParts.unit,
              ),
              RunStat(
                label: isWarmupOrCooldown ? 'FREE PACE' : 'PACE',
                value: _displayPace(_paceSnapshot.currentPaceSecondsPerKm),
                unit: UnitUtils.perUnitLabel(_distanceUnit == 'miles'),
                valueColor: _paceSnapshot.isStale ? c.textTertiary : null,
              ),
            ],
          ),
          if (_hasStructuredSteps && isActive) ...[
            const SizedBox(height: 14),
            Container(height: 1, color: c.divider),
            const SizedBox(height: 14),
            WorkoutStepHud(
              stepIndex: _stepIndex.clamp(0, _sched!.blocks.length - 1),
              blocks: _sched!.blocks,
              rollingPaceSecPerKm: _paceSnapshot.smoothedPaceSecondsPerKm > 0
                  ? _paceSnapshot.smoothedPaceSecondsPerKm.round()
                  : null,
              onNextStep: _advanceStep,
              useMiles: _distanceUnit == 'miles',
            ),
          ],
          if (showPaceIndicator) ...[
            const SizedBox(height: 14),
            Container(height: 1, color: c.divider),
            const SizedBox(height: 14),
            TargetPaceIndicator(
              currentPaceSecondsPerKm: _paceSnapshot.smoothedPaceSecondsPerKm,
              targetRange: _targetPaceRange,
              useMiles: _distanceUnit == 'miles',
            ),
          ],
          if (_phaseMilestoneReached && isActive) ...[
            const SizedBox(height: 14),
            Container(height: 1, color: c.divider),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.success.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.success.withValues(alpha: 0.25)),
              ),
              child: Row(
                children: [
                  Icon(
                    PhosphorIconsRegular.checkCircle,
                    size: 14,
                    color: c.success,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _milestoneHint,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.success,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Whether the athlete may start / see the guided workout: subscribers (and
  /// trials) always; everyone else only for plan weeks 1–2 ([isPlanWeekLocked]).
  /// With no known plan week there is no workout to gate at all (no scheduled
  /// day, no coach message) — the caller shows "No workout today" instead of
  /// paywalling a free athlete for nothing.
  bool get _guidedWorkoutUnlocked {
    final isPro = RevenueCatService.isProNotifier.value;
    final week = _sched?.weekNumber ?? _activeCoachMessage?.weekNumber;
    if (week == null) return true;
    return !isPlanWeekLocked(weekNumber: week, isPro: isPro);
  }

  Future<void> _onWorkoutChosen() async {
    setState(() => _showRunTypeChoice = false);

    if (!_guidedWorkoutUnlocked) {
      if (!mounted) return;
      final bought = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => const PaywallScreen(source: 'run_tab_workout'),
        ),
      );
      // Just subscribed: carry straight on into the workout they picked,
      // rather than dropping them back to tap it again.
      if (bought == true && mounted && _guidedWorkoutUnlocked) {
        return _onWorkoutChosen();
      }
      return;
    }

    if (_activeCoachMessage == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No workout today — check back tomorrow.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    await showPreRunCheck(
      context: context,
      coachMessage: _activeCoachMessage!,
      onProceed: (scaled) async {
        if (!mounted) return;
        final startMessage = await Navigator.push<message.CoachMessage>(
          context,
          MaterialPageRoute(
            builder: (_) => PreRunBriefingScreen(
              coachMessage: scaled,
              onGoToRun: () {},
              returnOnStart: true,
            ),
          ),
        );
        if (startMessage != null && mounted) {
          setState(() {
            _activeCoachMessage = startMessage;
            _isFreeRun = false;
            _workoutReadyToStart = true;
          });
        }
      },
      onSkip: () {},
    );
  }

  void _onFreeRunChosen() {
    setState(() {
      _isFreeRun = true;
      _showRunTypeChoice = false;
    });
    _startTracking();
  }

  /// Fired by [RunScreen.freeRunSignal] when the Coach tab's "Free Run" button
  /// is tapped. Only acts when we're idle on the ready screen — never
  /// interrupts a run already in progress.
  void _onExternalFreeRun() {
    if (!mounted || _isFreeRun) return;
    if (_runState != RunState.ready) return;
    _onFreeRunChosen();
  }

  Future<void> _resetToReady() async {
    unawaited(ScreenAwake.release());
    _timer?.cancel();
    _timer = null;
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _hrSub?.cancel();
    _hrConnSub?.cancel();
    _hrSub = null;
    _cadenceSub?.cancel();
    _cadenceSub = null;
    _healthPollTimer?.cancel();
    _healthPollTimer = null;
    _positionStream?.cancel();
    _positionStream = null;
    _gpsMonitorTimer?.cancel();
    _gpsMonitorTimer = null;
    _stopGpsWarmup();
    await _stopForegroundTask();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('run_start_time');
      await prefs.remove('background_elapsed_seconds');
      await prefs.remove('run_distance_meters');
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _runState = RunState.ready;
      _seconds = 0;
      _distance = 0.0;
      _pendingDistance = 0.0;
      _routePoints.clear();
      _currentPhase = RunMode.warmup;
      _mainPhaseStartSeconds = 0;
      _mainPhaseStartDistanceM = 0.0;
      _cooldownPhaseStartSeconds = 0;
      _cooldownPhaseStartDistanceM = 0.0;
      _phaseMilestoneReached = false;
      _stepIndex = 0;
      _stepStartDistanceM = 0.0;
      _capturedMainDistanceM = 0.0;
      _capturedMainSeconds = 0;
      _capturedMainPace = '--:--';
      _capturedMainRoute = [];
      _splits.clear();
      _lastSplitKm = 0;
      _elapsedSeconds = 0;
      _trackSamples.clear();
      _lastTrackSampleT = 0;
      _lastTrackSampleD = 0;
      _hrSession.reset();
      _latestCadence = null;
      _peakCadenceSeen = null;
      _cadenceSamplesForAvg.clear();
      _isFreeRun = false;
      _showRunTypeChoice = false;
      _workoutReadyToStart = false;
      _lastAnnouncedKm = 0;
      _isGPSSignalLost = false;
      _activeCoachMessage = widget.activeCoachMessage;
      _warmupAccuracyM = null;
    });
    _notifyTrackingActive();

    _startGpsWarmup();
  }

  /// Paused before the last step: end the whole workout now, skipping the
  /// steps left. Ending in the warm-up saves what was run so far as the run.
  Future<void> _onEndWorkoutTapped() async {
    HapticFeedback.mediumImpact();
    final confirmed = await _confirmEnd(
      title: 'End workout?',
      body: 'The remaining steps will be skipped and your run so far saved.',
      confirmLabel: 'End workout',
    );
    if (confirmed != true || !mounted || _runState != RunState.paused) return;
    if (_currentPhase == RunMode.warmup) {
      // Nothing of the main set has run yet: count everything so far as the
      // run (no separate warm-up), keeping its splits and samples.
      setState(() {
        _mainPhaseStartSeconds = 0;
        _mainPhaseStartDistanceM = 0.0;
        _currentPhase = RunMode.mainSet;
      });
    }
    await _onFinishTapped(confirmed: true);
  }

  /// Ending a run is the only step that can't be undone — ask first.
  Future<bool?> _confirmEnd({
    required String title,
    required String body,
    required String confirmLabel,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: Text(
          body,
          style: TextStyle(fontSize: 14, color: context.colors.textSecondary),
        ),
        actions: [
          TextButton(
            key: const Key('run-end-cancel'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Keep going',
              style: TextStyle(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            key: const Key('run-end-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              confirmLabel,
              style: TextStyle(
                color: context.colors.danger,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _onFinishTapped({bool confirmed = false}) async {
    HapticFeedback.mediumImpact();
    final mainDistanceM = _currentPhase == RunMode.mainSet
        ? _distance - _mainPhaseStartDistanceM
        : _capturedMainDistanceM;

    if (mainDistanceM < 80) {
      final result = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text(
            'Run too short',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          content: Text(
            'You need at least 80m to save a run.',
            style: TextStyle(fontSize: 14, color: context.colors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'resume'),
              child: Text(
                'Keep running',
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'discard'),
              child: Text(
                'Discard',
                style: TextStyle(
                  color: context.colors.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
      if (result == 'resume' && mounted) {
        _resumeTracking();
      } else if (result == 'discard' && mounted) {
        await Analytics.workoutDiscarded();
        await _resetToReady();
      }
      return;
    }

    if (!confirmed) {
      final ok = await _confirmEnd(
        title: 'Finish run?',
        body: 'We\'ll save this run and show your summary.',
        confirmLabel: 'Finish',
      );
      if (ok != true || !mounted) return;
    }

    await _finishRun();
  }

  Widget _buildRunTypeButton(
    String label,
    VoidCallback onPressed, {
    bool outlined = false,
  }) {
    return SizedBox(
      width: 140,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: outlined
              ? context.colors.surface
              : context.colors.accent,
          foregroundColor: outlined
              ? context.colors.textPrimary
              : context.colors.onAccent,
          padding: const EdgeInsets.symmetric(vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: outlined
                ? BorderSide(color: context.colors.border)
                : BorderSide.none,
          ),
          elevation: 0,
          shadowColor: Colors.transparent,
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
          ),
        ),
      ),
    );
  }

  Widget _buildActionButtons() {
    switch (_runState) {
      case RunState.ready:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (_permissionStatus == PermissionStatus.granted &&
                !_showRunTypeChoice)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _buildGpsReadinessPill(),
                ),
              ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              child: _showRunTypeChoice
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          _buildRunTypeButton('Workout', _onWorkoutChosen),
                          const SizedBox(height: 8),
                          _buildRunTypeButton(
                            'Free Run',
                            _onFreeRunChosen,
                            outlined: true,
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _permissionStatus == PermissionStatus.granted
                    ? () {
                        if (_workoutReadyToStart) {
                          _startTracking();
                        } else {
                          setState(
                            () => _showRunTypeChoice = !_showRunTypeChoice,
                          );
                        }
                      }
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _permissionStatus == PermissionStatus.granted
                      ? context.colors.accent
                      : context.colors.textFaint,
                  foregroundColor: context.colors.onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                child: const Text(
                  'Start',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
          ],
        );
      case RunState.running:
        return SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _pauseTracking,
            style: ElevatedButton.styleFrom(
              backgroundColor: context.colors.accent,
              foregroundColor: context.colors.onAccent,
              padding: const EdgeInsets.symmetric(vertical: 18),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 0,
            ),
            child: const Text(
              'Pause',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
              ),
            ),
          ),
        );
      case RunState.paused:
        final pausedRow = Row(
          children: [
            Expanded(
              child: ElevatedButton(
                onPressed: _resumeTracking,
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.colors.accent,
                  foregroundColor: context.colors.onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                child: const Text(
                  'Resume',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _isLastPhase
                  ? ElevatedButton(
                      onPressed: _onFinishTapped,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: context.colors.danger,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                      child: const Text(
                        'Finish',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                      ),
                    )
                  : ElevatedButton(
                      onPressed: _tapNext,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _phaseColor,
                        foregroundColor: _onPhaseColor,
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                      child: const Text(
                        'Next →',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
            ),
          ],
        );
        if (_isLastPhase) return pausedRow;
        // Before the last step, Finish isn't shown — offer ending early.
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            pausedRow,
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: TextButton(
                key: const Key('run-end-workout'),
                onPressed: _onEndWorkoutTapped,
                child: Text(
                  'End workout',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: context.colors.danger,
                  ),
                ),
              ),
            ),
          ],
        );
    }
  }

  Widget _buildGPSLostBanner() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: AnimatedSlide(
        offset: _isGPSSignalLost ? Offset.zero : const Offset(0, -1),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          opacity: _isGPSSignalLost ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 300),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: context.colors.workoutTempo,
            child: SafeArea(
              bottom: false,
              child: Row(
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0.4, end: 1.0),
                    duration: const Duration(milliseconds: 800),
                    builder: (context, value, child) => Opacity(
                      opacity: value,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: context.colors.onAccent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'GPS signal lost — distance paused',
                      style: TextStyle(
                        color: context.colors.onAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    PhosphorIconsRegular.gpsSlash,
                    color: context.colors.onAccent,
                    size: 16,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showCSCalibrationPromptIfNeeded() async {
    // No-op: pace zones are derived from the PR entered at onboarding
    // and nudged automatically. No calibration prompt needed.
  }
}

/// How good the GPS fix is before a run starts (warm-up accuracy):
/// ≤20 m ready, ≤60 m weak, otherwise still searching.
enum _GpsReadiness { searching, weak, ready }

class CompassPointerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2;
    final centerY = size.height / 2;
    final northPaint = Paint()
      ..color = const Color(0xFFD32F2F)
      ..style = PaintingStyle.fill;
    final northPath = ui.Path()
      ..moveTo(centerX, centerY - 8)
      ..lineTo(centerX - 5, centerY + 4)
      ..lineTo(centerX + 5, centerY + 4)
      ..close();
    canvas.drawPath(northPath, northPaint);
    final southPaint = Paint()
      ..color = const Color(0xFF666666)
      ..style = PaintingStyle.fill;
    final southPath = ui.Path()
      ..moveTo(centerX, centerY + 8)
      ..lineTo(centerX - 5, centerY - 4)
      ..lineTo(centerX + 5, centerY - 4)
      ..close();
    canvas.drawPath(southPath, southPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _KalmanFilter {
  final double _q = 3.0;
  final double _r = 10.0;
  double _p = 1.0;
  double _value = 0.0;
  bool _initialized = false;
  double filter(double measurement) {
    if (!_initialized) {
      _value = measurement;
      _initialized = true;
      return measurement;
    }
    _p = _p + _q;
    final k = _p / (_p + _r);
    _value = _value + k * (measurement - _value);
    _p = (1 - k) * _p;
    return _value;
  }

  void reset() {
    _initialized = false;
    _p = 1.0;
  }
}
