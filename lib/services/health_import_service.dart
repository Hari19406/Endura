// lib/services/health_import_service.dart

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/run_source.dart';
import '../utils/database_service.dart';
import '../utils/health_workout_converter.dart';
import 'analytics_service.dart';
import 'health_bridge_service.dart';
import 'run_ingestion_service.dart';
import 'shoe_service.dart';

/// Brings runs recorded on a watch (Garmin, Apple Watch, Samsung, Pixel ...)
/// into Endura via Health Connect / Apple Health.
///
/// Opt-in: nothing is read until the athlete turns it on in Settings. After
/// that, [pendingWorkouts] lists running workouts from the last
/// [lookback] that aren't in Endura yet, and [importWorkouts] saves the ones
/// the athlete confirms. Never imports silently.
class HealthImportService {
  HealthImportService._();
  static final HealthImportService instance = HealthImportService._();

  static const lookback = Duration(days: 30);

  static const _enabledKey = 'health_import_enabled';
  static const _skippedKey = 'health_import_skipped_ids';

  /// Bumped after an import / skip so listening cards refresh.
  final ValueNotifier<int> changes = ValueNotifier(0);

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_enabledKey) ?? false;
  }

  /// Shows the OS consent screens and turns import on when read access is
  /// granted. Call only from a user tap.
  Future<bool> enable() async {
    final granted = await HealthBridgeService.instance
        .requestImportPermissions();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, granted);
    await Analytics.healthImportEnabled(granted: granted);
    changes.value++;
    return granted;
  }

  Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, false);
    changes.value++;
  }

  /// Watch runs not yet imported, skipped, or also recorded live in Endura,
  /// newest first. Empty when import is off or access was revoked.
  Future<List<HealthRunWorkout>> pendingWorkouts({DateTime? now}) async {
    try {
      if (!await isEnabled()) return [];
      if (!await HealthBridgeService.instance.hasImportPermissions()) {
        return [];
      }
      final end = now ?? DateTime.now();
      final start = end.subtract(lookback);
      final workouts = await HealthBridgeService.instance.fetchRunWorkouts(
        start,
        end,
      );
      if (workouts.isEmpty) return [];

      final imported = await DatabaseService.instance.getImportedExternalIds();
      final prefs = await SharedPreferences.getInstance();
      final skipped = (prefs.getStringList(_skippedKey) ?? const []).toSet();
      final liveRuns = await DatabaseService.instance.getRunWindowsSince(
        start.subtract(const Duration(days: 1)),
      );

      final pending = filterPending(
        workouts,
        importedIds: imported,
        skippedIds: skipped,
        existingRuns: liveRuns,
      )..sort((a, b) => b.start.compareTo(a.start));
      return pending;
    } catch (e) {
      debugPrint('[HealthImport] pendingWorkouts failed: $e');
      return [];
    }
  }

  /// Saves [workouts] as Endura runs. Returns how many were imported. May show
  /// the Android per-run route consent screen, so call only from a user tap.
  Future<int> importWorkouts(List<HealthRunWorkout> workouts) async {
    final source = Platform.isIOS
        ? RunSource.appleHealth
        : RunSource.healthConnect;
    String? shoeId;
    try {
      shoeId = (await ShoeService.instance.shoeForNewRun())?.id;
    } catch (e) {
      debugPrint('[HealthImport] shoe lookup skipped: $e');
    }

    var count = 0;
    var withRoute = 0;
    final sources = <String>{};
    final skippedAsInvalid = <String>[];
    // Oldest first, so profile aggregates and best efforts build in order.
    final ordered = [...workouts]..sort((a, b) => a.start.compareTo(b.start));
    for (final w in ordered) {
      try {
        final route = await HealthBridgeService.instance.fetchWorkoutRoute(
          w.id,
          allowPrompt: true,
        );
        final hr = await HealthBridgeService.instance.fetchHeartRateSeries(
          w.start,
          w.end,
        );
        final app = friendlySourceName(w.sourceName);
        final run = HealthWorkoutConverter.toRunRecord(
          workout: w,
          route: route,
          heartRate: hr,
          source: source,
          sourceApp: app,
          shoeId: shoeId,
        );
        if (run == null) {
          // Too short / no distance: don't offer it again.
          skippedAsInvalid.add(w.id);
          continue;
        }
        final id = await RunIngestionService.instance.ingest(run);
        if (id <= 0) continue;
        count++;
        if (run.routePolyline.isNotEmpty) withRoute++;
        sources.add(app);
      } catch (e) {
        debugPrint('[HealthImport] import of ${w.id} failed: $e');
      }
    }
    if (skippedAsInvalid.isNotEmpty) await _addSkipped(skippedAsInvalid);
    if (count > 0) {
      await Analytics.healthRunsImported(
        count: count,
        withRoute: withRoute,
        sources: sources.toList(),
      );
    }
    changes.value++;
    return count;
  }

  /// Never offer these workouts again.
  Future<void> skip(List<HealthRunWorkout> workouts) async {
    await _addSkipped([for (final w in workouts) w.id]);
    changes.value++;
  }

  Future<void> _addSkipped(List<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getStringList(_skippedKey) ?? const [];
    // Ids older than the lookback can't come back; keep the list bounded.
    final merged = {...current, ...ids}.toList();
    final bounded = merged.length > 500
        ? merged.sublist(merged.length - 500)
        : merged;
    await prefs.setStringList(_skippedKey, bounded);
  }

  /// Drops workouts already imported or skipped, typed in by hand, written by
  /// Endura itself, or overlapping a run already in Endura (the athlete
  /// recorded it live on the phone too).
  @visibleForTesting
  static List<HealthRunWorkout> filterPending(
    List<HealthRunWorkout> workouts, {
    required Set<String> importedIds,
    required Set<String> skippedIds,
    required List<(DateTime, DateTime)> existingRuns,
  }) {
    return [
      for (final w in workouts)
        if (!importedIds.contains(w.id) &&
            !skippedIds.contains(w.id) &&
            !w.manualEntry &&
            !_isEndura(w.sourceName) &&
            !existingRuns.any((r) => _overlapSeconds(w, r) >= 60))
          w,
    ];
  }

  static bool _isEndura(String source) {
    final s = source.toLowerCase();
    return s == 'com.hari.endura' || s == 'endura';
  }

  static int _overlapSeconds(HealthRunWorkout w, (DateTime, DateTime) r) {
    final start = w.start.isAfter(r.$1) ? w.start : r.$1;
    final end = w.end.isBefore(r.$2) ? w.end : r.$2;
    return end.difference(start).inSeconds;
  }

  /// "Garmin Connect" for `com.garmin.android.apps.connectmobile`. iOS already
  /// reports display names, which pass through unchanged.
  static String friendlySourceName(String source) {
    const known = {
      'com.garmin.android.apps.connectmobile': 'Garmin Connect',
      'com.sec.android.app.shealth': 'Samsung Health',
      'com.google.android.apps.fitness': 'Google Fit',
      'com.fitbit.FitbitMobile': 'Fitbit',
      'com.google.android.apps.wearables.maestro.companion': 'Pixel Watch',
      'com.coros.coros': 'COROS',
      'fi.polar.polarflow': 'Polar Flow',
      'com.stt.android.suunto': 'Suunto',
      'com.huami.watch.hmwatchmanager': 'Zepp',
      'com.huawei.health': 'Huawei Health',
      'com.strava': 'Strava',
      'com.nike.plusgps': 'Nike Run Club',
      'com.wahoofitness.fitness': 'Wahoo',
    };
    final hit = known[source];
    if (hit != null) return hit;
    // An unknown Android package: no friendly name, let the platform label win.
    if (source.contains('.') && !source.contains(' ')) {
      return Platform.isIOS ? 'Apple Health' : 'Health Connect';
    }
    return source.isEmpty ? 'Health Connect' : source;
  }
}
