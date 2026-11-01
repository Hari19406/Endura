// lib/services/health_bridge_service.dart

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:health/health.dart';

class HealthHrSample {
  final DateTime time;
  final int bpm;
  const HealthHrSample(this.time, this.bpm);
}

/// A running workout another app (Garmin Connect, Apple Watch, Samsung
/// Health ...) wrote to Health Connect / HealthKit.
class HealthRunWorkout {
  /// Health Connect record id / HealthKit sample UUID - stable across reads.
  final String id;
  final DateTime start;
  final DateTime end;

  /// Total distance as reported by the plugin. On Android this sums every
  /// app's distance over the window, so prefer [HealthRoute.distanceM].
  final double? distanceM;
  final double? calories;
  final int? steps;

  /// Android: package name of the writing app. iOS: its display name.
  final String sourceName;

  /// True when the athlete typed it in by hand (no route, no samples).
  final bool manualEntry;

  const HealthRunWorkout({
    required this.id,
    required this.start,
    required this.end,
    required this.sourceName,
    this.distanceM,
    this.calories,
    this.steps,
    this.manualEntry = false,
  });
}

/// One GPS fix of an imported workout's route.
class HealthRoutePoint {
  final DateTime time;
  final double lat;
  final double lng;
  final double? altitudeM;
  const HealthRoutePoint(this.time, this.lat, this.lng, [this.altitudeM]);
}

/// The route (and the session's own distance) of a [HealthRunWorkout].
class HealthRoute {
  /// data | consent_required | none | unavailable
  final String status;
  final List<HealthRoutePoint> points;

  /// Distance written by the same app as the workout (Android), or the
  /// workout's own total (iOS). Null when unknown.
  final double? distanceM;

  const HealthRoute({
    required this.status,
    this.points = const [],
    this.distanceM,
  });

  static const unavailable = HealthRoute(status: 'unavailable');

  bool get needsConsent => status == 'consent_required';
}

/// Health Connect / HealthKit refused or failed a read.
class HealthReadException implements Exception {
  final String message;
  const HealthReadException(this.message);
  @override
  String toString() => 'HealthReadException: $message';
}

/// Whether the health platform is there at all.
enum HealthPlatformState { available, updateRequired, notInstalled }

/// One read access watch-run import uses.
enum HealthReadAccess {
  /// The workout sessions themselves - without it nothing imports.
  exercise('Exercise', 'android.permission.health.READ_EXERCISE'),
  distance('Distance', 'android.permission.health.READ_DISTANCE'),
  heartRate('Heart rate', 'android.permission.health.READ_HEART_RATE'),
  steps('Steps', 'android.permission.health.READ_STEPS'),
  routes('GPS routes', 'android.permission.health.READ_EXERCISE_ROUTES');

  final String label;
  final String androidPermission;
  const HealthReadAccess(this.label, this.androidPermission);
}

/// What Endura can actually read right now, straight from the platform -
/// never inferred from the athlete having tapped "connect".
class HealthAccessStatus {
  final HealthPlatformState platform;

  /// Granted reads. Null on iOS: HealthKit never reveals read grants.
  final Set<HealthReadAccess>? granted;

  const HealthAccessStatus({required this.platform, this.granted});

  static const unknown = HealthAccessStatus(
    platform: HealthPlatformState.available,
  );

  bool get isAvailable => platform == HealthPlatformState.available;

  /// Null when the platform can't tell (iOS).
  bool? has(HealthReadAccess a) => granted?.contains(a);

  /// Runs can be listed: the platform is there and Exercise isn't known to
  /// be off.
  bool get canImport => isAvailable && has(HealthReadAccess.exercise) != false;

  List<HealthReadAccess> get missing => [
    for (final a in HealthReadAccess.values)
      if (has(a) == false) a,
  ];

  static HealthAccessStatus fromAndroid(Map<dynamic, dynamic> raw) {
    final platform = switch (raw['sdk']) {
      'available' => HealthPlatformState.available,
      'update_required' => HealthPlatformState.updateRequired,
      _ => HealthPlatformState.notInstalled,
    };
    final perms = {for (final p in (raw['granted'] as List? ?? const [])) '$p'};
    return HealthAccessStatus(
      platform: platform,
      granted: {
        for (final a in HealthReadAccess.values)
          if (perms.contains(a.androidPermission)) a,
      },
    );
  }
}

/// Bridge to Android Health Connect / iOS HealthKit via the `health` package.
/// Used as (a) a fallback live-poll source during a run when no BLE heart
/// rate monitor is connected, and (b) an authoritative backfill at save time
/// to reconcile/fill gaps. Every call is best-effort — failures return
/// null/empty rather than throwing, so a missing/denied health source never
/// crashes or blocks a run.
class HealthBridgeService {
  HealthBridgeService._();
  static final HealthBridgeService instance = HealthBridgeService._();

  final Health _health = Health();
  bool _configured = false;

  static const _types = [HealthDataType.HEART_RATE, HealthDataType.STEPS];

  /// Everything a watch-run import reads. On Android sessions are listed by
  /// the native channel (distance + steps only) - never request
  /// TOTAL_CALORIES_BURNED: Play rejected 1.0.5+18 for it, since in-app
  /// calories are estimated, not read from Health Connect.
  static List<HealthDataType> get _importTypes => Platform.isIOS
      ? const [
          HealthDataType.WORKOUT,
          HealthDataType.HEART_RATE,
          HealthDataType.STEPS,
          HealthDataType.DISTANCE_WALKING_RUNNING,
          HealthDataType.ACTIVE_ENERGY_BURNED,
        ]
      : const [
          HealthDataType.WORKOUT,
          HealthDataType.HEART_RATE,
          HealthDataType.STEPS,
          HealthDataType.DISTANCE_DELTA,
        ];

  static const _routeChannel = MethodChannel('endura/health_routes');

  Future<void> _ensureConfigured() async {
    if (_configured) return;
    await _health.configure();
    _configured = true;
  }

  /// Triggers the native OS consent screen (Health Connect/HealthKit). Only
  /// call this from an explicit user action (e.g. tapping the Settings
  /// "Health Connect" tile) — never from a background timer, since it can
  /// surface a system permission dialog unprompted.
  Future<bool> requestPermissions() async {
    try {
      await _ensureConfigured();
      return await _health.requestAuthorization(List.of(_types));
    } catch (e) {
      debugPrint('[HealthBridgeService] requestPermissions failed: $e');
      return false;
    }
  }

  /// Safe to call anywhere (background timers, save-time backfill) — a real
  /// permission-status check, never triggers the OS consent flow.
  Future<bool> hasPermissions() async {
    try {
      await _ensureConfigured();
      return await _health.hasPermissions(List.of(_types)) ?? false;
    } catch (e) {
      debugPrint('[HealthBridgeService] hasPermissions failed: $e');
      return false;
    }
  }

  /// Asks for everything watch-run import needs, plus GPS route access. Only
  /// from an explicit user action - it shows the OS consent screens. Returns
  /// true when the core read access was granted (route access is optional: a
  /// run without it imports without a map).
  ///
  /// The plugin reports success when ANY permission was granted, so the
  /// answer comes from [accessStatus] instead: true only when Exercise is.
  Future<bool> requestImportPermissions() async {
    try {
      await _ensureConfigured();
      final granted = await _health.requestAuthorization(List.of(_importTypes));
      if (!granted) return false;
      try {
        await _routeChannel.invokeMethod<bool>('requestRouteAccess');
      } catch (e) {
        debugPrint('[HealthBridgeService] route access request failed: $e');
      }
      return (await accessStatus()).canImport;
    } catch (e) {
      debugPrint('[HealthBridgeService] requestImportPermissions failed: $e');
      return false;
    }
  }

  /// Whether runs can be listed (Exercise read granted). HealthKit never
  /// reveals read grants, so iOS reports true and lets the read itself come
  /// back empty - callers also gate on the athlete having opted in.
  Future<bool> hasImportPermissions() async => (await accessStatus()).canImport;

  /// Platform availability and the reads actually granted. Never shows a
  /// dialog.
  Future<HealthAccessStatus> accessStatus() async {
    if (!Platform.isAndroid) return HealthAccessStatus.unknown;
    try {
      final raw = await _routeChannel.invokeMapMethod<dynamic, dynamic>(
        'status',
      );
      if (raw == null) {
        return const HealthAccessStatus(
          platform: HealthPlatformState.notInstalled,
          granted: {},
        );
      }
      return HealthAccessStatus.fromAndroid(raw);
    } catch (e) {
      debugPrint('[HealthBridgeService] accessStatus failed: $e');
      return const HealthAccessStatus(
        platform: HealthPlatformState.available,
        granted: {},
      );
    }
  }

  /// Opens Endura's Health Connect permissions (or the Health Connect app).
  /// The way back after Android stops showing the consent dialog.
  Future<bool> openHealthSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _routeChannel.invokeMethod<bool>('openSettings') ?? false;
    } catch (e) {
      debugPrint('[HealthBridgeService] openHealthSettings failed: $e');
      return false;
    }
  }

  /// Play Store page to install / update Health Connect (Android 13 and
  /// below, where it isn't built in).
  Future<void> installHealthConnect() async {
    try {
      await _health.installHealthConnect();
    } catch (e) {
      debugPrint('[HealthBridgeService] installHealthConnect failed: $e');
    }
  }

  /// Running workouts (outdoor + treadmill) within [start, end]. Throws
  /// [HealthReadException] when the platform refuses the read, so callers
  /// can tell "no runs" from "couldn't read".
  Future<List<HealthRunWorkout>> fetchRunWorkouts(
    DateTime start,
    DateTime end,
  ) async {
    if (Platform.isAndroid) return _fetchAndroidRunSessions(start, end);
    try {
      await _ensureConfigured();
      final points = await _health.getHealthDataFromTypes(
        types: [HealthDataType.WORKOUT],
        startTime: start,
        endTime: end,
      );
      final runs = <HealthRunWorkout>[];
      for (final p in points) {
        final v = p.value;
        if (v is! WorkoutHealthValue) continue;
        if (v.workoutActivityType != HealthWorkoutActivityType.RUNNING &&
            v.workoutActivityType !=
                HealthWorkoutActivityType.RUNNING_TREADMILL) {
          continue;
        }
        if (p.uuid.isEmpty) continue;
        runs.add(
          HealthRunWorkout(
            id: p.uuid,
            start: p.dateFrom,
            end: p.dateTo,
            distanceM: v.totalDistance?.toDouble(),
            calories: v.totalEnergyBurned?.toDouble(),
            steps: v.totalSteps,
            sourceName: p.sourceName,
            manualEntry: p.recordingMethod == RecordingMethod.manual,
          ),
        );
      }
      return runs;
    } catch (e) {
      debugPrint('[HealthBridgeService] fetchRunWorkouts failed: $e');
      throw HealthReadException('$e');
    }
  }

  /// Android: the plugin's WORKOUT read needs the calories permission, so
  /// sessions come from the native channel instead.
  Future<List<HealthRunWorkout>> _fetchAndroidRunSessions(
    DateTime start,
    DateTime end,
  ) async {
    try {
      final raw = await _routeChannel
          .invokeListMethod<dynamic>('listRunSessions', {
            'startMs': start.millisecondsSinceEpoch,
            'endMs': end.millisecondsSinceEpoch,
          });
      final runs = <HealthRunWorkout>[];
      for (final s in raw ?? const []) {
        if (s is! Map) continue;
        final id = s['id'] as String? ?? '';
        final startMs = (s['start'] as num?)?.toInt();
        final endMs = (s['end'] as num?)?.toInt();
        if (id.isEmpty || startMs == null || endMs == null) continue;
        runs.add(
          HealthRunWorkout(
            id: id,
            start: DateTime.fromMillisecondsSinceEpoch(startMs),
            end: DateTime.fromMillisecondsSinceEpoch(endMs),
            distanceM: (s['distanceM'] as num?)?.toDouble(),
            steps: (s['steps'] as num?)?.toInt(),
            sourceName: s['source'] as String? ?? '',
            manualEntry: s['manual'] == true,
          ),
        );
      }
      return runs;
    } on PlatformException catch (e) {
      debugPrint('[HealthBridgeService] listRunSessions failed: $e');
      throw HealthReadException(e.message ?? e.code);
    }
  }

  /// GPS route + same-app distance of workout [id]. With [allowPrompt] the
  /// Android per-run consent screen may show when blanket route access isn't
  /// granted - only pass it from a user tap.
  Future<HealthRoute> fetchWorkoutRoute(
    String id, {
    bool allowPrompt = false,
  }) async {
    try {
      final raw = await _routeChannel.invokeMapMethod<String, dynamic>(
        'readSession',
        {'id': id, 'allowPrompt': allowPrompt},
      );
      if (raw == null) return HealthRoute.unavailable;
      final points = <HealthRoutePoint>[];
      for (final p in (raw['route'] as List? ?? const [])) {
        if (p is! Map) continue;
        final t = (p['t'] as num?)?.toInt();
        final lat = (p['lat'] as num?)?.toDouble();
        final lng = (p['lng'] as num?)?.toDouble();
        if (t == null || lat == null || lng == null) continue;
        points.add(
          HealthRoutePoint(
            DateTime.fromMillisecondsSinceEpoch(t),
            lat,
            lng,
            (p['alt'] as num?)?.toDouble(),
          ),
        );
      }
      return HealthRoute(
        status: raw['routeStatus'] as String? ?? 'unavailable',
        points: points,
        distanceM: (raw['distanceM'] as num?)?.toDouble(),
      );
    } catch (e) {
      debugPrint('[HealthBridgeService] fetchWorkoutRoute failed: $e');
      return HealthRoute.unavailable;
    }
  }

  Future<List<HealthHrSample>> fetchHeartRateSeries(
    DateTime start,
    DateTime end,
  ) async {
    try {
      await _ensureConfigured();
      final points = await _health.getHealthDataFromTypes(
        types: [HealthDataType.HEART_RATE],
        startTime: start,
        endTime: end,
      );
      final samples = <HealthHrSample>[];
      for (final p in points) {
        final bpm = _asBpm(p);
        if (bpm != null) samples.add(HealthHrSample(p.dateFrom, bpm));
      }
      return samples;
    } catch (e) {
      debugPrint('[HealthBridgeService] fetchHeartRateSeries failed: $e');
      return [];
    }
  }

  int? _asBpm(HealthDataPoint p) {
    final v = p.value;
    if (v is NumericHealthValue) return v.numericValue.round();
    return null;
  }

  Future<int?> fetchAverageHeartRate(DateTime start, DateTime end) async {
    final series = await fetchHeartRateSeries(start, end);
    if (series.isEmpty) return null;
    final sum = series.fold<int>(0, (acc, s) => acc + s.bpm);
    return (sum / series.length).round();
  }

  Future<int?> fetchPeakHeartRate(DateTime start, DateTime end) async {
    final series = await fetchHeartRateSeries(start, end);
    if (series.isEmpty) return null;
    return series.map((s) => s.bpm).reduce((a, b) => a > b ? a : b);
  }

  /// Health Connect/HealthKit don't expose a direct "instantaneous cadence"
  /// record on most devices — this derives a coarse average spm from STEPS
  /// records over the window. Used only when BLE RSC never connected for
  /// the run; never presented as a live/instant value.
  Future<int?> fetchAverageCadence(DateTime start, DateTime end) async {
    try {
      await _ensureConfigured();
      final points = await _health.getHealthDataFromTypes(
        types: [HealthDataType.STEPS],
        startTime: start,
        endTime: end,
      );
      if (points.isEmpty) return null;
      double totalSteps = 0;
      for (final p in points) {
        final v = p.value;
        if (v is NumericHealthValue) totalSteps += v.numericValue.toDouble();
      }
      final minutes = end.difference(start).inSeconds / 60.0;
      if (minutes <= 0 || totalSteps <= 0) return null;
      return (totalSteps / minutes).round();
    } catch (e) {
      debugPrint('[HealthBridgeService] fetchAverageCadence failed: $e');
      return null;
    }
  }
}
