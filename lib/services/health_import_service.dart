// lib/services/health_import_service.dart

import 'dart:convert';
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

/// Where one watch run found in Health Connect / Apple Health stands.
enum WatchRunState {
  /// Saved in Endura and read back intact.
  imported,

  /// Not in Endura yet - can be imported.
  ready,

  /// The last import attempt failed; [WatchRunEntry.reason] says why.
  failed,

  /// The athlete chose Skip.
  skipped,

  /// Was imported, then deleted from Endura.
  removed,

  /// Overlaps a run already in Endura (recorded live on the phone too).
  alreadyInEndura,

  /// Typed in by hand - no real data to import.
  manualEntry,
}

/// One watch run and its import state, for the Watch imports screen.
class WatchRunEntry {
  final HealthRunWorkout workout;
  final WatchRunState state;

  /// Why it failed / what happened, in the athlete's words.
  final String? reason;

  /// What an imported run is missing ("No map: route access not allowed").
  final List<String> warnings;

  /// The saved run, for [WatchRunState.imported].
  final RunRecord? run;

  const WatchRunEntry({
    required this.workout,
    required this.state,
    this.reason,
    this.warnings = const [],
    this.run,
  });

  bool get canImport =>
      state == WatchRunState.ready ||
      state == WatchRunState.failed ||
      state == WatchRunState.skipped ||
      state == WatchRunState.removed;
}

/// Everything the Watch imports screen and the Settings row show: real
/// platform access plus every watch run in the lookback, newest first.
class WatchImportScan {
  final bool enabled;
  final HealthAccessStatus access;
  final List<WatchRunEntry> entries;
  final DateTime checkedAt;

  /// Health Connect / HealthKit refused or failed the read (not "no runs").
  final String? readError;

  const WatchImportScan({
    required this.enabled,
    required this.access,
    required this.entries,
    required this.checkedAt,
    this.readError,
  });

  int count(WatchRunState s) => entries.where((e) => e.state == s).length;

  List<WatchRunEntry> get ready => [
    for (final e in entries)
      if (e.state == WatchRunState.ready) e,
  ];
}

/// Result of one import attempt, after the saved run was read back.
class WatchImportOutcome {
  final bool ok;
  final String? reason;
  final List<String> warnings;
  final int? runId;

  const WatchImportOutcome.imported(this.runId, this.warnings)
    : ok = true,
      reason = null;

  const WatchImportOutcome.failed(String this.reason)
    : ok = false,
      warnings = const [],
      runId = null;
}

/// What a batch import did - shown as-is, never rounded up to "success".
class WatchImportSummary {
  final int imported;
  final int failed;
  final int withWarnings;

  const WatchImportSummary({
    this.imported = 0,
    this.failed = 0,
    this.withWarnings = 0,
  });
}

/// One line of the import log: the last attempt for a watch run.
@visibleForTesting
class ImportLogEntry {
  final bool imported;
  final String? reason;
  final List<String> warnings;
  final DateTime at;

  const ImportLogEntry({
    required this.imported,
    required this.at,
    this.reason,
    this.warnings = const [],
  });

  Map<String, Object?> toJson() => {
    's': imported ? 'imported' : 'failed',
    if (reason != null) 'r': reason,
    if (warnings.isNotEmpty) 'w': warnings,
    'at': at.toIso8601String(),
  };

  static ImportLogEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final at = DateTime.tryParse('${raw['at']}');
    if (at == null) return null;
    return ImportLogEntry(
      imported: raw['s'] == 'imported',
      reason: raw['r'] as String?,
      warnings: [for (final w in (raw['w'] as List? ?? const [])) '$w'],
      at: at,
    );
  }
}

/// Brings runs recorded on a watch (Garmin, Apple Watch, Samsung, Pixel ...)
/// into Endura via Health Connect / Apple Health.
///
/// Opt-in: nothing is read until the athlete turns it on. [scan] lists every
/// running workout from the last [lookback] with its real state, and
/// [importWorkouts] saves the ones the athlete confirms - each one read back
/// from the database before it counts as imported. Never imports silently,
/// never reports a success it didn't verify.
class HealthImportService {
  HealthImportService._();
  static final HealthImportService instance = HealthImportService._();

  static const lookback = Duration(days: 30);

  static const _enabledKey = 'health_import_enabled';
  static const _skippedKey = 'health_import_skipped_ids';
  static const _logKey = 'health_import_log';

  /// Bumped after an import / skip so listening cards refresh.
  final ValueNotifier<int> changes = ValueNotifier(0);

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_enabledKey) ?? false;
  }

  /// Shows the OS consent screens and turns import on when Exercise read
  /// access is granted. Call only from a user tap.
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

  /// Turns import back on without asking for permissions again: Undo after
  /// "Stop importing watch runs".
  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, true);
    changes.value++;
  }

  /// Real access + every watch run in the lookback with its state. Reads
  /// Health Connect only when import is on; never shows a dialog.
  Future<WatchImportScan> scan({DateTime? now}) async {
    final end = now ?? DateTime.now();
    final enabled = await isEnabled();
    final access = await HealthBridgeService.instance.accessStatus();
    if (!enabled || !access.canImport) {
      return WatchImportScan(
        enabled: enabled,
        access: access,
        entries: const [],
        checkedAt: end,
      );
    }

    final start = end.subtract(lookback);
    final List<HealthRunWorkout> workouts;
    try {
      workouts = await HealthBridgeService.instance.fetchRunWorkouts(
        start,
        end,
      );
    } on HealthReadException catch (e) {
      return WatchImportScan(
        enabled: enabled,
        access: access,
        entries: const [],
        checkedAt: end,
        readError: e.message,
      );
    }

    final imported = await DatabaseService.instance
        .getImportedRunsByExternalId();
    final prefs = await SharedPreferences.getInstance();
    final skipped = (prefs.getStringList(_skippedKey) ?? const []).toSet();
    final existing = await DatabaseService.instance.getRunWindowsSince(
      start.subtract(const Duration(days: 1)),
    );

    return WatchImportScan(
      enabled: enabled,
      access: access,
      entries: classify(
        workouts,
        importedRuns: imported,
        skippedIds: skipped,
        log: _readLog(prefs),
        existingRuns: existing,
      ),
      checkedAt: end,
    );
  }

  /// Watch runs ready to import (the History card). Failed ones live on the
  /// Watch imports screen, so a run that can't import doesn't nag forever.
  Future<List<HealthRunWorkout>> pendingWorkouts({DateTime? now}) async {
    try {
      final s = await scan(now: now);
      return [for (final e in s.ready) e.workout];
    } catch (e) {
      debugPrint('[HealthImport] pendingWorkouts failed: $e');
      return [];
    }
  }

  /// Imports [workouts] oldest first, each verified. May show the Android
  /// per-run route consent screen, so call only from a user tap.
  Future<WatchImportSummary> importWorkouts(
    List<HealthRunWorkout> workouts,
  ) async {
    final access = await HealthBridgeService.instance.accessStatus();
    String? shoeId;
    try {
      shoeId = (await ShoeService.instance.shoeForNewRun())?.id;
    } catch (e) {
      debugPrint('[HealthImport] shoe lookup skipped: $e');
    }

    var imported = 0;
    var failed = 0;
    var withWarnings = 0;
    var withRoute = 0;
    final sources = <String>{};
    // Oldest first, so profile aggregates and best efforts build in order.
    final ordered = [...workouts]..sort((a, b) => a.start.compareTo(b.start));
    for (final w in ordered) {
      final outcome = await _importOne(w, access: access, shoeId: shoeId);
      await _writeLog(
        w.id,
        ImportLogEntry(
          imported: outcome.ok,
          reason: outcome.reason,
          warnings: outcome.warnings,
          at: DateTime.now(),
        ),
      );
      if (outcome.ok) {
        imported++;
        if (outcome.warnings.isNotEmpty) withWarnings++;
        if (!outcome.warnings.any((x) => x.startsWith('No map'))) withRoute++;
        sources.add(friendlySourceName(w.sourceName));
        await _unskip(w.id);
      } else {
        failed++;
        await Analytics.healthRunImportFailed(reason: outcome.reason ?? '');
      }
    }
    if (imported > 0 || failed > 0) {
      await Analytics.healthRunsImported(
        count: imported,
        withRoute: withRoute,
        sources: sources.toList(),
        failed: failed,
      );
    }
    changes.value++;
    return WatchImportSummary(
      imported: imported,
      failed: failed,
      withWarnings: withWarnings,
    );
  }

  Future<WatchImportOutcome> _importOne(
    HealthRunWorkout w, {
    required HealthAccessStatus access,
    String? shoeId,
  }) async {
    try {
      final route = await HealthBridgeService.instance.fetchWorkoutRoute(
        w.id,
        allowPrompt: true,
      );
      final hr = await HealthBridgeService.instance.fetchHeartRateSeries(
        w.start,
        w.end,
      );
      final run = HealthWorkoutConverter.toRunRecord(
        workout: w,
        route: route,
        heartRate: hr,
        source: Platform.isIOS
            ? RunSource.appleHealth
            : RunSource.healthConnect,
        sourceApp: friendlySourceName(w.sourceName),
        shoeId: shoeId,
      );
      if (run == null) {
        return WatchImportOutcome.failed(rejectReason(w, route, access));
      }

      final id = await RunIngestionService.instance.ingest(run);
      if (id <= 0) {
        return const WatchImportOutcome.failed(
          "Couldn't save the run on this phone",
        );
      }

      // Read it back: only a run that is really there, intact, counts.
      final saved = await DatabaseService.instance.getRunById(id);
      if (saved == null ||
          saved.externalId != w.id ||
          saved.distanceKm <= 0 ||
          saved.durationSeconds <= 0) {
        if (saved != null) await DatabaseService.instance.deleteRun(id);
        return const WatchImportOutcome.failed(
          "Saved, but the run didn't read back correctly",
        );
      }
      return WatchImportOutcome.imported(
        id,
        importWarnings(saved, route, access),
      );
    } catch (e) {
      debugPrint('[HealthImport] import of ${w.id} failed: $e');
      return const WatchImportOutcome.failed(
        'Something went wrong reading this run',
      );
    }
  }

  /// Why the converter turned [w] down, mirroring its checks.
  @visibleForTesting
  static String rejectReason(
    HealthRunWorkout w,
    HealthRoute route,
    HealthAccessStatus access,
  ) {
    final seconds = w.end.difference(w.start).inSeconds;
    if (seconds < HealthWorkoutConverter.minDurationSeconds) {
      return 'Shorter than a minute';
    }
    final reported = route.distanceM ?? w.distanceM;
    if ((reported == null || reported <= 0) && route.points.length < 2) {
      if (access.has(HealthReadAccess.distance) == false) {
        return 'No distance: Distance access is off';
      }
      return 'No distance recorded for this run';
    }
    return 'Shorter than '
        '${HealthWorkoutConverter.minDistanceM.toStringAsFixed(0)} m';
  }

  /// What a verified import is missing, so "imported" never overstates it.
  @visibleForTesting
  static List<String> importWarnings(
    RunRecord saved,
    HealthRoute route,
    HealthAccessStatus access,
  ) {
    final warnings = <String>[];
    if (saved.routePolyline.isEmpty) {
      warnings.add(switch (route.status) {
        'consent_required' => 'No map: route access not allowed',
        'none' => 'No map: the watch app shared no GPS route',
        'data' => 'No map: GPS track was unusable',
        _ => "No map: route couldn't be read",
      });
    }
    if (saved.avgHeartRate == null) {
      warnings.add(
        access.has(HealthReadAccess.heartRate) == false
            ? 'No heart rate: Heart rate access is off'
            : 'No heart rate recorded',
      );
    }
    return warnings;
  }

  /// Never offer these workouts again (undone by importing them).
  Future<void> skip(List<HealthRunWorkout> workouts) async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getStringList(_skippedKey) ?? const [];
    // Ids older than the lookback can't come back; keep the list bounded.
    final merged = {...current, for (final w in workouts) w.id}.toList();
    final bounded = merged.length > 500
        ? merged.sublist(merged.length - 500)
        : merged;
    await prefs.setStringList(_skippedKey, bounded);
    changes.value++;
  }

  Future<void> _unskip(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getStringList(_skippedKey) ?? const [];
    if (!current.contains(id)) return;
    await prefs.setStringList(_skippedKey, [
      for (final s in current)
        if (s != id) s,
    ]);
  }

  Map<String, ImportLogEntry> _readLog(SharedPreferences prefs) {
    try {
      final raw = jsonDecode(prefs.getString(_logKey) ?? '{}');
      if (raw is! Map) return {};
      return {
        for (final e in raw.entries)
          '${e.key}': ?ImportLogEntry.fromJson(e.value),
      };
    } catch (e) {
      debugPrint('[HealthImport] import log unreadable: $e');
      return {};
    }
  }

  Future<void> _writeLog(String id, ImportLogEntry entry) async {
    final prefs = await SharedPreferences.getInstance();
    final log = _readLog(prefs)..[id] = entry;
    // Newest 300 attempts; older ones are past the lookback anyway.
    final kept = log.entries.toList()
      ..sort((a, b) => b.value.at.compareTo(a.value.at));
    await prefs.setString(
      _logKey,
      jsonEncode({for (final e in kept.take(300)) e.key: e.value.toJson()}),
    );
  }

  /// Gives every watch workout its state, newest first. Workouts Endura
  /// wrote itself are dropped.
  @visibleForTesting
  static List<WatchRunEntry> classify(
    List<HealthRunWorkout> workouts, {
    required Map<String, RunRecord> importedRuns,
    required Set<String> skippedIds,
    required Map<String, ImportLogEntry> log,
    required List<(DateTime, DateTime)> existingRuns,
  }) {
    final entries = <WatchRunEntry>[];
    for (final w in workouts) {
      if (_isEndura(w.sourceName)) continue;
      final run = importedRuns[w.id];
      final last = log[w.id];
      final WatchRunEntry entry;
      if (run != null) {
        entry = WatchRunEntry(
          workout: w,
          state: WatchRunState.imported,
          run: run,
          // Imported before the log existed: say what the row itself lacks.
          warnings: last?.imported == true
              ? last!.warnings
              : [
                  if (run.routePolyline.isEmpty) 'No map',
                  if (run.avgHeartRate == null) 'No heart rate recorded',
                ],
        );
      } else if (w.manualEntry) {
        // Typed-in runs carry no recorded data and would let anyone pad
        // their stats, so they never import - but the row says why.
        entry = WatchRunEntry(
          workout: w,
          state: WatchRunState.manualEntry,
          reason:
              'Typed in by hand in ${friendlySourceName(w.sourceName)}. '
              'Only runs recorded by a watch or app can be imported.',
        );
      } else if (last?.imported == true) {
        entry = WatchRunEntry(
          workout: w,
          state: WatchRunState.removed,
          reason: 'Deleted from Endura',
        );
      } else if (skippedIds.contains(w.id)) {
        entry = WatchRunEntry(workout: w, state: WatchRunState.skipped);
      } else if (existingRuns.any((r) => _overlapSeconds(w, r) >= 60)) {
        entry = WatchRunEntry(
          workout: w,
          state: WatchRunState.alreadyInEndura,
          reason: 'This run is already in Endura (recorded at the same time).',
        );
      } else if (last != null) {
        entry = WatchRunEntry(
          workout: w,
          state: WatchRunState.failed,
          reason: last.reason,
        );
      } else {
        entry = WatchRunEntry(workout: w, state: WatchRunState.ready);
      }
      entries.add(entry);
    }
    entries.sort((a, b) => b.workout.start.compareTo(a.workout.start));
    return entries;
  }

  static bool _isEndura(String source) {
    final s = source.toLowerCase();
    return s == 'com.hari.endura' ||
        s == 'com.hari.endura.debug' ||
        s == 'endura';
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
      'com.google.android.apps.healthdata': 'Health Connect',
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
