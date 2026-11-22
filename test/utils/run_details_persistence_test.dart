/// Edit Activity fields (description, private notes, visibility, feed mute):
/// SQLite round trip, the one-write save, the cloud upload row and restore,
/// and the fallback for a project that doesn't have the columns yet.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/feed_run.dart';
import 'package:run_app/models/run_details.dart';
import 'package:run_app/models/run_visibility.dart';
import 'package:run_app/services/cloud_sync_service.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

RunRecord _run({
  String? description,
  String? notes,
  RunVisibility visibility = RunVisibility.everyone,
  bool hide = false,
}) => RunRecord(
  distanceKm: 5,
  averagePace: '5:00',
  durationSeconds: 1500,
  date: DateTime(2026, 11, 20, 7),
  routePolyline: '',
  workoutType: 'easy',
  description: description,
  privateNotes: notes,
  visibility: visibility,
  hideFromFeed: hide,
);

void main() {
  sqfliteFfiInit();

  group('SQLite', () {
    late Database db;
    final dbs = DatabaseService.instance;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 19,
          onCreate: (db, _) => DatabaseService.createSchemaForTesting(db),
        ),
      );
      DatabaseService.useDatabaseForTesting(db);
    });

    tearDown(() async {
      DatabaseService.useDatabaseForTesting(null);
      await db.close();
    });

    test('a run saved before Edit Activity reads as the defaults', () async {
      final id = await dbs.insertRun(_run());
      final run = (await dbs.getRunById(id))!;
      expect(run.description, isNull);
      expect(run.privateNotes, isNull);
      expect(run.visibility, RunVisibility.everyone);
      expect(run.hideFromFeed, isFalse);
    });

    test('every field round-trips', () async {
      final id = await dbs.insertRun(
        _run(
          description: 'Felt strong',
          notes: 'Left calf tight',
          visibility: RunVisibility.followers,
          hide: true,
        ),
      );
      final run = (await dbs.getRunById(id))!;
      expect(run.description, 'Felt strong');
      expect(run.privateNotes, 'Left calf tight');
      expect(run.visibility, RunVisibility.followers);
      expect(run.hideFromFeed, isTrue);
    });

    test('updateRunDetails writes and clears in one save', () async {
      final id = await dbs.insertRun(_run(description: 'old', notes: 'n'));
      final ok = await dbs.updateRunDetails(
        id,
        const RunDetails(
          title: 'Sunset tempo',
          rpe: 7,
          workoutType: 'race',
          visibility: RunVisibility.onlyMe,
          hideFromFeed: true,
        ),
      );
      expect(ok, isTrue);
      final run = (await dbs.getRunById(id))!;
      expect(run.title, 'Sunset tempo');
      expect(run.description, isNull);
      expect(run.privateNotes, isNull);
      expect(run.rpe, 7);
      expect(run.workoutType, 'race');
      expect(run.visibility, RunVisibility.onlyMe);
      expect(run.hideFromFeed, isTrue);
    });

    test('updateRunDetails on a missing run reports false', () async {
      expect(
        await dbs.updateRunDetails(
          999,
          const RunDetails(workoutType: 'easy'),
        ),
        isFalse,
      );
    });

    test('markRunNeedsResync queues the row (and telemetry) again', () async {
      final id = await dbs.insertRun(_run());
      await dbs.markRunSynced(id, cloudId: 42);
      await dbs.markRunTelemetrySynced(id);
      await dbs.markRunNeedsResync(id, telemetry: true);
      final run = (await dbs.getRunById(id))!;
      expect(run.syncedToCloud, isFalse);
      expect(run.telemetrySynced, isFalse);
    });
  });

  group('cloud rows', () {
    test('the upload row carries the public fields, never the notes', () {
      final row = CloudSyncService.buildRunPayload(
        userId: 'u',
        run: _run(
          description: 'Felt strong',
          notes: 'secret',
          visibility: RunVisibility.onlyMe,
          hide: true,
        ),
      );
      expect(row['description'], 'Felt strong');
      expect(row['visibility'], 'only_me');
      expect(row['hide_from_feed'], isTrue);
      expect(row.values, isNot(contains('secret')));
      expect(row.containsKey('private_notes'), isFalse);
    });

    test('RunDetails.toCloudRow leaves the private notes out', () {
      const d = RunDetails(
        description: 'd',
        privateNotes: 'secret',
        workoutType: 'easy',
      );
      expect(d.toCloudRow().containsKey('private_notes'), isFalse);
      expect(d.toLocalRow()['private_notes'], 'secret');
    });

    test('a project without the columns gets the row without them', () {
      final row = CloudSyncService.buildRunPayload(userId: 'u', run: _run());
      final reduced = CloudSyncService.withoutMissingOptionalColumn(
        row,
        const PostgrestException(
          message: "Could not find the 'hide_from_feed' column of 'runs'",
          code: 'PGRST204',
        ),
      );
      expect(reduced, isNotNull);
      for (final k in ['description', 'visibility', 'hide_from_feed']) {
        expect(reduced!.containsKey(k), isFalse, reason: k);
      }
      expect(reduced!['distance_km'], 5);
    });

    test('restore reads the fields, notes from the owner-only telemetry', () {
      final run = CloudSyncService.recordFromCloudRow({
        'id': 7,
        'distance_km': 5,
        'average_pace': '5:00',
        'duration_seconds': 1500,
        'date': '2026-11-20T01:30:00Z',
        'description': 'Felt strong',
        'visibility': 'followers',
        'hide_from_feed': true,
        'run_telemetry': {'private_notes': 'Left calf tight'},
      });
      expect(run.description, 'Felt strong');
      expect(run.visibility, RunVisibility.followers);
      expect(run.hideFromFeed, isTrue);
      expect(run.privateNotes, 'Left calf tight');
    });

    test('unknown or missing visibility reads as everyone', () {
      expect(RunVisibility.parse(null), RunVisibility.everyone);
      expect(RunVisibility.parse('public'), RunVisibility.everyone);
      expect(RunVisibility.parse('only_me'), RunVisibility.onlyMe);
    });

    test('a feed row carries the description, blank reads as none', () {
      Map<String, dynamic> row(Object? description) => {
        'id': 1,
        'user_id': 'a',
        'date': '2026-11-20T01:30:00Z',
        'distance_km': 5,
        'description': description,
      };
      expect(FeedRun.fromRows(row(' Hills! '), null).description, 'Hills!');
      expect(FeedRun.fromRows(row('   '), null).description, isNull);
      expect(FeedRun.fromRows(row(null), null).description, isNull);
    });
  });
}
