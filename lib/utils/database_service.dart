// lib/utils/database_service.dart

import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'stats.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import '../services/best_efforts_service.dart';
import '../models/run_details.dart';
import '../models/run_visibility.dart';
import '../models/run_weather.dart';
import 'observed_performance.dart' show ObservedEffort, ObservedPerformance;
import 'race_history.dart' show RaceRun;
import 'trend_analytics.dart' show BestEffortPoint, TrendRun;
import 'weather_analytics.dart' show WeatherRun;

class RunRecord {
  final int? id;
  final double distanceKm;
  final String averagePace;
  final int durationSeconds;
  final DateTime date;
  final String routePolyline;
  final String workoutType;
  final bool syncedToCloud;
  final double? csValueAtTime;
  // ── RPE (1–10). Null until the user rates the run. ──────────────────────
  final int? rpe;
  // ── Elevation gain in meters, accumulated from GPS altitude during the
  // main-set phase only (matches distanceKm/durationSeconds scope). 0 for
  // runs recorded before this field existed. ─────────────────────────────
  final double elevationGain;
  // ── Per-km splits as [{'km': 1, 'seconds': 320}, ...], main-set only.
  // Empty for runs recorded before this field existed or under 1km. ──────
  final List<Map<String, dynamic>> splits;
  // ── Wall-clock elapsed seconds including paused time (vs durationSeconds,
  // which is moving time). Null for runs recorded before this field existed
  // or for runs with no pauses (nothing new to show over durationSeconds).
  final int? elapsedSeconds;
  // ── Heart rate / cadence summaries. Null when no BLE HR/cadence monitor or
  // Health Connect/HealthKit source was available for that run — never a
  // fabricated/estimated value. ───────────────────────────────────────────
  final int? avgHeartRate;
  final int? peakHeartRate;
  final int? avgCadence;
  final int? peakCadence;
  // ── Grade-adjusted average pace, same "mm:ss" shape as averagePace. Null
  // if fewer than 2 track samples have both altitude and pace. ───────────
  final String? gapAveragePace;
  // ── Fine-grained time series captured during the main-set phase (every
  // ~15s or ~150m), backing the pace-trend/elevation-profile/HR/cadence
  // charts. Each entry: {t, d, alt?, pace?, hr?, cad?}. Empty for runs
  // recorded before this field existed. ───────────────────────────────────
  final List<Map<String, dynamic>> trackSamples;

  // ── Link to the plan slot this run fulfilled. Format
  // "<planId>::w<week>::d<weekday>" (see ScheduledWorkoutContext.dayId). Null
  // for free runs and for runs recorded before this field existed. ─────────
  final String? scheduledDayId;

  // ── User-facing run name ("Morning Run", "Week 3 · Cruise Intervals", or
  // whatever the athlete typed on the summary screen). Null for runs recorded
  // before this field existed — readers fall back to a workout-type label. ───
  final String? title;

  // ── Weather the run was done in (temperature, humidity, condition ...),
  // stored as one JSON payload (`weather_json`). Null for runs recorded before
  // this field existed, indoor/manual runs, and runs where the weather lookup
  // failed - never defaulted. ───────────────────────────────────────────────
  final RunWeather? weather;

  // ── Shoe (locker pair id, see Shoe.id) this run was done in. Its distance is
  // counted in that pair's mileage. Null when no shoe was picked, and for runs
  // recorded before this field existed. ─────────────────────────────────────
  final String? shoeId;

  // ── Where the run came from. Null = recorded live by Endura on this phone
  // (every run before this field existed). Imports set [source] to
  // `RunSource.healthConnect` / `RunSource.appleHealth`, [sourceApp] to the
  // app that wrote it ("Garmin Connect", "Samsung Health" ...) and
  // [externalId] to the source's record id, which de-duplicates re-imports. ──
  final String? source;
  final String? sourceApp;
  final String? externalId;

  // ── True once the full telemetry (track samples, full splits, HR/cadence,
  // GAP) is in the cloud `run_telemetry` table, or there was nothing to send.
  // Separate from [syncedToCloud] (the summary row) so runs synced before
  // telemetry backup existed still get backfilled. ─────────────────────────
  final bool telemetrySynced;

  // ── The Supabase `runs.id` this run was uploaded as (or restored from).
  // Null until the first successful upload, for runs synced before this field
  // existed (backfilled lazily — see CloudSyncService.cloudIdFor), and when
  // signed out. Lets edits and deletes target the exact cloud row instead of
  // a date-window match. ────────────────────────────────────────────────────
  final int? cloudId;

  // ── Edit Activity fields. [description] is public with the run;
  // [privateNotes] are the athlete's own (cloud copy in the owner-only
  // `run_telemetry` table). [visibility] decides who can see the run and
  // [hideFromFeed] keeps it out of followers' feeds while it stays on the
  // profile. Null / everyone / false for runs saved before these existed. ──
  final String? description;
  final String? privateNotes;
  final RunVisibility visibility;
  final bool hideFromFeed;

  const RunRecord({
    this.id,
    required this.distanceKm,
    required this.averagePace,
    required this.durationSeconds,
    required this.date,
    required this.routePolyline,
    this.workoutType = 'easy',
    this.syncedToCloud = false,
    this.csValueAtTime,
    this.rpe,
    this.elevationGain = 0,
    this.splits = const [],
    this.elapsedSeconds,
    this.avgHeartRate,
    this.peakHeartRate,
    this.avgCadence,
    this.peakCadence,
    this.gapAveragePace,
    this.trackSamples = const [],
    this.scheduledDayId,
    this.title,
    this.weather,
    this.shoeId,
    this.source,
    this.sourceApp,
    this.externalId,
    this.telemetrySynced = false,
    this.cloudId,
    this.description,
    this.privateNotes,
    this.visibility = RunVisibility.everyone,
    this.hideFromFeed = false,
  });

  Map<String, dynamic> toMap() => {
    if (id != null) 'id': id,
    'distance_km': distanceKm,
    'average_pace': averagePace,
    'duration_seconds': durationSeconds,
    'date': date.toIso8601String(),
    'route_polyline': routePolyline,
    'workout_type': workoutType,
    'synced_to_cloud': syncedToCloud ? 1 : 0,
    'telemetry_synced': telemetrySynced ? 1 : 0,
    'cs_value_at_time': csValueAtTime,
    // rpe (and the new nullable fields below) are intentionally omitted when
    // null so SQLite keeps DEFAULT NULL and existing rows are never
    // accidentally zeroed out.
    if (rpe != null) 'rpe': rpe,
    'elevation_gain': elevationGain,
    'splits_json': jsonEncode(splits),
    if (elapsedSeconds != null) 'elapsed_seconds': elapsedSeconds,
    if (avgHeartRate != null) 'avg_heart_rate': avgHeartRate,
    if (peakHeartRate != null) 'peak_heart_rate': peakHeartRate,
    if (avgCadence != null) 'avg_cadence': avgCadence,
    if (peakCadence != null) 'peak_cadence': peakCadence,
    if (gapAveragePace != null) 'gap_average_pace': gapAveragePace,
    'track_samples_json': jsonEncode(trackSamples),
    if (scheduledDayId != null) 'scheduled_day_id': scheduledDayId,
    if (title != null) 'title': title,
    if (weather != null) 'weather_json': jsonEncode(weather!.toJson()),
    if (shoeId != null) 'shoe_id': shoeId,
    if (source != null) 'source': source,
    if (sourceApp != null) 'source_app': sourceApp,
    if (externalId != null) 'external_id': externalId,
    if (cloudId != null) 'cloud_id': cloudId,
    if (description != null) 'description': description,
    if (privateNotes != null) 'private_notes': privateNotes,
    if (visibility != RunVisibility.everyone) 'visibility': visibility.dbValue,
    if (hideFromFeed) 'hide_from_feed': 1,
  };

  factory RunRecord.fromMap(Map<String, dynamic> map) => RunRecord(
    id: map['id'] as int?,
    distanceKm: (map['distance_km'] as num).toDouble(),
    averagePace: map['average_pace'] as String,
    durationSeconds: map['duration_seconds'] as int,
    date: DateTime.parse(map['date'] as String),
    routePolyline: map['route_polyline'] as String? ?? '',
    workoutType: map['workout_type'] as String? ?? 'easy',
    syncedToCloud: (map['synced_to_cloud'] as int? ?? 0) == 1,
    csValueAtTime: map['cs_value_at_time'] != null
        ? (map['cs_value_at_time'] as num).toDouble()
        : null,
    // Safe cast: column may not exist on very old DB rows returned as null
    rpe: map['rpe'] as int?,
    elevationGain: (map['elevation_gain'] as num?)?.toDouble() ?? 0,
    splits: _decodeSplits(map['splits_json'] as String?),
    elapsedSeconds: map['elapsed_seconds'] as int?,
    avgHeartRate: map['avg_heart_rate'] as int?,
    peakHeartRate: map['peak_heart_rate'] as int?,
    avgCadence: map['avg_cadence'] as int?,
    peakCadence: map['peak_cadence'] as int?,
    gapAveragePace: map['gap_average_pace'] as String?,
    trackSamples: _decodeTrackSamples(map['track_samples_json'] as String?),
    scheduledDayId: map['scheduled_day_id'] as String?,
    title: map['title'] as String?,
    weather: RunWeather.tryParse(map['weather_json']),
    shoeId: map['shoe_id'] as String?,
    source: map['source'] as String?,
    sourceApp: map['source_app'] as String?,
    externalId: map['external_id'] as String?,
    telemetrySynced: (map['telemetry_synced'] as int? ?? 0) == 1,
    cloudId: map['cloud_id'] as int?,
    description: map['description'] as String?,
    privateNotes: map['private_notes'] as String?,
    visibility: RunVisibility.parse(map['visibility']),
    hideFromFeed: (map['hide_from_feed'] as int? ?? 0) == 1,
  );

  static List<Map<String, dynamic>> _decodeSplits(String? json) {
    if (json == null || json.isEmpty) return [];
    try {
      return (jsonDecode(json) as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  static List<Map<String, dynamic>> _decodeTrackSamples(String? json) {
    if (json == null || json.isEmpty) return [];
    try {
      return (jsonDecode(json) as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  /// Converts to RunHistory for consumption by home / you screens.
  /// rpe and durationSeconds are now forwarded correctly.
  RunHistory toRunHistory() => RunHistory(
    distance: distanceKm,
    averagePace: averagePace,
    date: date,
    gpsPoints: _decodePolyline(routePolyline),
    durationSeconds: durationSeconds,
    rpe: rpe,
    workoutType: workoutType,
  );

  static List<Map<String, double>> _decodePolyline(String polyline) =>
      decodePolylineToPoints(polyline);
}

class TrainingStateRecord {
  final int? id;
  final DateTime date;
  final double acuteLoad;
  final double chronicLoad;

  /// Legacy DB column `critical_speed` preserved for backward compatibility.
  final double fitnessAnchorValue;
  final DateTime? lastQualityDate;
  final DateTime? lastLongRunDate;

  const TrainingStateRecord({
    this.id,
    required this.date,
    required this.acuteLoad,
    required this.chronicLoad,
    required this.fitnessAnchorValue,
    this.lastQualityDate,
    this.lastLongRunDate,
  });

  Map<String, dynamic> toMap() => {
    if (id != null) 'id': id,
    'date': date.toIso8601String(),
    'acute_load': acuteLoad,
    'chronic_load': chronicLoad,
    'acwr': 1.0,
    'critical_speed': fitnessAnchorValue,
    'last_quality_date': lastQualityDate?.toIso8601String(),
    'last_long_run_date': lastLongRunDate?.toIso8601String(),
  };

  factory TrainingStateRecord.fromMap(Map<String, dynamic> map) =>
      TrainingStateRecord(
        id: map['id'] as int?,
        date: DateTime.parse(map['date'] as String),
        acuteLoad: (map['acute_load'] as num).toDouble(),
        chronicLoad: (map['chronic_load'] as num).toDouble(),
        fitnessAnchorValue: (map['critical_speed'] as num?)?.toDouble() ?? 0.0,
        lastQualityDate: map['last_quality_date'] != null
            ? DateTime.parse(map['last_quality_date'] as String)
            : null,
        lastLongRunDate: map['last_long_run_date'] != null
            ? DateTime.parse(map['last_long_run_date'] as String)
            : null,
      );
}

/// A single "top N" row in the `best_efforts` table: the fastest recorded
/// continuous segment of [category]'s distance, extracted from one run's
/// telemetry by [BestEffortsService]. Id is deterministic
/// (`'<runId>_<category.name>'`) so recomputing for the same run overwrites
/// rather than duplicates.
class BestEffortRecord {
  final String id;
  final String runId;
  final DistanceCategory category;
  final int elapsedSeconds;
  final DateTime recordedAt;

  const BestEffortRecord({
    required this.id,
    required this.runId,
    required this.category,
    required this.elapsedSeconds,
    required this.recordedAt,
  });

  Map<String, dynamic> toMap() => {
    'id': id,
    'run_id': runId,
    'distance_category': category.name,
    'elapsed_seconds': elapsedSeconds,
    'recorded_at': recordedAt.toIso8601String(),
  };

  factory BestEffortRecord.fromMap(Map<String, dynamic> map) =>
      BestEffortRecord(
        id: map['id'] as String,
        runId: map['run_id'] as String,
        category:
            DistanceCategory.fromKey(map['distance_category'] as String) ??
            DistanceCategory.k5,
        elapsedSeconds: map['elapsed_seconds'] as int,
        recordedAt: DateTime.parse(map['recorded_at'] as String),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// DatabaseService
// ─────────────────────────────────────────────────────────────────────────────

class DatabaseService {
  DatabaseService._();
  static final DatabaseService instance = DatabaseService._();
  static Database? _db;

  /// Test seam: point the service at an already-open (e.g. in-memory ffi)
  /// database. Pass null to reset.
  @visibleForTesting
  static void useDatabaseForTesting(Database? db) => _db = db;

  /// Test seam: create the real, current schema on [db].
  @visibleForTesting
  static Future<void> createSchemaForTesting(Database db) => _createSchema(db);

  Future<Database> get database async {
    _db ??= await _init();
    return _db!;
  }

  Future<Database> _init() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'runapp.db');

    return openDatabase(
      path,
      // ── Version history ─────────────────────────────────────────────────
      // v1 → original schema (no rpe, no cs_value_at_time)
      // v2 → added cs_value_at_time
      // v3 → added rpe
      // v4 → added skip_counts
      // v5 → added achievements
      // v6 → added elevation_gain, splits_json
      // v7 → backfilled free-run rpe=0 rows to NULL (free runs never rate RPE)
      // v8 → added elapsed_seconds, avg/peak heart_rate, avg/peak cadence,
      //      gap_average_pace, track_samples_json
      // v9 → added `shoes` table (offline-first shoe locker; mirrors the
      //      Supabase `shoes` table, syncs best-effort)
      // ────────────────────────────────────────────────────────────────────
      // v10 → added `runs.scheduled_day_id` (direct link from a completed run
      //       to the plan slot it fulfilled; see ScheduledWorkoutContext)
      // v11 → added `best_efforts` table (rolling-window efforts per
      //       benchmark distance, ranked at query time; see BestEffortsService)
      // v12 → added `runs.title` (user-editable run name, set on the summary
      //       screen; NULL for older runs)
      // v13 → added `runs.weather_json` (nullable per-run weather payload;
      //       NULL for older runs and runs without a weather lookup)
      // v14 → added `runs.shoe_id` (locker pair the run was done in; its
      //       distance counts toward that pair's mileage)
      // v15 → added `runs.source`, `runs.source_app`, `runs.external_id`
      //       (runs imported from Health Connect / Apple Health; NULL for
      //       runs recorded live by Endura)
      // v16 → added `runs.telemetry_synced`
      // v17 → added `runs.cloud_id` (Supabase runs.id) and the
      //       `pending_cloud_deletes` queue (runs deleted here whose cloud row
      //       still has to be removed)
      // v18 → added `run_photos` (photos attached to runs; also the upload
      //       outbox — see RunPhotoService)
      // v19 → added `runs.description`, `runs.private_notes`,
      //       `runs.visibility`, `runs.hide_from_feed` (Edit Activity)
      version: 19,
      onCreate: (db, _) => _createSchema(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        // Each migration block is additive and guarded by the old version so
        // it runs exactly once per device regardless of which version the user
        // had installed.

        if (oldVersion < 2) {
          // v1 → v2: cs_value_at_time
          // Wrapped in try/catch so the app never crashes if somehow the
          // column already exists (e.g. manual testing, emulator reuse).
          try {
            await db.execute(
              'ALTER TABLE runs ADD COLUMN cs_value_at_time REAL',
            );
          } catch (e) {
            debugPrint('[DB] cs_value_at_time already exists, skipping: $e');
          }
        }

        if (oldVersion < 3) {
          // v2 → v3: rpe
          try {
            await db.execute('ALTER TABLE runs ADD COLUMN rpe INTEGER');
          } catch (e) {
            debugPrint('[DB] rpe already exists, skipping: $e');
          }
        }

        if (oldVersion < 4) {
          // v3 → v4: skip_counts
          try {
            await db.execute('''
              CREATE TABLE skip_counts (
                workout_type  TEXT    PRIMARY KEY,
                count         INTEGER NOT NULL DEFAULT 0
              )
            ''');
          } catch (e) {
            debugPrint('[DB] skip_counts already exists, skipping: $e');
          }
        }

        if (oldVersion < 5) {
          // v4 → v5: achievements
          try {
            await db.execute('''
              CREATE TABLE achievements (
                type        TEXT    PRIMARY KEY,
                unlocked_at TEXT    NOT NULL,
                tier        INTEGER NOT NULL
              )
            ''');
          } catch (e) {
            debugPrint('[DB] achievements already exists, skipping: $e');
          }
        }

        if (oldVersion < 6) {
          // v5 → v6: elevation_gain, splits_json
          try {
            await db.execute(
              'ALTER TABLE runs ADD COLUMN elevation_gain REAL NOT NULL DEFAULT 0',
            );
          } catch (e) {
            debugPrint('[DB] elevation_gain already exists, skipping: $e');
          }
          try {
            await db.execute(
              "ALTER TABLE runs ADD COLUMN splits_json TEXT NOT NULL DEFAULT '[]'",
            );
          } catch (e) {
            debugPrint('[DB] splits_json already exists, skipping: $e');
          }
        }

        if (oldVersion < 7) {
          // v6 → v7: free runs used to be saved with rpe=0 (no real rating —
          // the RPE picker is never shown for them). Null those out so they
          // stop showing "RPE 0/10" in history and stop skewing the Training
          // Status average, matching how new free runs behave going forward.
          try {
            await db.execute(
              "UPDATE runs SET rpe = NULL WHERE workout_type = 'free' AND rpe = 0",
            );
          } catch (e) {
            debugPrint('[DB] free-run rpe backfill failed: $e');
          }
        }

        if (oldVersion < 8) {
          // v7 → v8: elapsed_seconds (moving vs elapsed), HR/cadence
          // summaries, GAP, and track_samples_json for pace-trend/elevation/
          // HR/cadence charts. All nullable — old rows read back as "not
          // available", never zero.
          for (final col in [
            'elapsed_seconds INTEGER',
            'avg_heart_rate INTEGER',
            'peak_heart_rate INTEGER',
            'avg_cadence INTEGER',
            'peak_cadence INTEGER',
            'gap_average_pace TEXT',
          ]) {
            try {
              await db.execute('ALTER TABLE runs ADD COLUMN $col');
            } catch (e) {
              debugPrint('[DB] $col already exists, skipping: $e');
            }
          }
          try {
            await db.execute(
              "ALTER TABLE runs ADD COLUMN track_samples_json TEXT NOT NULL DEFAULT '[]'",
            );
          } catch (e) {
            debugPrint('[DB] track_samples_json already exists, skipping: $e');
          }
        }

        if (oldVersion < 9) {
          // v8 → v9: offline-first shoe locker.
          try {
            await db.execute(_createShoesTableSql);
          } catch (e) {
            debugPrint('[DB] shoes table already exists, skipping: $e');
          }
        }

        if (oldVersion < 10) {
          // v9 → v10: scheduled_day_id — direct plan-slot link for guided runs.
          try {
            await db.execute(
              'ALTER TABLE runs ADD COLUMN scheduled_day_id TEXT',
            );
          } catch (e) {
            debugPrint('[DB] scheduled_day_id already exists, skipping: $e');
          }
        }

        if (oldVersion < 11) {
          // v10 → v11: best_efforts — top-10 rolling-window PR leaderboard
          // per benchmark distance, computed once at run-save time.
          try {
            await db.execute(_createBestEffortsTableSql);
          } catch (e) {
            debugPrint('[DB] best_efforts table already exists, skipping: $e');
          }
          try {
            await db.execute(_createBestEffortsIndexSql);
          } catch (e) {
            debugPrint('[DB] idx_best_efforts already exists, skipping: $e');
          }
        }

        if (oldVersion < 12) {
          // v11 → v12: title — user-editable run name. Nullable: old rows read
          // back as "no title" and fall back to a workout-type label.
          try {
            await db.execute('ALTER TABLE runs ADD COLUMN title TEXT');
          } catch (e) {
            debugPrint('[DB] title already exists, skipping: $e');
          }
        }

        if (oldVersion < 13) {
          // v12 → v13: weather_json — nullable; existing runs stay valid and
          // simply have no weather.
          try {
            await db.execute('ALTER TABLE runs ADD COLUMN weather_json TEXT');
          } catch (e) {
            debugPrint('[DB] weather_json already exists, skipping: $e');
          }
        }

        if (oldVersion < 14) {
          // v13 → v14: shoe_id — nullable; existing runs simply have no shoe.
          try {
            await db.execute('ALTER TABLE runs ADD COLUMN shoe_id TEXT');
          } catch (e) {
            debugPrint('[DB] shoe_id already exists, skipping: $e');
          }
        }

        if (oldVersion < 15) {
          // v14 → v15: import provenance — nullable; existing runs were all
          // recorded live by Endura.
          for (final col in ['source', 'source_app', 'external_id']) {
            try {
              await db.execute('ALTER TABLE runs ADD COLUMN $col TEXT');
            } catch (e) {
              debugPrint('[DB] $col already exists, skipping: $e');
            }
          }
          await db.execute(_createRunsExternalIdIndexSql);
        }

        if (oldVersion < 16) {
          // v15 → v16: telemetry_synced — 0 for every existing run, so runs
          // already synced get their full telemetry backed up too.
          try {
            await db.execute(
              'ALTER TABLE runs ADD COLUMN telemetry_synced INTEGER NOT NULL DEFAULT 0',
            );
          } catch (e) {
            debugPrint('[DB] telemetry_synced already exists, skipping: $e');
          }
        }

        if (oldVersion < 17) {
          // v16 → v17: cloud_id starts NULL everywhere and is backfilled
          // lazily (upload, restore, or the first edit that needs it).
          try {
            await db.execute('ALTER TABLE runs ADD COLUMN cloud_id INTEGER');
          } catch (e) {
            debugPrint('[DB] cloud_id already exists, skipping: $e');
          }
          await db.execute(_createPendingCloudDeletesSql);
        }

        if (oldVersion < 18) {
          await db.execute(_createRunPhotosTableSql);
          await db.execute(_createRunPhotosIndexSql);
        }

        if (oldVersion < 19) {
          // v18 → v19: Edit Activity fields. Existing runs keep today's
          // behaviour: no text, visible as before, shown in feeds.
          for (final col in [
            'description TEXT',
            'private_notes TEXT',
            "visibility TEXT NOT NULL DEFAULT 'everyone'",
            'hide_from_feed INTEGER NOT NULL DEFAULT 0',
          ]) {
            try {
              await db.execute('ALTER TABLE runs ADD COLUMN $col');
            } catch (e) {
              debugPrint('[DB] $col already exists, skipping: $e');
            }
          }
        }
      },
    );
  }

  /// Creates the complete, current schema on a fresh install. Also the seam
  /// database tests use to build an in-memory database with the real tables.
  static Future<void> _createSchema(Database db) async {
    // Fresh install: create the complete, up-to-date schema in one shot.
    await db.execute('''
      CREATE TABLE runs (
        id                INTEGER PRIMARY KEY AUTOINCREMENT,
        distance_km       REAL    NOT NULL,
        average_pace      TEXT    NOT NULL,
        duration_seconds  INTEGER NOT NULL,
        date              TEXT    NOT NULL,
        route_polyline    TEXT    NOT NULL DEFAULT '',
        workout_type      TEXT    NOT NULL DEFAULT 'easy',
        synced_to_cloud   INTEGER NOT NULL DEFAULT 0,
        telemetry_synced  INTEGER NOT NULL DEFAULT 0,
        cs_value_at_time  REAL,
        rpe               INTEGER,
        elevation_gain    REAL    NOT NULL DEFAULT 0,
        splits_json       TEXT    NOT NULL DEFAULT '[]',
        elapsed_seconds   INTEGER,
        avg_heart_rate    INTEGER,
        peak_heart_rate   INTEGER,
        avg_cadence       INTEGER,
        peak_cadence      INTEGER,
        gap_average_pace  TEXT,
        track_samples_json TEXT  NOT NULL DEFAULT '[]',
        scheduled_day_id  TEXT,
        title             TEXT,
        weather_json      TEXT,
        shoe_id           TEXT,
        source            TEXT,
        source_app        TEXT,
        external_id       TEXT,
        cloud_id          INTEGER,
        description       TEXT,
        private_notes     TEXT,
        visibility        TEXT    NOT NULL DEFAULT 'everyone',
        hide_from_feed    INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE training_snapshots (
        id                 INTEGER PRIMARY KEY AUTOINCREMENT,
        date               TEXT NOT NULL,
        acute_load         REAL NOT NULL,
        chronic_load       REAL NOT NULL,
        acwr               REAL NOT NULL,
        critical_speed     REAL NOT NULL DEFAULT 0.0,
        last_quality_date  TEXT,
        last_long_run_date TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE skip_counts (
        workout_type  TEXT    PRIMARY KEY,
        count         INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE achievements (
        type        TEXT    PRIMARY KEY,
        unlocked_at TEXT    NOT NULL,
        tier        INTEGER NOT NULL
      )
    ''');
    await db.execute(_createShoesTableSql);
    await db.execute(_createBestEffortsTableSql);
    await db.execute(_createPendingCloudDeletesSql);
    await db.execute(_createRunPhotosTableSql);
    await db.execute(_createRunPhotosIndexSql);
    await db.execute('CREATE INDEX idx_runs_date ON runs(date DESC)');
    await db.execute(_createRunsExternalIdIndexSql);
    await db.execute(
      'CREATE INDEX idx_snap_date ON training_snapshots(date DESC)',
    );
    await db.execute(_createBestEffortsIndexSql);
  }

  // A run deleted on this phone whose cloud `runs` row (and with it the
  // friends-feed entry, telemetry, comments and reactions) still has to be
  // deleted. `cloud_id` is null for runs synced before cloud ids were stored —
  // the row is then found by date + distance. `user_id` scopes the delete to
  // the account that owned the run (null = whoever is signed in).
  static const String _createPendingCloudDeletesSql = '''
    CREATE TABLE IF NOT EXISTS pending_cloud_deletes (
      id          INTEGER PRIMARY KEY AUTOINCREMENT,
      cloud_id    INTEGER,
      user_id     TEXT,
      run_date    TEXT    NOT NULL,
      distance_km REAL    NOT NULL,
      created_at  TEXT    NOT NULL
    )
  ''';

  // Photos attached to runs (RunPhoto). Doubles as the upload outbox: `state`
  // is 'pending' until the cloud object + row exist. File paths are relative
  // to the app documents dir. `storage_path` / `thumb_path` are the bucket
  // objects once uploaded (needed to delete them later).
  static const String _createRunPhotosTableSql = '''
    CREATE TABLE IF NOT EXISTS run_photos (
      id            TEXT    PRIMARY KEY,
      run_id        INTEGER NOT NULL,
      position      INTEGER NOT NULL DEFAULT 0,
      display_file  TEXT,
      thumb_file    TEXT,
      width         INTEGER,
      height        INTEGER,
      state         TEXT    NOT NULL DEFAULT 'pending',
      attempts      INTEGER NOT NULL DEFAULT 0,
      order_synced  INTEGER NOT NULL DEFAULT 1,
      storage_path  TEXT,
      thumb_path    TEXT,
      created_at    TEXT    NOT NULL
    )
  ''';
  static const String _createRunPhotosIndexSql =
      'CREATE INDEX IF NOT EXISTS idx_run_photos_run ON run_photos(run_id, position)';

  // One local row per imported source record — a re-scan can never import the
  // same watch run twice. Partial: live Endura runs have no external id.
  static const String _createRunsExternalIdIndexSql =
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_runs_external_id '
      'ON runs(external_id) WHERE external_id IS NOT NULL';

  static const String _createShoesTableSql = '''
    CREATE TABLE shoes (
      id                  TEXT    PRIMARY KEY,
      brand               TEXT    NOT NULL,
      model               TEXT    NOT NULL,
      nickname            TEXT,
      distance_meters     REAL    NOT NULL DEFAULT 0,
      max_distance_meters REAL    NOT NULL DEFAULT 800000,
      is_default          INTEGER NOT NULL DEFAULT 0,
      is_retired          INTEGER NOT NULL DEFAULT 0,
      updated_at          TEXT    NOT NULL,
      synced_to_cloud     INTEGER NOT NULL DEFAULT 0,
      pending_delete      INTEGER NOT NULL DEFAULT 0
    )
  ''';

  static const String _createBestEffortsTableSql = '''
    CREATE TABLE best_efforts (
      id                TEXT    PRIMARY KEY,
      run_id            TEXT    NOT NULL,
      distance_category TEXT    NOT NULL,
      elapsed_seconds   INTEGER NOT NULL,
      recorded_at       TEXT    NOT NULL,
      FOREIGN KEY (run_id) REFERENCES runs (id) ON DELETE CASCADE
    )
  ''';

  static const String _createBestEffortsIndexSql =
      'CREATE INDEX idx_best_efforts_category_time '
      'ON best_efforts(distance_category, elapsed_seconds ASC)';

  // ── CRUD: shoes (local mirror of the Supabase `shoes` table) ──────────────

  Future<List<Map<String, dynamic>>> getShoeRows({
    bool includeDeleted = false,
  }) async {
    try {
      final db = await database;
      return db.query(
        'shoes',
        where: includeDeleted ? null : 'pending_delete = 0',
        orderBy: 'is_retired ASC, distance_meters DESC',
      );
    } catch (e, stack) {
      debugPrint('getShoeRows error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  Future<void> upsertShoeRow(Map<String, dynamic> row) async {
    final db = await database;
    await db.insert('shoes', row, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteShoeRow(String id) async {
    final db = await database;
    await db.delete('shoes', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> markShoeSynced(String id) async {
    final db = await database;
    await db.update(
      'shoes',
      {'synced_to_cloud': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedShoeRows() async {
    final db = await database;
    return db.query('shoes', where: 'synced_to_cloud = 0');
  }

  Future<void> replaceAllShoeRows(List<Map<String, dynamic>> rows) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('shoes');
      for (final r in rows) {
        await txn.insert(
          'shoes',
          r,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  // ── CRUD: runs ────────────────────────────────────────────────────────────

  Future<int> insertRun(RunRecord run) async {
    try {
      final db = await database;
      return db.insert(
        'runs',
        run.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e, stack) {
      debugPrint('insertRun error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return -1;
    }
  }

  /// Deletes run [id] from this phone. When the run had reached the cloud, a
  /// `pending_cloud_deletes` row is queued in the same transaction so the
  /// cloud copy (and its friends-feed entry) is removed too — callers should
  /// go through [CloudSyncService.deleteRun], which also pushes the queue
  /// right away. [userId] is the signed-in account that owns the run.
  Future<void> deleteRun(int id, {String? userId}) async {
    final db = await database;
    await db.transaction((txn) async {
      // Take the run's distance back off the shoe it was counted on.
      final rows = await txn.query(
        'runs',
        columns: [
          'shoe_id',
          'distance_km',
          'date',
          'synced_to_cloud',
          'cloud_id',
        ],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final row = rows.first;
        final km = (row['distance_km'] as num?)?.toDouble() ?? 0;
        await _addShoeDistance(txn, row['shoe_id'] as String?, -km * 1000);
        final cloudId = row['cloud_id'] as int?;
        // Signed in, queue even an "unsynced" run: an upload may have created
        // the cloud row and failed before marking it synced. If the row was
        // never created, the push finds nothing and just drops the entry.
        final synced = (row['synced_to_cloud'] as int? ?? 0) == 1;
        if (cloudId != null || synced || userId != null) {
          await txn.insert('pending_cloud_deletes', {
            'cloud_id': cloudId,
            'user_id': userId,
            // UTC, so the cloud date-window match compares like with like.
            'run_date': DateTime.parse(
              row['date'] as String,
            ).toUtc().toIso8601String(),
            'distance_km': km,
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
      }
      await txn.delete('runs', where: 'id = ?', whereArgs: [id]);
      // No enforced FK cascade (foreign_keys pragma isn't enabled), so clean
      // up this run's best-effort and photo rows explicitly. (Photo FILES are
      // removed by CloudSyncService.deleteRun; their cloud objects go with
      // the queued cloud delete.)
      await txn.delete(
        'best_efforts',
        where: 'run_id = ?',
        whereArgs: [id.toString()],
      );
      await txn.delete('run_photos', where: 'run_id = ?', whereArgs: [id]);
    });
  }

  /// Moves run [runId] onto shoe [shoeId] (null = no shoe): sets
  /// `runs.shoe_id` and moves the run's distance off the old pair's mileage
  /// and onto the new one, in one transaction. Shoe rows touched are marked
  /// unsynced so ShoeService.pushPending uploads the new totals. Returns false
  /// when the run doesn't exist or on error — never throws.
  Future<bool> setRunShoe(int runId, String? shoeId) async {
    try {
      final db = await database;
      return await db.transaction((txn) async {
        final rows = await txn.query(
          'runs',
          columns: ['shoe_id', 'distance_km'],
          where: 'id = ?',
          whereArgs: [runId],
          limit: 1,
        );
        if (rows.isEmpty) return false;
        final oldShoe = rows.first['shoe_id'] as String?;
        if (oldShoe == shoeId) return true;
        final meters =
            ((rows.first['distance_km'] as num?)?.toDouble() ?? 0) * 1000;
        await txn.update(
          'runs',
          {'shoe_id': shoeId},
          where: 'id = ?',
          whereArgs: [runId],
        );
        await _addShoeDistance(txn, oldShoe, -meters);
        await _addShoeDistance(txn, shoeId, meters);
        return true;
      });
    } catch (e, stack) {
      debugPrint('[DB] setRunShoe error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Run count and total distance per shoe id, over the runs on this device
  /// that are linked to a shoe.
  Future<Map<String, ShoeRunStats>> getShoeRunStats() async {
    try {
      final db = await database;
      final rows = await db.rawQuery(
        'SELECT shoe_id, COUNT(*) AS runs, SUM(distance_km) AS km '
        'FROM runs WHERE shoe_id IS NOT NULL GROUP BY shoe_id',
      );
      return {
        for (final r in rows)
          r['shoe_id'] as String: ShoeRunStats(
            runCount: (r['runs'] as num).toInt(),
            distanceKm: (r['km'] as num?)?.toDouble() ?? 0,
          ),
      };
    } catch (e) {
      debugPrint('[DB] getShoeRunStats error: $e');
      return const {};
    }
  }

  /// Unlinks every run from [shoeId] (the pair was deleted). Run rows only —
  /// the deleted pair's mileage is gone with it.
  Future<void> clearRunShoe(String shoeId) async {
    final db = await database;
    await db.update(
      'runs',
      {'shoe_id': null},
      where: 'shoe_id = ?',
      whereArgs: [shoeId],
    );
  }

  /// Adds [meters] (negative to subtract, floored at 0) to shoe [shoeId]'s
  /// stored mileage and marks it unsynced. No-op for a null/unknown shoe.
  static Future<void> _addShoeDistance(
    DatabaseExecutor db,
    String? shoeId,
    double meters,
  ) async {
    if (shoeId == null || shoeId.isEmpty || meters == 0) return;
    await db.rawUpdate(
      'UPDATE shoes SET distance_meters = MAX(0, distance_meters + ?), '
      'synced_to_cloud = 0, updated_at = ? WHERE id = ?',
      [meters, DateTime.now().toUtc().toIso8601String(), shoeId],
    );
  }

  /// The local run uploaded as Supabase `runs.id` [cloudId] (column
  /// `cloud_id`, DB v17), or null when this phone doesn't have it.
  Future<RunRecord?> getRunByCloudId(int cloudId) async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        where: 'cloud_id = ?',
        whereArgs: [cloudId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return RunRecord.fromMap(rows.first);
    } catch (e) {
      debugPrint('[DB] getRunByCloudId error: $e');
      return null;
    }
  }

  Future<RunRecord?> getRunById(int id) async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return RunRecord.fromMap(rows.first);
    } catch (e, stack) {
      debugPrint('[DB] getRunById error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return null;
    }
  }

  Future<List<RunRecord>> getAllRuns() async {
    try {
      final db = await database;
      final rows = await db.query('runs', orderBy: 'date DESC');
      return rows.map(RunRecord.fromMap).toList();
    } catch (e, stack) {
      debugPrint('getAllRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  Future<List<RunRecord>> getRecentRuns({int limit = 28}) async {
    try {
      final db = await database;
      final rows = await db.query('runs', orderBy: 'date DESC', limit: limit);
      return rows.map(RunRecord.fromMap).toList();
    } catch (e, stack) {
      debugPrint('getRecentRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// Runs that could share a route with another, newest first, for Matched
  /// Runs. Only runs with a recorded polyline qualify (manual / treadmill runs
  /// are skipped) and [excludeId] — the run being viewed — is left out. Reads
  /// just the columns matching and comparison need: never `track_samples_json`,
  /// so the returned records have empty `trackSamples`.
  Future<List<RunRecord>> getRouteCandidates(int? excludeId) async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        columns: [
          'id',
          'date',
          'distance_km',
          'average_pace',
          'duration_seconds',
          'route_polyline',
          'splits_json',
          'avg_heart_rate',
          'elevation_gain',
        ],
        where: excludeId == null
            ? "route_polyline <> ''"
            : "route_polyline <> '' AND id <> ?",
        whereArgs: excludeId == null ? null : [excludeId],
        orderBy: 'date DESC',
      );
      return rows.map(RunRecord.fromMap).toList();
    } catch (e, stack) {
      debugPrint('[DB] getRouteCandidates error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// Every run reduced to the five columns Trends needs, oldest first. Unlike
  /// [getAllRuns] this never reads the route polyline, splits or track
  /// samples, which dominate a run row's size. `avg_heart_rate` stays null
  /// for runs without an HR source — it is never defaulted.
  Future<List<TrendRun>> getTrendRuns() async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        columns: [
          'date',
          'distance_km',
          'duration_seconds',
          'elevation_gain',
          'avg_heart_rate',
        ],
        orderBy: 'date ASC',
      );
      return [
        for (final r in rows)
          TrendRun(
            date: DateTime.parse(r['date'] as String),
            distanceKm: (r['distance_km'] as num?)?.toDouble() ?? 0,
            movingTimeSeconds: (r['duration_seconds'] as num?)?.toInt() ?? 0,
            elevationGain: (r['elevation_gain'] as num?)?.toDouble() ?? 0,
            avgHr: (r['avg_heart_rate'] as num?)?.toInt(),
          ),
      ];
    } catch (e, stack) {
      debugPrint('[DB] getTrendRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// Outdoor runs that carry stored weather, reduced to what Weather
  /// Analytics needs. Runs without weather (older runs, failed lookups) and
  /// runs without a GPS route (treadmill / manual) are excluded in SQL, so
  /// they can never be counted as weather samples. The route itself is not
  /// read - only tested for emptiness.
  Future<List<WeatherRun>> getWeatherRuns() async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        columns: [
          'distance_km',
          'duration_seconds',
          'avg_heart_rate',
          'weather_json',
        ],
        where: "weather_json IS NOT NULL AND route_polyline != ''",
        orderBy: 'date ASC',
      );
      final out = <WeatherRun>[];
      for (final r in rows) {
        final weather = RunWeather.tryParse(r['weather_json']);
        if (weather == null) continue;
        out.add(
          WeatherRun(
            tempC: weather.tempC,
            humidityPercent: weather.humidityPercent,
            condition: weather.condition,
            distanceKm: (r['distance_km'] as num?)?.toDouble() ?? 0,
            movingTimeSeconds: (r['duration_seconds'] as num?)?.toInt() ?? 0,
            avgHr: (r['avg_heart_rate'] as num?)?.toInt(),
          ),
        );
      }
      return out;
    } catch (e, stack) {
      debugPrint('[DB] getWeatherRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// Every stored effort for [category] as (date, time) points, oldest first,
  /// read straight from `best_efforts` — nothing is recalculated. Only runs
  /// that actually have an effort at that distance have a row. `isPr` is left
  /// false; Trends flags progressive PRs with
  /// `TrendAnalytics.withProgressivePrs`.
  Future<List<BestEffortPoint>> getBestEffortSeries(
    DistanceCategory category,
  ) async {
    try {
      final db = await database;
      final rows = await db.query(
        'best_efforts',
        columns: ['id', 'run_id', 'elapsed_seconds', 'recorded_at'],
        where: 'distance_category = ?',
        whereArgs: [category.name],
        orderBy: 'recorded_at ASC, id ASC',
      );
      return [
        for (final r in rows)
          BestEffortPoint(
            id: r['id'] as String,
            runId: r['run_id'] as String,
            date: DateTime.parse(r['recorded_at'] as String),
            seconds: (r['elapsed_seconds'] as num).toInt(),
          ),
      ];
    } catch (e, stack) {
      debugPrint('[DB] getBestEffortSeries error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// Highest stored `peak_heart_rate` across all runs, or null when no run
  /// recorded one. Feeds the observed-max fallback in AthletePhysiology.
  Future<int?> getMaxPeakHeartRate() async {
    try {
      final db = await database;
      final rows = await db.rawQuery(
        'SELECT MAX(peak_heart_rate) AS m FROM runs',
      );
      if (rows.isEmpty) return null;
      return (rows.first['m'] as num?)?.toInt();
    } catch (e, stack) {
      debugPrint('[DB] getMaxPeakHeartRate error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return null;
    }
  }

  Future<List<RunRecord>> getRunsSince(DateTime since) async {
    final db = await database;
    final rows = await db.query(
      'runs',
      where: 'date >= ?',
      whereArgs: [since.toIso8601String()],
      orderBy: 'date DESC',
    );
    return rows.map(RunRecord.fromMap).toList();
  }

  Future<List<RunRecord>> getUnsyncedRuns() async {
    final db = await database;
    final rows = await db.query(
      'runs',
      where: 'synced_to_cloud = 0',
      orderBy: 'date ASC',
    );
    return rows.map(RunRecord.fromMap).toList();
  }

  /// Recent runs not yet linked to a plan day — what "Link Activity" on the
  /// pre-run briefing screen offers to attach to the day being previewed.
  Future<List<RunRecord>> getUnlinkedRuns({int limit = 20}) async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        where: 'scheduled_day_id IS NULL',
        orderBy: 'date DESC',
        limit: limit,
      );
      return rows.map(RunRecord.fromMap).toList();
    } catch (e, stack) {
      debugPrint('getUnlinkedRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// Stamps [dayId] (`"<planId>::w<week>::d<weekday>"`) onto an already-logged
  /// run — the retroactive counterpart to the auto-link `RunScreen` does when
  /// saving a run against a live scheduled session.
  Future<void> updateRunScheduledDayId(int runId, String dayId) async {
    try {
      final db = await database;
      await db.update(
        'runs',
        {'scheduled_day_id': dayId},
        where: 'id = ?',
        whereArgs: [runId],
      );
    } catch (e, stack) {
      debugPrint('updateRunScheduledDayId error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
    }
  }

  /// Marks run [runId] as uploaded, recording its Supabase `runs.id` when
  /// known.
  Future<void> markRunSynced(int runId, {int? cloudId}) async {
    final db = await database;
    await db.update(
      'runs',
      {'synced_to_cloud': 1, 'cloud_id': ?cloudId},
      where: 'id = ?',
      whereArgs: [runId],
    );
  }

  /// Records the Supabase `runs.id` for local run [runId] (lazy backfill).
  Future<void> setRunCloudId(int runId, int cloudId) async {
    final db = await database;
    await db.update(
      'runs',
      {'cloud_id': cloudId},
      where: 'id = ?',
      whereArgs: [runId],
    );
  }

  /// Synced runs whose cloud id isn't stored yet, as (id, date, distanceKm) —
  /// the restore path fills these in from the cloud rows it already fetched.
  Future<List<(int, DateTime, double)>> getRunsMissingCloudId() async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        columns: ['id', 'date', 'distance_km'],
        where: 'cloud_id IS NULL AND synced_to_cloud = 1',
      );
      return [
        for (final r in rows)
          (
            r['id'] as int,
            DateTime.parse(r['date'] as String),
            (r['distance_km'] as num).toDouble(),
          ),
      ];
    } catch (e) {
      debugPrint('[DB] getRunsMissingCloudId error: $e');
      return [];
    }
  }

  // ── pending_cloud_deletes ─────────────────────────────────────────────────

  /// Queued cloud deletes, oldest first.
  Future<List<Map<String, dynamic>>> getPendingCloudDeletes() async {
    try {
      final db = await database;
      return await db.query('pending_cloud_deletes', orderBy: 'id ASC');
    } catch (e) {
      debugPrint('[DB] getPendingCloudDeletes error: $e');
      return [];
    }
  }

  Future<void> removePendingCloudDelete(int id) async {
    final db = await database;
    await db.delete('pending_cloud_deletes', where: 'id = ?', whereArgs: [id]);
  }

  /// Drops every queued cloud delete — account deletion only (the account's
  /// cloud rows are already gone). A plain sign-out keeps them, so they are
  /// pushed when that account signs in again.
  Future<void> clearPendingCloudDeletes() async {
    final db = await database;
    await db.delete('pending_cloud_deletes');
  }

  Future<void> markRunTelemetrySynced(int runId) async {
    final db = await database;
    await db.update(
      'runs',
      {'telemetry_synced': 1},
      where: 'id = ?',
      whereArgs: [runId],
    );
  }

  /// Runs whose summary is in the cloud but whose full telemetry isn't yet.
  Future<List<RunRecord>> getRunsNeedingTelemetry() async {
    final db = await database;
    final rows = await db.query(
      'runs',
      where: 'synced_to_cloud = 1 AND telemetry_synced = 0',
      orderBy: 'date ASC',
    );
    return rows.map(RunRecord.fromMap).toList();
  }

  /// Fills a local run's telemetry from the cloud backup (restore backfill).
  /// Only non-null HR/cadence/GAP values are written.
  Future<bool> updateRunTelemetry(
    int runId, {
    required List<Map<String, dynamic>> trackSamples,
    required List<Map<String, dynamic>> splits,
    int? avgHeartRate,
    int? peakHeartRate,
    int? avgCadence,
    int? peakCadence,
    String? gapAveragePace,
  }) async {
    try {
      final db = await database;
      final affected = await db.update(
        'runs',
        {
          'track_samples_json': jsonEncode(trackSamples),
          if (splits.isNotEmpty) 'splits_json': jsonEncode(splits),
          'avg_heart_rate': ?avgHeartRate,
          'peak_heart_rate': ?peakHeartRate,
          'avg_cadence': ?avgCadence,
          'peak_cadence': ?peakCadence,
          'gap_average_pace': ?gapAveragePace,
          'telemetry_synced': 1,
        },
        where: 'id = ?',
        whereArgs: [runId],
      );
      return affected > 0;
    } catch (e, stack) {
      debugPrint('[DB] updateRunTelemetry error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Writes the RPE value for a completed run.
  ///
  /// Returns true if a row was actually updated (runId exists).
  /// Returns false and logs on any error — never throws.
  Future<bool> updateRunRpe(int runId, int rpe) async {
    assert(rpe >= 1 && rpe <= 10, 'RPE must be 1–10');
    try {
      final db = await database;
      final affected = await db.update(
        'runs',
        {'rpe': rpe},
        where: 'id = ?',
        whereArgs: [runId],
      );
      if (affected == 0) {
        debugPrint('[DB] updateRunRpe: no row found for id=$runId');
      }
      return affected > 0;
    } catch (e, stack) {
      debugPrint('[DB] updateRunRpe error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Rewrites only `elevation_gain` for [runId] (the elevation backfill).
  Future<bool> updateRunElevationGain(int runId, double gain) async {
    try {
      final db = await database;
      final affected = await db.update(
        'runs',
        {'elevation_gain': gain},
        where: 'id = ?',
        whereArgs: [runId],
      );
      return affected > 0;
    } catch (e, stack) {
      debugPrint('[DB] updateRunElevationGain error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Every local run missing its splits or its track samples — candidates
  /// for the cloud-restore backfill.
  Future<List<({int id, DateTime date, bool hasSplits, bool hasSamples})>>
  getRunsMissingData() async {
    try {
      final db = await database;
      const empty = "('', '[]')";
      final rows = await db.rawQuery(
        "SELECT id, date, "
        "(splits_json IS NOT NULL AND splits_json NOT IN $empty) AS has_splits, "
        "(track_samples_json IS NOT NULL AND track_samples_json NOT IN $empty) "
        "AS has_samples FROM runs WHERE "
        "splits_json IS NULL OR splits_json IN $empty OR "
        "track_samples_json IS NULL OR track_samples_json IN $empty",
      );
      return [
        for (final r in rows)
          (
            id: r['id'] as int,
            date: DateTime.parse(r['date'] as String),
            hasSplits: r['has_splits'] == 1,
            hasSamples: r['has_samples'] == 1,
          ),
      ];
    } catch (e) {
      debugPrint('[DB] getRunsMissingData error: $e');
      return [];
    }
  }

  /// Rewrites only `splits_json` for [runId] (the cloud-restore backfill).
  Future<bool> updateRunSplits(
    int runId,
    List<Map<String, dynamic>> splits,
  ) async {
    try {
      final db = await database;
      final affected = await db.update(
        'runs',
        {'splits_json': jsonEncode(splits)},
        where: 'id = ?',
        whereArgs: [runId],
      );
      return affected > 0;
    } catch (e, stack) {
      debugPrint('[DB] updateRunSplits error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Marks or unmarks a run as a race. A race is an ordinary run whose
  /// `workout_type` is `'race'`; no other column changes. Unmarking restores
  /// `'free'` (the run's previous type is not kept). Only a run that is
  /// currently (un)marked changes, so other types are never overwritten by an
  /// unmark. Returns the run's resulting workout type, or null when the run
  /// doesn't exist or the write failed.
  Future<String?> setRunRace(int runId, bool isRace) async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        columns: ['workout_type'],
        where: 'id = ?',
        whereArgs: [runId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final current = rows.first['workout_type'] as String? ?? 'easy';
      final next = isRace ? 'race' : (current == 'race' ? 'free' : current);
      if (next != current) {
        await db.update(
          'runs',
          {'workout_type': next},
          where: 'id = ?',
          whereArgs: [runId],
        );
      }
      return next;
    } catch (e, stack) {
      debugPrint('[DB] setRunRace error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return null;
    }
  }

  /// Every stored Best Effort at 3K or longer recorded since [since], as
  /// [ObservedEffort]s, for observed-performance predictions. Read straight
  /// from `best_efforts` — nothing is recalculated.
  Future<List<ObservedEffort>> getObservedEfforts({
    required DateTime since,
  }) async {
    try {
      final db = await database;
      final cats = ObservedPerformance.sourceCategories;
      final rows = await db.query(
        'best_efforts',
        columns: ['distance_category', 'elapsed_seconds', 'recorded_at'],
        where:
            'distance_category IN (${List.filled(cats.length, '?').join(',')})'
            ' AND recorded_at >= ?',
        whereArgs: [for (final c in cats) c.name, since.toIso8601String()],
      );
      return [
        for (final r in rows)
          if (DistanceCategory.fromKey(r['distance_category'] as String)
              case final cat?)
            ObservedEffort(
              category: cat,
              seconds: (r['elapsed_seconds'] as num).toInt(),
              date: DateTime.parse(r['recorded_at'] as String),
            ),
      ];
    } catch (e, stack) {
      debugPrint('[DB] getObservedEfforts error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// Every run marked as a race, oldest first, reduced to the four columns race
  /// history needs (no polyline, splits or samples).
  Future<List<RaceRun>> getRaceRuns() async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        columns: ['id', 'date', 'distance_km', 'duration_seconds'],
        where: "workout_type = 'race'",
        orderBy: 'date ASC',
      );
      return [
        for (final r in rows)
          RaceRun(
            id: r['id'] as int,
            date: DateTime.parse(r['date'] as String),
            distanceKm: (r['distance_km'] as num).toDouble(),
            durationSeconds: (r['duration_seconds'] as num).toInt(),
          ),
      ];
    } catch (e, stack) {
      debugPrint('[DB] getRaceRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// Writes the user-facing title for a run (see [RunRecord.title]).
  ///
  /// Returns true if a row was actually updated. Returns false and logs on any
  /// error — never throws.
  Future<bool> updateRunTitle(int runId, String title) async {
    try {
      final db = await database;
      final affected = await db.update(
        'runs',
        {'title': title},
        where: 'id = ?',
        whereArgs: [runId],
      );
      if (affected == 0) {
        debugPrint('[DB] updateRunTitle: no row found for id=$runId');
      }
      return affected > 0;
    } catch (e, stack) {
      debugPrint('[DB] updateRunTitle error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Saves an Edit Activity change (title, description, private notes, RPE,
  /// race mark, visibility, feed mute) in one write. Returns true if the run
  /// exists and was updated; false and logs on any error — never throws.
  Future<bool> updateRunDetails(int runId, RunDetails details) async {
    try {
      final db = await database;
      final affected = await db.update(
        'runs',
        details.toLocalRow(),
        where: 'id = ?',
        whereArgs: [runId],
      );
      return affected > 0;
    } catch (e, stack) {
      debugPrint('[DB] updateRunDetails error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Flags run [runId]'s summary row (and, with [telemetry], its owner-only
  /// telemetry row) for re-upload on the next sync — used when an edit
  /// couldn't reach the cloud right away.
  Future<void> markRunNeedsResync(int runId, {bool telemetry = false}) async {
    try {
      final db = await database;
      await db.update(
        'runs',
        {'synced_to_cloud': 0, if (telemetry) 'telemetry_synced': 0},
        where: 'id = ?',
        whereArgs: [runId],
      );
    } catch (e) {
      debugPrint('[DB] markRunNeedsResync error: $e');
    }
  }

  Future<void> deleteAllRuns() async {
    final db = await database;
    await db.delete('runs');
    await db.delete('best_efforts');
    await db.delete('run_photos');
  }

  // ── CRUD: run_photos ────────────────────────────────────────────────────────

  Future<void> upsertRunPhoto(Map<String, dynamic> row) async {
    final db = await database;
    await db.insert(
      'run_photos',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Photo rows of local run [runId] that are still shown (everything except
  /// ones waiting for their cloud delete), cover first.
  Future<List<Map<String, dynamic>>> getRunPhotoRows(int runId) async {
    final db = await database;
    return db.query(
      'run_photos',
      where: "run_id = ? AND state != 'pending_delete'",
      whereArgs: [runId],
      orderBy: 'position ASC, created_at ASC',
    );
  }

  /// Every photo row of local run [runId], including ones waiting for their
  /// cloud delete.
  Future<List<Map<String, dynamic>>> getRunPhotoRowsIncludingDeleted(
    int runId,
  ) async {
    final db = await database;
    return db.query('run_photos', where: 'run_id = ?', whereArgs: [runId]);
  }

  /// Every photo row with cloud work left: not uploaded, waiting to be
  /// deleted, or reordered since the last push. Grouped by run, in order.
  Future<List<Map<String, dynamic>>> getRunPhotoRowsNeedingSync() async {
    final db = await database;
    return db.query(
      'run_photos',
      where:
          "state IN ('pending', 'pending_delete') OR "
          "(state = 'uploaded' AND order_synced = 0)",
      orderBy: 'run_id ASC, position ASC, created_at ASC',
    );
  }

  /// Local run ids that have photos still to upload.
  Future<List<int>> getRunIdsWithPendingPhotos() async {
    final db = await database;
    final rows = await db.rawQuery(
      "SELECT DISTINCT run_id FROM run_photos WHERE state = 'pending'",
    );
    return [for (final r in rows) r['run_id'] as int];
  }

  /// Number of photos still to upload or delete in the cloud.
  Future<int> countRunPhotosNeedingSync() async {
    final db = await database;
    final rows = await db.rawQuery(
      "SELECT COUNT(*) AS n FROM run_photos "
      "WHERE state IN ('pending', 'pending_delete')",
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  Future<void> updateRunPhotoFields(
    String id,
    Map<String, Object?> fields,
  ) async {
    final db = await database;
    await db.update('run_photos', fields, where: 'id = ?', whereArgs: [id]);
  }

  Future<bool> runPhotoExists(String id) async {
    final db = await database;
    final rows = await db.query(
      'run_photos',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> deleteRunPhotoRow(String id) async {
    final db = await database;
    await db.delete('run_photos', where: 'id = ?', whereArgs: [id]);
  }

  // ── CRUD: best_efforts ──────────────────────────────────────────────────────

  /// Stores the best-effort segments for one run, REPLACING whatever that run
  /// had before: the run's old rows are deleted and the new ones inserted in
  /// one transaction, so a recompute that now rejects an effort (e.g. it fails
  /// the plausibility rules) removes the stale row instead of leaving it.
  /// Idempotent — rows are keyed `'<runId>_<category>'`. An empty [results]
  /// clears the run's rows. Every row is kept: the leaderboard is ranked at
  /// query time, never trimmed, so deleting a run can promote the next-fastest.
  /// Never blocks or throws — callers should treat this as best-effort, same as
  /// shoe/aggregate updates.
  Future<void> insertBestEffortsForRun(
    String runId,
    List<BestEffortResult> results, {
    DateTime? recordedAt,
  }) async {
    final when = recordedAt ?? DateTime.now();
    try {
      final db = await database;
      await db.transaction((txn) async {
        await txn.delete(
          'best_efforts',
          where: 'run_id = ?',
          whereArgs: [runId],
        );
        for (final r in results) {
          final record = BestEffortRecord(
            id: '${runId}_${r.category.name}',
            runId: runId,
            category: r.category,
            elapsedSeconds: r.elapsedSeconds,
            recordedAt: when,
          );
          await txn.insert(
            'best_efforts',
            record.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      });
    } catch (e, stack) {
      debugPrint('[DB] insertBestEffortsForRun error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
    }
  }

  Future<void> insertBestEffort(BestEffortRecord record) async {
    try {
      final db = await database;
      await db.insert(
        'best_efforts',
        record.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e, stack) {
      debugPrint('[DB] insertBestEffort error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
    }
  }

  /// Removes best-effort rows whose run no longer exists (a run deleted by an
  /// older build, or by a path that didn't clean up). Returns rows removed.
  Future<int> deleteOrphanBestEfforts() async {
    try {
      final db = await database;
      return await db.rawDelete(
        'DELETE FROM best_efforts '
        'WHERE run_id NOT IN (SELECT CAST(id AS TEXT) FROM runs)',
      );
    } catch (e, stack) {
      debugPrint('[DB] deleteOrphanBestEfforts error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return 0;
    }
  }

  /// Ids of every stored run, oldest first. Lets the best-efforts rebuild load
  /// runs one at a time instead of holding every run's track samples at once.
  Future<List<int>> getAllRunIds() async {
    try {
      final db = await database;
      final rows = await db.query('runs', columns: ['id'], orderBy: 'id ASC');
      return [for (final r in rows) r['id'] as int];
    } catch (e, stack) {
      debugPrint('[DB] getAllRunIds error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// The [limit] fastest efforts for [category], fastest first (null = all).
  /// Ranked here at query time; ties go to the earlier effort, then id, so the
  /// order is stable.
  Future<List<BestEffortRecord>> getBestEffortsForCategory(
    DistanceCategory category, {
    int? limit = 10,
  }) async {
    try {
      final db = await database;
      final rows = await db.query(
        'best_efforts',
        where: 'distance_category = ?',
        whereArgs: [category.name],
        orderBy: 'elapsed_seconds ASC, recorded_at ASC, id ASC',
        limit: limit,
      );
      return rows.map(BestEffortRecord.fromMap).toList();
    } catch (e, stack) {
      debugPrint('[DB] getBestEffortsForCategory error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// The best efforts achieved in one run, each with its rank among ALL
  /// retained efforts at that distance and the current all-time best, in
  /// distance order. Read straight from `best_efforts` (no recalculation), and
  /// ranked with the same ordering as [getBestEffortsForCategory] —
  /// `elapsed_seconds, recorded_at, id` — so the rank always equals the
  /// effort's position on the leaderboard. Empty when the run has none.
  Future<List<RunBestEffort>> getRunBestEfforts(String runId) async {
    try {
      final db = await database;
      final mine = await db.query(
        'best_efforts',
        where: 'run_id = ?',
        whereArgs: [runId],
      );
      final out = <RunBestEffort>[];
      for (final row in mine) {
        final record = BestEffortRecord.fromMap(row);
        final category = record.category.name;

        final ahead = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM best_efforts WHERE distance_category = ? AND ('
            'elapsed_seconds < ? OR (elapsed_seconds = ? AND ('
            'recorded_at < ? OR (recorded_at = ? AND id < ?))))',
            [
              category,
              record.elapsedSeconds,
              record.elapsedSeconds,
              row['recorded_at'],
              row['recorded_at'],
              record.id,
            ],
          ),
        );
        final total = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM best_efforts WHERE distance_category = ?',
            [category],
          ),
        );
        final best = await getBestEffortsForCategory(record.category, limit: 1);

        out.add(
          RunBestEffort(
            category: record.category,
            elapsedSeconds: record.elapsedSeconds,
            rank: (ahead ?? 0) + 1,
            totalEfforts: total ?? 1,
            bestSeconds: best.isEmpty
                ? record.elapsedSeconds
                : best.first.elapsedSeconds,
          ),
        );
      }
      out.sort((a, b) => a.category.index.compareTo(b.category.index));
      return out;
    } catch (e, stack) {
      debugPrint('[DB] getRunBestEfforts error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return [];
    }
  }

  /// The #1 (fastest) effort for every category that has at least one
  /// recorded effort. Categories never reached by any run are omitted.
  Future<Map<DistanceCategory, BestEffortRecord>> getAllCategoryPRs() async {
    final result = <DistanceCategory, BestEffortRecord>{};
    for (final category in DistanceCategory.values) {
      final top = await getBestEffortsForCategory(category, limit: 1);
      if (top.isNotEmpty) result[category] = top.first;
    }
    return result;
  }

  // ── CRUD: training_snapshots ──────────────────────────────────────────────

  Future<void> insertTrainingSnapshot(TrainingStateRecord snap) async {
    final db = await database;
    await db.insert(
      'training_snapshots',
      snap.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<TrainingStateRecord?> getLatestTrainingState() async {
    final db = await database;
    final rows = await db.query(
      'training_snapshots',
      orderBy: 'date DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return TrainingStateRecord.fromMap(rows.first);
  }

  Future<List<TrainingStateRecord>> getRecentSnapshots({int limit = 28}) async {
    final db = await database;
    final rows = await db.query(
      'training_snapshots',
      orderBy: 'date DESC',
      limit: limit,
    );
    return rows.map(TrainingStateRecord.fromMap).toList();
  }

  Future<void> deleteAllSnapshots() async {
    final db = await database;
    await db.delete('training_snapshots');
  }

  // ── CRUD: skip_counts ─────────────────────────────────────────────────────

  /// Increments the skip count for [workoutType] by 1.
  Future<void> incrementSkipCount(String workoutType) async {
    try {
      final db = await database;
      await db.rawInsert(
        'INSERT INTO skip_counts (workout_type, count) VALUES (?, 1) '
        'ON CONFLICT(workout_type) DO UPDATE SET count = count + 1',
        [workoutType],
      );
    } catch (e, stack) {
      debugPrint('[DB] incrementSkipCount error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
    }
  }

  /// Returns all skip counts keyed by workout type name.
  Future<Map<String, int>> getSkipCounts() async {
    try {
      final db = await database;
      final rows = await db.query('skip_counts');
      return {
        for (final r in rows) r['workout_type'] as String: r['count'] as int,
      };
    } catch (e, stack) {
      debugPrint('[DB] getSkipCounts error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return {};
    }
  }

  // ── CRUD: achievements ────────────────────────────────────────────────────

  /// Persists an achievement the first time it is earned.
  /// Uses INSERT OR IGNORE so the unlock date is frozen — calling this again
  /// for an already-earned achievement is a no-op.
  /// Returns true if the row was newly inserted (i.e. first time earning it).
  Future<bool> saveAchievementIfNew(
    String type,
    DateTime unlockedAt,
    int tier,
  ) async {
    try {
      final db = await database;
      final affected = await db.rawInsert(
        'INSERT OR IGNORE INTO achievements (type, unlocked_at, tier) '
        'VALUES (?, ?, ?)',
        [type, unlockedAt.toIso8601String(), tier],
      );
      return affected > 0;
    } catch (e, stack) {
      debugPrint('[DB] saveAchievementIfNew error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Returns a map of achievement type name → frozen unlock date.
  Future<Map<String, DateTime>> getAchievementDates() async {
    try {
      final db = await database;
      final rows = await db.query('achievements');
      return {
        for (final r in rows)
          r['type'] as String: DateTime.parse(r['unlocked_at'] as String),
      };
    } catch (e, stack) {
      debugPrint('[DB] getAchievementDates error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return {};
    }
  }

  /// Returns all run dates for duplicate detection during cloud restore.
  Future<List<DateTime>> getAllRunDates() async {
    try {
      final db = await database;
      final rows = await db.query('runs', columns: ['date']);
      return rows.map((r) => DateTime.parse(r['date'] as String)).toList();
    } catch (e) {
      debugPrint('[DB] getAllRunDates error: $e');
      return [];
    }
  }

  /// External ids of every run already imported from a health source.
  Future<Set<String>> getImportedExternalIds() async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        columns: ['external_id'],
        where: 'external_id IS NOT NULL',
      );
      return {for (final r in rows) r['external_id'] as String};
    } catch (e) {
      debugPrint('[DB] getImportedExternalIds error: $e');
      return {};
    }
  }

  /// Every run imported from a health source, keyed by its external id.
  Future<Map<String, RunRecord>> getImportedRunsByExternalId() async {
    try {
      final db = await database;
      final rows = await db.query('runs', where: 'external_id IS NOT NULL');
      return {
        for (final r in rows) r['external_id'] as String: RunRecord.fromMap(r),
      };
    } catch (e) {
      debugPrint('[DB] getImportedRunsByExternalId error: $e');
      return {};
    }
  }

  /// (start, end) of every run that ended on or after [since]. A run's `date`
  /// is its end; the start is end minus its wall-clock (or moving) time. Used
  /// to skip a watch workout the athlete also recorded live in Endura.
  Future<List<(DateTime, DateTime)>> getRunWindowsSince(DateTime since) async {
    try {
      final db = await database;
      final rows = await db.query(
        'runs',
        columns: ['date', 'duration_seconds', 'elapsed_seconds'],
        where: 'date >= ?',
        whereArgs: [since.toIso8601String()],
      );
      return [
        for (final r in rows)
          () {
            final end = DateTime.parse(r['date'] as String);
            final secs =
                (r['elapsed_seconds'] as int?) ??
                (r['duration_seconds'] as int? ?? 0);
            return (end.subtract(Duration(seconds: secs)), end);
          }(),
      ];
    } catch (e) {
      debugPrint('[DB] getRunWindowsSince error: $e');
      return [];
    }
  }

  // ── SharedPreferences → SQLite one-time migration ─────────────────────────

  Future<void> migrateFromSharedPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final done = prefs.getBool('sqlite_migration_done') ?? false;
      if (done) return;

      final historyJson = prefs.getString('run_history');
      if (historyJson == null || historyJson.isEmpty) {
        await prefs.setBool('sqlite_migration_done', true);
        return;
      }

      final List<dynamic> decoded = json.decode(historyJson);
      final db = await database;
      final batch = db.batch();

      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          final gpsPoints = (item['gpsPoints'] as List? ?? []).cast<Map>();
          final polyline = _encodePolyline(gpsPoints);
          final pace = item['averagePace'] as String? ?? '0:00';
          final distKm = (item['distance'] as num?)?.toDouble() ?? 0.0;

          batch.insert('runs', {
            'distance_km': distKm,
            'average_pace': pace,
            'duration_seconds': _estimateDuration(pace, distKm),
            'date': item['date'] as String? ?? DateTime.now().toIso8601String(),
            'route_polyline': polyline,
            'workout_type': 'easy',
            'synced_to_cloud': 0,
            // rpe not available in legacy data — leave NULL
          });
        } catch (_) {
          continue;
        }
      }

      await batch.commit(noResult: true);
      await prefs.setBool('sqlite_migration_done', true);
    } catch (e, stack) {
      debugPrint('[DB] Migration error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
    }
  }

  Future<void> insertRunIfNotExists(RunRecord run) async {
    try {
      final db = await database;
      final runDateUtc = run.date.toUtc();
      final windowStart = runDateUtc
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      final windowEnd = runDateUtc
          .add(const Duration(minutes: 1))
          .toIso8601String();

      final existing = await db.query(
        'runs',
        where: 'date BETWEEN ? AND ? AND ROUND(distance_km, 1) = ROUND(?, 1)',
        whereArgs: [windowStart, windowEnd, run.distanceKm],
      );
      if (existing.isEmpty) {
        await db.insert('runs', run.toMap());
        debugPrint('[DB] Restored run: ${run.distanceKm}km on ${run.date}');
      } else {
        debugPrint(
          '[DB] Skipped duplicate run: ${run.distanceKm}km on ${run.date}',
        );
      }
    } catch (e, stack) {
      debugPrint('insertRunIfNotExists error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
    }
  }

  // ── Private helpers ───────────────────────────────────────────────────────

  static String _encodePolyline(List<Map> points) =>
      points.map((p) => '${p['lat']},${p['lng']}').join(';');

  static int _estimateDuration(String pace, double distKm) {
    try {
      final parts = pace.split(':');
      if (parts.length != 2) return 0;
      final secs = int.parse(parts[0]) * 60 + int.parse(parts[1]);
      return (secs * distKm).round();
    } catch (_) {
      return 0;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Top-level helpers (called from home_screen.dart / you_screen.dart)
// ─────────────────────────────────────────────────────────────────────────────

/// Drop-in replacement for the old SharedPreferences-based loadSavedRuns().
/// Returns RunHistory objects that now carry durationSeconds and rpe.
Future<List<RunHistory>> loadSavedRuns() async {
  final records = await DatabaseService.instance.getAllRuns();
  return records.map((r) => r.toRunHistory()).toList();
}

/// Helper for run_screen.dart when encoding GPS route on save.
String encodeRouteToPolyline(List<Map<String, double>> points) =>
    points.map((p) => '${p['lat']},${p['lng']}').join(';');

/// Decodes the app's `"lat,lng;lat,lng"` polyline format into the
/// `[{lat, lng}, ...]` shape used by [RouteTracePainter] and the activity feed.
/// Returns an empty list for an empty or malformed string.
List<Map<String, double>> decodePolylineToPoints(String polyline) {
  if (polyline.isEmpty) return [];
  try {
    return polyline.split(';').where((s) => s.isNotEmpty).map((pair) {
      final parts = pair.split(',');
      return {'lat': double.parse(parts[0]), 'lng': double.parse(parts[1])};
    }).toList();
  } catch (_) {
    return [];
  }
}

/// How much one shoe has been used across the runs linked to it.
class ShoeRunStats {
  final int runCount;
  final double distanceKm;
  const ShoeRunStats({required this.runCount, required this.distanceKm});
}
