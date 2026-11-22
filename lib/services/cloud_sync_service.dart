// lib/services/cloud_sync_service.dart

import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import '../engines/memory/engine_memory_service.dart';
import '../models/activity_telemetry.dart' show ActivityDetail;
import '../models/run_details.dart';
import '../models/run_visibility.dart';
import '../models/run_weather.dart';
import '../utils/database_service.dart';
import 'run_photo_service.dart';

class CloudSyncService {
  static final CloudSyncService instance = CloudSyncService._();
  CloudSyncService._();

  SupabaseClient get _client => Supabase.instance.client;

  // ── Auth helpers ──────────────────────────────────────────────────────────

  String? get _userId => _client.auth.currentUser?.id;
  bool get isSignedIn => _userId != null;

  /// Local runs not yet in the cloud — lost if the app is uninstalled or the
  /// athlete signs out. Refreshed after every sync attempt.
  final ValueNotifier<int> pendingRunCount = ValueNotifier(0);

  Future<int> refreshPendingRunCount() async {
    try {
      final n =
          (await DatabaseService.instance.getUnsyncedRuns()).length +
          (await DatabaseService.instance.getRunsNeedingTelemetry()).length;
      pendingRunCount.value = n;
      return n;
    } catch (e) {
      debugPrint('CloudSync: pending count failed: $e');
      return pendingRunCount.value;
    }
  }

  // ── Upload a single run ───────────────────────────────────────────────────

  Future<bool> uploadRun(RunRecord run) async {
    if (!isSignedIn) return false;

    try {
      final plan = await _planTagFor(run);
      final payload = buildRunPayload(
        userId: _userId,
        run: run,
        planName: plan.$1,
        planProgress: plan.$2,
        splits: _uploadSplitsFor(run),
      );
      // The optional `title` and `weather` columns ship with Supabase
      // migrations. If this build reaches a project that hasn't applied one
      // yet, retry without that column rather than failing every run upload
      // until it does.
      var body = payload;
      int? cloudId;
      for (var attempt = 0; ; attempt++) {
        try {
          // Keyed on (user_id, date) — the table's unique run key — so a
          // retry after a half-finished upload updates the row instead of
          // failing on the duplicate forever.
          final row = await _client
              .from('runs')
              .upsert(body, onConflict: 'user_id,date')
              .select('id')
              .single();
          cloudId = (row['id'] as num).toInt();
          break;
        } on PostgrestException catch (e) {
          // An imported watch run the cloud already holds (imported on
          // another device / before a reinstall): nothing left to upload.
          if (e.code == '23505' && body.containsKey('external_id')) {
            debugPrint('CloudSync: imported run already in cloud - skipping');
            break;
          }
          final reduced = withoutMissingOptionalColumn(body, e);
          if (reduced == null || attempt >= 3) rethrow;
          debugPrint('CloudSync: optional runs column missing - retrying');
          body = reduced;
        }
      }

      cloudId ??= await resolveCloudRunId(
        date: run.date,
        distanceKm: run.distanceKm,
      );
      // Deleted on the phone while this upload was in flight: its delete
      // queued nothing (it wasn't synced yet), so take the new row back out
      // rather than leave it in friends' feeds.
      if (cloudId != null && await _getLocalRun(run.id!) == null) {
        await _client
            .from('runs')
            .delete()
            .eq('user_id', _userId!)
            .eq('id', cloudId);
        return true;
      }
      await DatabaseService.instance.markRunSynced(run.id!, cloudId: cloudId);
      if (cloudId != null) await _uploadTelemetry(run, cloudId);
      return true;
    } catch (e, stack) {
      debugPrint('CloudSync uploadRun error: $e');
      FirebaseCrashlytics.instance.recordError(
        e,
        stack,
        reason: 'run upload failed (run stays local-only until a retry works)',
      );
      return false;
    }
  }

  /// Backs up [run]'s full telemetry to `run_telemetry` (owner-only), keyed
  /// on its cloud row [cloudId]. A run with nothing to send — e.g. one
  /// restored from the cloud without samples — is marked done WITHOUT
  /// uploading, so it can never overwrite a fuller cloud copy.
  Future<bool> _uploadTelemetry(RunRecord run, int cloudId) async {
    final id = run.id;
    if (id == null) return false;
    final hasData =
        run.trackSamples.isNotEmpty ||
        run.avgHeartRate != null ||
        run.avgCadence != null ||
        run.gapAveragePace != null;
    try {
      if (hasData) {
        await _upsertTelemetry({
          'run_id': cloudId,
          'user_id': _userId,
          'track_samples': run.trackSamples,
          'splits': run.splits,
          'avg_heart_rate': run.avgHeartRate,
          'peak_heart_rate': run.peakHeartRate,
          'avg_cadence': run.avgCadence,
          'peak_cadence': run.peakCadence,
          'gap_average_pace': run.gapAveragePace,
          'private_notes': run.privateNotes,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });
      } else if (run.privateNotes != null) {
        // Notes only: never send empty samples over a fuller cloud copy.
        await _upsertTelemetry(_notesRow(cloudId, run.privateNotes));
      }
      await DatabaseService.instance.markRunTelemetrySynced(id);
      return true;
    } on PostgrestException catch (e, stack) {
      // PGRST205: table not deployed yet — retried on the next sync.
      if (e.code != 'PGRST205') {
        FirebaseCrashlytics.instance.recordError(
          e,
          stack,
          reason: 'run telemetry upload failed',
        );
      }
      debugPrint('CloudSync telemetry upload error: ${e.code} ${e.message}');
      return false;
    } catch (e, stack) {
      debugPrint('CloudSync telemetry upload error: $e');
      FirebaseCrashlytics.instance.recordError(
        e,
        stack,
        reason: 'run telemetry upload failed',
      );
      return false;
    }
  }

  /// Upserts a `run_telemetry` row, retrying without `private_notes` on a
  /// project that hasn't got that column yet.
  Future<void> _upsertTelemetry(Map<String, dynamic> row) async {
    try {
      await _client.from('run_telemetry').upsert(row, onConflict: 'run_id');
    } on PostgrestException catch (e) {
      if (!row.containsKey('private_notes') || !isMissingNotesColumn(e)) {
        rethrow;
      }
      final reduced = Map.of(row)..remove('private_notes');
      // A notes-only row has nothing else worth sending.
      if (reduced.keys.every(_notesRowKeys.contains)) return;
      await _client
          .from('run_telemetry')
          .upsert(reduced, onConflict: 'run_id');
    }
  }

  static const _notesRowKeys = {'run_id', 'user_id', 'updated_at'};

  Map<String, dynamic> _notesRow(int cloudId, String? notes) => {
    'run_id': cloudId,
    'user_id': _userId,
    'private_notes': notes,
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  };

  /// True when [e] is PostgREST saying `run_telemetry.private_notes` doesn't
  /// exist yet.
  @visibleForTesting
  static bool isMissingNotesColumn(PostgrestException e) =>
      (e.code == 'PGRST204' || e.code == '42703') &&
      e.message.toLowerCase().contains('private_notes');

  /// The `runs` row for [run]. Optional columns are only included when they
  /// have a value, so a later sync never overwrites a server-side value with
  /// NULL (e.g. an RPE or title set after the first upload).
  @visibleForTesting
  static Map<String, dynamic> buildRunPayload({
    required String? userId,
    required RunRecord run,
    String? planName,
    String? planProgress,
    List<Map<String, dynamic>> splits = const [],
  }) => {
    'user_id': userId,
    'distance_km': run.distanceKm,
    'average_pace': run.averagePace,
    'duration_seconds': run.durationSeconds,
    'date': run.date.toUtc().toIso8601String(),
    'route_polyline': run.routePolyline,
    'workout_type': run.workoutType,
    'cs_value_at_time': run.csValueAtTime,
    'elevation_gain': run.elevationGain,
    if (run.rpe != null) 'rpe': run.rpe,
    if (run.elapsedSeconds != null) 'elapsed_seconds': run.elapsedSeconds,
    if (run.title != null) 'title': run.title,
    if (run.weather != null) 'weather': run.weather!.toJson(),
    if (run.shoeId != null) 'shoe_id': run.shoeId,
    if (run.source != null) 'source': run.source,
    if (run.sourceApp != null) 'source_app': run.sourceApp,
    if (run.externalId != null) 'external_id': run.externalId,
    'plan_name': ?planName,
    'plan_progress': ?planProgress,
    if (splits.isNotEmpty) 'splits': splits,
    // Edit Activity fields always go up, so a re-upload after an offline
    // edit can also clear a description or reset visibility.
    'description': run.description,
    'visibility': run.visibility.dbValue,
    'hide_from_feed': run.hideFromFeed,
  };

  /// True when [e] is PostgREST saying the `runs.title` column doesn't exist
  /// (`PGRST204` schema-cache miss, or Postgres `42703` undefined column).
  @visibleForTesting
  static bool isMissingTitleColumn(PostgrestException e) =>
      (e.code == 'PGRST204' || e.code == '42703') &&
      e.message.toLowerCase().contains('title');

  /// True when [e] is PostgREST saying the `runs.weather` column doesn't exist.
  @visibleForTesting
  static bool isMissingWeatherColumn(PostgrestException e) =>
      (e.code == 'PGRST204' || e.code == '42703') &&
      e.message.toLowerCase().contains('weather');

  /// True when [e] is PostgREST saying the `runs.shoe_id` column doesn't exist.
  @visibleForTesting
  static bool isMissingShoeColumn(PostgrestException e) =>
      (e.code == 'PGRST204' || e.code == '42703') &&
      e.message.toLowerCase().contains('shoe_id');

  /// True when [e] is PostgREST saying one of the import-provenance columns
  /// (`source`, `source_app`, `external_id`) doesn't exist yet.
  @visibleForTesting
  static bool isMissingSourceColumn(PostgrestException e) =>
      (e.code == 'PGRST204' || e.code == '42703') &&
      _sourceColumns.any(e.message.toLowerCase().contains);

  static const _sourceColumns = ['source', 'source_app', 'external_id'];

  /// True when [e] is PostgREST saying one of the Edit Activity columns
  /// (`description`, `visibility`, `hide_from_feed`) doesn't exist yet.
  @visibleForTesting
  static bool isMissingEditColumn(PostgrestException e) =>
      (e.code == 'PGRST204' || e.code == '42703') &&
      _editColumns.any(e.message.toLowerCase().contains);

  static const _editColumns = ['description', 'visibility', 'hide_from_feed'];

  /// [payload] minus the optional column [e] says is missing, or null when [e]
  /// isn't a missing-optional-column error for something in [payload].
  @visibleForTesting
  static Map<String, dynamic>? withoutMissingOptionalColumn(
    Map<String, dynamic> payload,
    PostgrestException e,
  ) {
    if (payload.containsKey('title') && isMissingTitleColumn(e)) {
      return Map.of(payload)..remove('title');
    }
    if (payload.containsKey('weather') && isMissingWeatherColumn(e)) {
      return Map.of(payload)..remove('weather');
    }
    if (payload.containsKey('shoe_id') && isMissingShoeColumn(e)) {
      return Map.of(payload)..remove('shoe_id');
    }
    if (_sourceColumns.any(payload.containsKey) && isMissingSourceColumn(e)) {
      return Map.of(payload)..removeWhere((k, _) => _sourceColumns.contains(k));
    }
    if (_editColumns.any(payload.containsKey) && isMissingEditColumn(e)) {
      return Map.of(payload)..removeWhere((k, _) => _editColumns.contains(k));
    }
    return null;
  }

  // ── Sync all unsynced local runs ──────────────────────────────────────────

  Future<SyncResult> syncPendingRuns() async {
    try {
      return await _syncPendingRuns();
    } finally {
      await refreshPendingRunCount();
    }
  }

  Future<SyncResult> _syncPendingRuns() async {
    if (!isSignedIn) {
      return SyncResult(uploaded: 0, failed: 0, skipped: true);
    }

    try {
      await pushPendingDeletes();
      final unsynced = await DatabaseService.instance.getUnsyncedRuns();

      int uploaded = 0;
      int failed = 0;

      for (final run in unsynced) {
        if (await uploadRun(run)) {
          uploaded++;
        } else {
          failed++;
        }
      }

      // Runs whose summary is already in the cloud but whose full telemetry
      // isn't (synced before telemetry backup existed, or its upload failed).
      final backlog = await DatabaseService.instance.getRunsNeedingTelemetry();
      for (final run in backlog) {
        final cloudId = await cloudIdFor(run);
        if (cloudId == null || !await _uploadTelemetry(run, cloudId)) {
          failed++;
        }
      }

      await pushRunPhotos();

      debugPrint(
        'CloudSync: $uploaded uploaded, $failed failed, '
        '${backlog.length} telemetry checked',
      );
      return SyncResult(uploaded: uploaded, failed: failed, skipped: false);
    } catch (e, stack) {
      debugPrint('CloudSync syncPendingRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return SyncResult(uploaded: 0, failed: 0, skipped: false);
    }
  }

  /// Pushes an RPE update for a run that was already synced.
  ///
  /// Call this immediately after [DatabaseService.updateRunRpe] succeeds so
  /// the cloud row stays in sync without waiting for the next full sync cycle.
  Future<bool> updateRunRpe(int runId, int rpe) async {
    if (!isSignedIn) return false;

    try {
      final localRun = await _getLocalRun(runId);
      if (localRun == null) {
        debugPrint('[CloudSync] updateRunRpe: run $runId not found locally');
        return false;
      }

      await _matchRun(_client.from('runs').update({'rpe': rpe}), localRun);

      return true;
    } catch (e, stack) {
      debugPrint('[CloudSync] updateRunRpe error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Pushes a title edit for a run that was already synced (row matched by
  /// [_matchRun]).
  /// A run that hasn't uploaded yet needs nothing here — it uploads with the
  /// title already on the local row.
  Future<bool> updateRunTitle(int runId, String title) async {
    if (!isSignedIn) return false;

    try {
      final localRun = await _getLocalRun(runId);
      if (localRun == null) {
        debugPrint('[CloudSync] updateRunTitle: run $runId not found locally');
        return false;
      }

      await _matchRun(_client.from('runs').update({'title': title}), localRun);

      return true;
    } on PostgrestException catch (e, stack) {
      if (isMissingTitleColumn(e)) {
        // Migration not applied on this project yet — not worth a crash report.
        debugPrint('[CloudSync] updateRunTitle: runs.title column missing');
        return false;
      }
      debugPrint('[CloudSync] updateRunTitle error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    } catch (e, stack) {
      debugPrint('[CloudSync] updateRunTitle error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Pushes an Edit Activity save for local run [runId] (already written to
  /// SQLite). A run that hasn't uploaded yet needs nothing: it uploads with
  /// the edit on its row. When the push fails (offline, signed out mid-way)
  /// the run is flagged for re-upload so the next sync carries the edit.
  /// [notesChanged] also sends the private notes to the owner-only
  /// `run_telemetry` row. Returns true when the cloud has the edit.
  Future<bool> pushRunDetails(
    int runId,
    RunDetails details, {
    bool notesChanged = false,
  }) async {
    final localRun = await _getLocalRun(runId);
    if (localRun == null || !localRun.syncedToCloud) return false;
    if (!isSignedIn) {
      await DatabaseService.instance.markRunNeedsResync(
        runId,
        telemetry: notesChanged,
      );
      return false;
    }

    var rowOk = false;
    try {
      var body = details.toCloudRow();
      for (var attempt = 0; ; attempt++) {
        try {
          await _matchRun(_client.from('runs').update(body), localRun);
          break;
        } on PostgrestException catch (e) {
          final reduced = withoutMissingOptionalColumn(body, e);
          if (reduced == null || attempt >= 2) rethrow;
          body = reduced;
        }
      }
      rowOk = true;
    } catch (e, stack) {
      debugPrint('[CloudSync] pushRunDetails error: $e');
      if (e is! PostgrestException) {
        FirebaseCrashlytics.instance.recordError(e, stack);
      }
    }

    var notesOk = true;
    if (notesChanged) {
      notesOk = false;
      try {
        final cloudId = await cloudIdFor(localRun);
        if (cloudId != null) {
          await _upsertTelemetry(_notesRow(cloudId, details.privateNotes));
          notesOk = true;
        }
      } catch (e) {
        debugPrint('[CloudSync] pushRunDetails notes error: $e');
      }
    }

    if (!rowOk || !notesOk) {
      await DatabaseService.instance.markRunNeedsResync(
        runId,
        telemetry: !notesOk,
      );
    }
    return rowOk && notesOk;
  }

  /// Pushes a shoe change (`shoe_id`, null = none) for a run that was already
  /// synced. Same date-window match as [updateRunTitle]; a run not yet
  /// uploaded uploads with the shoe already on the local row.
  Future<bool> updateRunShoe(int runId, String? shoeId) async {
    if (!isSignedIn) return false;

    try {
      final localRun = await _getLocalRun(runId);
      if (localRun == null) return false;

      await _matchRun(
        _client.from('runs').update({'shoe_id': shoeId}),
        localRun,
      );
      return true;
    } on PostgrestException catch (e) {
      // Column missing (migration not applied yet) or similar — the local
      // link and shoe totals are still right.
      debugPrint('[CloudSync] updateRunShoe error: $e');
      return false;
    } catch (e, stack) {
      debugPrint('[CloudSync] updateRunShoe error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Re-pushes a corrected `elevation_gain` for a run that was already synced
  /// (existing column, no schema change). Same date-window match as
  /// [updateRunTitle]; a run not yet uploaded uploads with the corrected local
  /// value. Returns false when signed out or on failure.
  Future<bool> updateRunElevationGain(int runId, double gain) async {
    if (!isSignedIn) return false;

    try {
      final localRun = await _getLocalRun(runId);
      if (localRun == null) return false;

      await _matchRun(
        _client.from('runs').update({'elevation_gain': gain}),
        localRun,
      );
      return true;
    } catch (e, stack) {
      debugPrint('[CloudSync] updateRunElevationGain error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Pushes a race mark / unmark (a `workout_type` change) for a run that was
  /// already synced. Same date-window match as [updateRunTitle]; a run that
  /// hasn't uploaded yet uploads with the new type already on the local row.
  Future<bool> updateRunWorkoutType(int runId, String workoutType) async {
    if (!isSignedIn) return false;

    try {
      final localRun = await _getLocalRun(runId);
      if (localRun == null) return false;

      await _matchRun(
        _client.from('runs').update({'workout_type': workoutType}),
        localRun,
      );
      return true;
    } catch (e, stack) {
      debugPrint('[CloudSync] updateRunWorkoutType error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Narrows [query] to [run]'s cloud row: by its stored [RunRecord.cloudId]
  /// when known, otherwise by the ±1-minute date window runs synced before
  /// cloud ids were stored still rely on.
  PostgrestFilterBuilder<T> _matchRun<T>(
    PostgrestFilterBuilder<T> query,
    RunRecord run,
  ) {
    final scoped = query.eq('user_id', _userId!);
    final id = run.cloudId;
    if (id != null) return scoped.eq('id', id);
    final utc = run.date.toUtc();
    return scoped
        .gte('date', utc.subtract(const Duration(minutes: 1)).toIso8601String())
        .lte('date', utc.add(const Duration(minutes: 1)).toIso8601String());
  }

  /// The Supabase `runs.id` for [run]: the stored [RunRecord.cloudId], else
  /// resolved by date + distance and saved locally so the lookup only ever
  /// happens once per run. Null when signed out, not uploaded yet, or offline.
  Future<int?> cloudIdFor(RunRecord run) async {
    if (run.cloudId != null) return run.cloudId;
    final id = await resolveCloudRunId(
      date: run.date,
      distanceKm: run.distanceKm,
    );
    if (id != null && run.id != null) {
      try {
        await DatabaseService.instance.setRunCloudId(run.id!, id);
      } catch (e) {
        debugPrint('[CloudSync] could not store cloud id: $e');
      }
    }
    return id;
  }

  /// [cloudIdFor] for the local run with SQLite id [localRunId]. Falls back to
  /// a [date] + [distanceKm] lookup when that run isn't on this phone.
  Future<int?> cloudIdForLocalRun(
    int localRunId, {
    required DateTime date,
    required double distanceKm,
  }) async {
    final run = await _getLocalRun(localRunId);
    if (run != null) return cloudIdFor(run);
    return resolveCloudRunId(date: date, distanceKm: distanceKm);
  }

  /// Best-effort resolve of the Supabase `runs.id` for a locally-recorded run,
  /// matched by a ±1-minute date window + a close distance. Prefer
  /// [cloudIdFor], which reads (and stores) the id on the local row.
  /// Used to point comments (`activity_comments.run_id`) at the right cloud
  /// row when an [ActivityDetail] only carries a local SQLite id. Returns null
  /// when signed out, unsynced, or no match is found.
  Future<int?> resolveCloudRunId({
    required DateTime date,
    required double distanceKm,
  }) async {
    try {
      // Reads _client/_userId inside the try too: both throw if Supabase was
      // never initialised (tests, preview harnesses), not just on a failed
      // query.
      final uid = _userId;
      if (uid == null) return null;
      final utc = date.toUtc();
      final windowStart = utc
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      final windowEnd = utc.add(const Duration(minutes: 1)).toIso8601String();
      final rows = await _client
          .from('runs')
          .select('id, distance_km')
          .eq('user_id', uid)
          .gte('date', windowStart)
          .lte('date', windowEnd);
      for (final row in (rows as List)) {
        final d = (row['distance_km'] as num?)?.toDouble();
        if (d != null && (d - distanceKm).abs() < 0.05) {
          return (row['id'] as num).toInt();
        }
      }
      return null;
    } catch (e) {
      debugPrint('[CloudSync] resolveCloudRunId error: $e');
      return null;
    }
  }

  /// Compact per-km splits to upload alongside the summary fields — enough
  /// for a friend's Feed card to render the KILOMETRE SPLITS card and a
  /// coarse elevation/pace chart (see [ActivityDetail.fromFeedRun]), without
  /// uploading the full GPS/telemetry trace. Reuses
  /// [ActivityDetail.fromRunRecord]'s own km-bucketing (elevation delta + avg
  /// HR per split) rather than re-deriving it here, so there is exactly one
  /// place that turns a track into km splits. `[]` for a run with no splits
  /// (e.g. a manual/GPS-only entry) — the caller omits the column entirely.
  List<Map<String, dynamic>> _uploadSplitsFor(RunRecord run) {
    final splits = ActivityDetail.fromRunRecord(run, runnerName: '').splits;
    return [
      // Partial trailing splits are display-only: the feed payload has no
      // distance field, so a partial would read as a full km there.
      for (final s in splits.where((s) => !s.isPartial))
        {
          'km': s.km,
          'seconds': s.paceSeconds,
          if (s.elevationChangeM != null) 'elev': s.elevationChangeM,
          if (s.avgHr != null) 'hr': s.avgHr,
        },
    ];
  }

  // ── Download runs from cloud (new device restore) ─────────────────────────

  /// The `runs.splits` column (`[{km, seconds, elev?, hr?}]`, see
  /// [_uploadSplitsFor]) in the local `splits_json` shape — the same keys, so
  /// a restored run gets its KILOMETRE SPLITS back. `[]` when absent/invalid.
  static List<Map<String, dynamic>> _cloudSplits(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final s in raw)
        if (s is Map && s['km'] is num && s['seconds'] is num)
          Map<String, dynamic>.from(s),
    ];
  }

  static List<Map<String, dynamic>> _jsonList(Object? raw) => raw is List
      ? [
          for (final e in raw)
            if (e is Map) Map<String, dynamic>.from(e),
        ]
      : const [];

  /// The embedded `run_telemetry` row (PostgREST returns a one-to-one embed
  /// as an object, older versions as a one-item list), or null.
  static Map<String, dynamic>? _telemetryOf(Map<String, dynamic> row) {
    final t = row['run_telemetry'];
    if (t is Map) return Map<String, dynamic>.from(t);
    if (t is List && t.isNotEmpty && t.first is Map) {
      return Map<String, dynamic>.from(t.first as Map);
    }
    return null;
  }

  /// This user's cloud runs, newest first, with their telemetry embedded.
  /// Falls back to the plain rows if `run_telemetry` isn't deployed yet.
  Future<List<Map<String, dynamic>>> _fetchCloudRuns({int? limit}) async {
    Future<List<Map<String, dynamic>>> fetch(String columns) async {
      var q = _client
          .from('runs')
          .select(columns)
          .eq('user_id', _userId!)
          .order('date', ascending: false);
      final rows = limit == null ? await q : await q.limit(limit);
      return (rows as List).cast<Map<String, dynamic>>();
    }

    try {
      return await fetch('*, run_telemetry(*)');
    } on PostgrestException catch (e) {
      debugPrint(
        'CloudSync: telemetry embed unavailable (${e.code}) - '
        'restoring summaries only',
      );
      return fetch('*');
    }
  }

  /// A local [RunRecord] rebuilt from a cloud `runs` row (+ its telemetry).
  @visibleForTesting
  static RunRecord recordFromCloudRow(Map<String, dynamic> row) {
    final t = _telemetryOf(row);
    final fullSplits = _jsonList(t?['splits']);
    return RunRecord(
      distanceKm: (row['distance_km'] as num).toDouble(),
      averagePace: row['average_pace'] as String,
      durationSeconds: row['duration_seconds'] as int? ?? 0,
      date: DateTime.parse(row['date'] as String).toLocal(),
      routePolyline: row['route_polyline'] as String? ?? '',
      workoutType: row['workout_type'] as String? ?? 'easy',
      syncedToCloud: true,
      // Came from the cloud: nothing to back up (and never overwrite the
      // cloud copy with this one).
      telemetrySynced: true,
      csValueAtTime: row['cs_value_at_time'] != null
          ? (row['cs_value_at_time'] as num).toDouble()
          : null,
      rpe: row['rpe'] as int?,
      elevationGain: (row['elevation_gain'] as num?)?.toDouble() ?? 0,
      splits: fullSplits.isNotEmpty ? fullSplits : _cloudSplits(row['splits']),
      elapsedSeconds: row['elapsed_seconds'] as int?,
      avgHeartRate: t?['avg_heart_rate'] as int?,
      peakHeartRate: t?['peak_heart_rate'] as int?,
      avgCadence: t?['avg_cadence'] as int?,
      peakCadence: t?['peak_cadence'] as int?,
      gapAveragePace: t?['gap_average_pace'] as String?,
      trackSamples: _jsonList(t?['track_samples']),
      title: row['title'] as String?,
      weather: RunWeather.tryParse(row['weather']),
      shoeId: row['shoe_id'] as String?,
      source: row['source'] as String?,
      sourceApp: row['source_app'] as String?,
      externalId: row['external_id'] as String?,
      cloudId: (row['id'] as num?)?.toInt(),
      description: row['description'] as String?,
      privateNotes: t?['private_notes'] as String?,
      visibility: RunVisibility.parse(row['visibility']),
      hideFromFeed: row['hide_from_feed'] as bool? ?? false,
    );
  }

  /// Inserts cloud runs missing locally; for runs already here, fills in
  /// splits / track samples an older restore dropped. Returns
  /// (restored, skipped, backfilled).
  Future<(int, int, int)> _restoreRows(List<Map<String, dynamic>> rows) async {
    final localDates = await DatabaseService.instance.getAllRunDates();
    final missing = await DatabaseService.instance.getRunsMissingData();
    final noCloudId = await DatabaseService.instance.getRunsMissingCloudId();
    // Runs deleted on this phone whose cloud delete hasn't gone through yet:
    // never bring them back.
    final deleting = await DatabaseService.instance.getPendingCloudDeletes();
    var restored = 0, skipped = 0, backfilled = 0;
    for (final row in rows) {
      try {
        if (isPendingDelete(row, deleting)) {
          skipped++;
          continue;
        }
        final cloud = recordFromCloudRow(row);
        bool near(DateTime d) => d.difference(cloud.date).inSeconds.abs() < 60;
        if (!localDates.any(near)) {
          // Re-check right before inserting: the athlete may have deleted
          // this run while the restore was running.
          final queuedNow = await DatabaseService.instance
              .getPendingCloudDeletes();
          if (isPendingDelete(row, queuedNow)) {
            skipped++;
            continue;
          }
          await DatabaseService.instance.insertRun(cloud);
          restored++;
          continue;
        }
        skipped++;
        final cloudId = cloud.cloudId;
        if (cloudId != null) {
          for (final (id, date, km) in noCloudId) {
            if (near(date) && (km - cloud.distanceKm).abs() < 0.05) {
              await DatabaseService.instance.setRunCloudId(id, cloudId);
            }
          }
        }
        for (final local in missing.where((m) => near(m.date))) {
          final ok = !local.hasSamples && cloud.trackSamples.isNotEmpty
              ? await DatabaseService.instance.updateRunTelemetry(
                  local.id,
                  trackSamples: cloud.trackSamples,
                  splits: local.hasSplits ? const [] : cloud.splits,
                  avgHeartRate: cloud.avgHeartRate,
                  peakHeartRate: cloud.peakHeartRate,
                  avgCadence: cloud.avgCadence,
                  peakCadence: cloud.peakCadence,
                  gapAveragePace: cloud.gapAveragePace,
                )
              : !local.hasSplits && cloud.splits.isNotEmpty
              ? await DatabaseService.instance.updateRunSplits(
                  local.id,
                  cloud.splits,
                )
              : false;
          if (ok) backfilled++;
        }
      } catch (e) {
        debugPrint('CloudSync: failed to restore run: $e');
      }
    }
    return (restored, skipped, backfilled);
  }

  Future<bool> downloadAndRestoreRuns() async {
    if (!isSignedIn) return false;
    try {
      final rows = await _fetchCloudRuns();
      debugPrint('CloudSync: found ${rows.length} runs in cloud');
      if (rows.isEmpty) return true;
      final (restored, skipped, backfilled) = await _restoreRows(rows);
      debugPrint(
        'CloudSync: restored $restored, skipped $skipped duplicates, '
        'backfilled $backfilled',
      );
      return true;
    } catch (e, stack) {
      debugPrint('CloudSync downloadAndRestoreRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  /// Pulls the most recent [limit] cloud runs into local SQLite, de-duped by
  /// timestamp. Used by first-login hydration on a fresh device — lighter than
  /// [downloadAndRestoreRuns], which pulls the entire history.
  Future<int> downloadRecentRuns({int limit = 30}) async {
    if (!isSignedIn) return 0;
    try {
      final (restored, _, _) = await _restoreRows(
        await _fetchCloudRuns(limit: limit),
      );
      debugPrint('CloudSync: hydrated $restored recent runs');
      return restored;
    } catch (e, stack) {
      debugPrint('CloudSync downloadRecentRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return 0;
    }
  }

  // ── Delete one run (phone + cloud) ────────────────────────────────────────

  /// Deletes run [localRunId] from this phone and, when it had been uploaded,
  /// from the cloud too — so it also leaves friends' feeds (its telemetry,
  /// comments and reactions cascade with the `runs` row). The cloud delete is
  /// queued in the same local transaction and pushed straight away; offline
  /// or signed out, it is retried on the next [syncPendingRuns].
  Future<void> deleteRun(int localRunId) async {
    String? uid;
    try {
      uid = _userId;
    } catch (_) {
      // Supabase never initialised (tests, preview harnesses).
    }
    await RunPhotoService.instance.deleteLocalFilesForRun(localRunId);
    await DatabaseService.instance.deleteRun(localRunId, userId: uid);
    unawaited(pushPendingDeletes());
  }

  /// Uploads queued run photos and pushes photo deletes / reorders (see
  /// [RunPhotoService.pushPending]). First fills in the cloud id of any
  /// synced run that has photos waiting, so photos added to runs synced before
  /// cloud ids were stored still go up. Returns photos still pending.
  Future<int> pushRunPhotos() async {
    try {
      if (_userId == null) return 0;
      final runIds = await DatabaseService.instance
          .getRunIdsWithPendingPhotos();
      for (final id in runIds) {
        final run = await _getLocalRun(id);
        if (run != null && run.syncedToCloud && run.cloudId == null) {
          await cloudIdFor(run);
        }
      }
    } catch (e) {
      // Supabase not initialised / offline: the push below copes.
      debugPrint('CloudSync: photo cloud-id backfill skipped: $e');
    }
    return RunPhotoService.instance.pushPending();
  }

  /// Removes the cloud rows of runs deleted on this phone. A queued delete is
  /// dropped once its row is gone (or turns out never to have been uploaded)
  /// and kept for the next sync on any error. Deletes queued under another
  /// account wait until that account signs in again. Returns how many queued
  /// deletes are still pending. Never throws.
  Future<int> pushPendingDeletes() async {
    final queued = await DatabaseService.instance.getPendingCloudDeletes();
    var left = queued.length;
    if (left == 0) return 0;
    String? uid;
    try {
      uid = _userId;
    } catch (_) {
      return left;
    }
    if (uid == null) return left;
    for (final q in queued) {
      final owner = q['user_id'] as String?;
      if (owner != null && owner != uid) continue;
      final queueId = q['id'] as int;
      // Queued while signed out and with no stored cloud id: there's no way
      // to tell whose run it was, so never guess by date + distance (it could
      // hit this account's own run at the same time).
      if (owner == null && q['cloud_id'] == null) {
        await DatabaseService.instance.removePendingCloudDelete(queueId);
        left--;
        continue;
      }
      try {
        final ids = await _cloudIdsToDelete(q, uid);
        // Photo objects first: their rows cascade with the run, the objects
        // in Storage don't. A failure keeps the whole delete queued.
        for (final id in ids) {
          await RunPhotoService.instance.removeCloudObjectsForRun(uid, id);
        }
        if (ids.isNotEmpty && !await _deleteCloudRows(ids, uid)) continue;
        await DatabaseService.instance.removePendingCloudDelete(queueId);
        left--;
      } on PostgrestException catch (e, stack) {
        // The server refused (policy, schema): worth knowing about.
        debugPrint('CloudSync: cloud delete refused: ${e.code} ${e.message}');
        FirebaseCrashlytics.instance.recordError(
          e,
          stack,
          reason: 'cloud run delete failed (stays queued)',
        );
      } catch (e) {
        // Offline / timeout — retried on the next sync.
        debugPrint('CloudSync: cloud delete deferred: $e');
      }
    }
    return left;
  }

  /// Deletes this user's cloud runs [ids]. True once none of them exist any
  /// more. An RLS-denied delete returns no error — just no rows — so rows
  /// that weren't deleted are checked: already gone (another device) is fine,
  /// still there means the delete was refused and stays queued.
  Future<bool> _deleteCloudRows(List<int> ids, String uid) async {
    final deleted = await _client
        .from('runs')
        .delete()
        .eq('user_id', uid)
        .inFilter('id', ids)
        .select('id');
    if ((deleted as List).length >= ids.length) return true;
    final remaining = await _client
        .from('runs')
        .select('id')
        .eq('user_id', uid)
        .inFilter('id', ids);
    if ((remaining as List).isEmpty) return true;
    FirebaseCrashlytics.instance.recordError(
      StateError('cloud run delete removed no rows'),
      StackTrace.current,
      reason: 'cloud run delete refused silently (stays queued)',
    );
    return false;
  }

  /// Cloud `runs.id`s a queued delete [q] refers to: its stored id, or the
  /// single closest row by time matching its date + distance (runs synced
  /// before ids were stored). Throws on network / server errors so the delete
  /// stays queued.
  Future<List<int>> _cloudIdsToDelete(
    Map<String, dynamic> q,
    String uid,
  ) async {
    final id = q['cloud_id'] as int?;
    if (id != null) return [id];
    final date = DateTime.parse(q['run_date'] as String).toUtc();
    final rows = await _client
        .from('runs')
        .select('id, distance_km, date')
        .eq('user_id', uid)
        .gte(
          'date',
          date.subtract(const Duration(minutes: 1)).toIso8601String(),
        )
        .lte('date', date.add(const Duration(minutes: 1)).toIso8601String());
    final match = closestRunId(
      (rows as List).cast<Map<String, dynamic>>(),
      date: date,
      distanceKm: (q['distance_km'] as num).toDouble(),
    );
    return match == null ? const [] : [match];
  }

  /// The id of the cloud row in [rows] (`id`, `distance_km`, `date`) within
  /// 0.05 km of [distanceKm] and closest in time to [date] — one row at most,
  /// so a date-window match can never delete two runs.
  @visibleForTesting
  static int? closestRunId(
    List<Map<String, dynamic>> rows, {
    required DateTime date,
    required double distanceKm,
  }) {
    int? best;
    Duration? bestGap;
    for (final r in rows) {
      final km = (r['distance_km'] as num?)?.toDouble();
      final when = DateTime.tryParse(r['date'] as String? ?? '');
      if (km == null || when == null || (km - distanceKm).abs() >= 0.05) {
        continue;
      }
      final gap = when.difference(date).abs();
      if (bestGap == null || gap < bestGap) {
        best = (r['id'] as num).toInt();
        bestGap = gap;
      }
    }
    return best;
  }

  /// True when cloud `runs` [row] belongs to a run deleted on this phone whose
  /// cloud delete is still queued ([queued] = pending_cloud_deletes rows).
  @visibleForTesting
  static bool isPendingDelete(
    Map<String, dynamic> row,
    List<Map<String, dynamic>> queued,
  ) {
    if (queued.isEmpty) return false;
    final id = (row['id'] as num?)?.toInt();
    final date = DateTime.parse(row['date'] as String);
    final km = (row['distance_km'] as num).toDouble();
    return queued.any((q) {
      final qid = q['cloud_id'] as int?;
      if (qid != null) return qid == id;
      final qDate = DateTime.parse(q['run_date'] as String);
      return qDate.difference(date).inSeconds.abs() < 60 &&
          ((q['distance_km'] as num).toDouble() - km).abs() < 0.05;
    });
  }

  // ── Delete all cloud runs for this user (GDPR) ────────────────────────────

  Future<bool> deleteAllCloudRuns() async {
    if (!isSignedIn) return false;

    try {
      // Storage objects can't cascade with the rows — remove them first.
      await RunPhotoService.instance.removeAllCloudObjects(_userId!);
      await _client.from('runs').delete().eq('user_id', _userId!);
      return true;
    } catch (e, stack) {
      debugPrint('CloudSync deleteAllCloudRuns error: $e');
      FirebaseCrashlytics.instance.recordError(e, stack);
      return false;
    }
  }

  // ── Private helpers ───────────────────────────────────────────────────────

  /// The `(plan_name, plan_progress)` tag to stamp on a run in the cloud, for
  /// the activity feed. Only guided (non-free) runs made against an active race
  /// plan get one — everything else is `(null, null)` and the columns stay NULL.
  Future<(String?, String?)> _planTagFor(RunRecord run) async {
    if (run.workoutType == 'free') return (null, null);
    try {
      final plan = (await EngineMemoryService().load()).racePlan;
      if (plan == null) return (null, null);
      final name = switch (plan.goalRace) {
        '10k' => '10K Plan',
        'half_marathon' => 'Half Marathon Plan',
        'marathon' => 'Marathon Plan',
        '5k' => '5K Plan',
        'fitness' => 'General Fitness Plan',
        'run_faster' => 'Run Faster Plan',
        'intro' => 'Intro to Running Plan',
        _ => 'Training Plan',
      };
      final progress = plan.totalWeeks > 0
          ? 'Week ${plan.currentWeekNumber(run.date)} / ${plan.totalWeeks}'
          : null;
      return (name, progress);
    } catch (e) {
      debugPrint('[CloudSync] _planTagFor error: $e');
      return (null, null);
    }
  }

  Future<RunRecord?> _getLocalRun(int runId) async {
    try {
      final db = await DatabaseService.instance.database;
      final rows = await db.query(
        'runs',
        where: 'id = ?',
        whereArgs: [runId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return RunRecord.fromMap(rows.first);
    } catch (_) {
      return null;
    }
  }
}

// ── Sync result model ─────────────────────────────────────────────────────────

class SyncResult {
  final int uploaded;
  final int failed;
  final bool skipped;

  SyncResult({
    required this.uploaded,
    required this.failed,
    required this.skipped,
  });

  bool get hasFailures => failed > 0;
  bool get allSucceeded => !skipped && failed == 0;

  @override
  String toString() =>
      'SyncResult(uploaded: $uploaded, failed: $failed, skipped: $skipped)';
}
