/// Deleting a run on the phone also removes its cloud copy (so it leaves
/// friends' feeds), and each local run remembers the Supabase `runs.id` it
/// was uploaded as / restored from.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/cloud_sync_service.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

RunRecord _run({double km = 5, int minute = 0, int? cloudId}) => RunRecord(
  distanceKm: km,
  averagePace: '5:00',
  durationSeconds: (km * 300).round(),
  date: DateTime(2026, 11, 9, 7, minute),
  routePolyline: '',
  cloudId: cloudId,
);

void main() {
  sqfliteFfiInit();

  late Database db;
  final dbs = DatabaseService.instance;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 17,
        onCreate: (db, _) => DatabaseService.createSchemaForTesting(db),
      ),
    );
    DatabaseService.useDatabaseForTesting(db);
  });

  tearDown(() async {
    DatabaseService.useDatabaseForTesting(null);
    await db.close();
  });

  group('cloud id', () {
    test('markRunSynced stores the cloud id and it round-trips', () async {
      final id = await dbs.insertRun(_run());
      expect((await dbs.getRunById(id))!.cloudId, isNull);

      await dbs.markRunSynced(id, cloudId: 412);

      final saved = (await dbs.getRunById(id))!;
      expect(saved.syncedToCloud, isTrue);
      expect(saved.cloudId, 412);
    });

    test('markRunSynced without an id keeps a stored one', () async {
      final id = await dbs.insertRun(_run(cloudId: 7));
      await dbs.markRunSynced(id);
      expect((await dbs.getRunById(id))!.cloudId, 7);
    });

    test('synced runs without a cloud id are listed for backfill', () async {
      final a = await dbs.insertRun(_run(minute: 0));
      final b = await dbs.insertRun(_run(minute: 30));
      await dbs.markRunSynced(a); // synced before ids were stored
      await dbs.markRunSynced(b, cloudId: 9);
      await dbs.insertRun(_run(minute: 50)); // never uploaded

      final missing = await dbs.getRunsMissingCloudId();
      expect(missing.map((m) => m.$1), [a]);

      await dbs.setRunCloudId(a, 8);
      expect(await dbs.getRunsMissingCloudId(), isEmpty);
    });

    test('a restored cloud row carries its runs.id', () {
      final record = CloudSyncService.recordFromCloudRow({
        'id': 80,
        'distance_km': 6.15,
        'average_pace': '4:56',
        'duration_seconds': 1823,
        'date': '2026-10-18T13:41:45.001805+00:00',
      });
      expect(record.cloudId, 80);
    });
  });

  group('deleteRun queues the cloud delete', () {
    test('a synced run queues its cloud id, date (UTC) and distance', () async {
      final id = await dbs.insertRun(_run(km: 6.2));
      await dbs.markRunSynced(id, cloudId: 55);

      await dbs.deleteRun(id, userId: 'user-a');

      expect(await dbs.getRunById(id), isNull);
      final queued = await dbs.getPendingCloudDeletes();
      expect(queued, hasLength(1));
      expect(queued.first['cloud_id'], 55);
      expect(queued.first['user_id'], 'user-a');
      expect(queued.first['distance_km'], 6.2);
      expect(
        DateTime.parse(queued.first['run_date'] as String),
        DateTime(2026, 11, 9, 7).toUtc(),
      );
      expect((queued.first['run_date'] as String).endsWith('Z'), isTrue);
    });

    test('a run synced before ids were stored still queues (no id)', () async {
      final id = await dbs.insertRun(_run());
      await dbs.markRunSynced(id);

      await dbs.deleteRun(id);

      final queued = await dbs.getPendingCloudDeletes();
      expect(queued, hasLength(1));
      expect(queued.first['cloud_id'], isNull);
      expect(queued.first['user_id'], isNull);
    });

    test(
      'signed out, a run that never reached the cloud queues nothing',
      () async {
        final id = await dbs.insertRun(_run());
        await dbs.deleteRun(id);
        expect(await dbs.getPendingCloudDeletes(), isEmpty);
      },
    );

    test(
      'signed in, an "unsynced" run still queues (upload may have landed)',
      () async {
        final id = await dbs.insertRun(_run());
        await dbs.deleteRun(id, userId: 'user-a');
        final queued = await dbs.getPendingCloudDeletes();
        expect(queued, hasLength(1));
        expect(queued.first['cloud_id'], isNull);
      },
    );

    test(
      'clearPendingCloudDeletes empties the queue (account deletion)',
      () async {
        for (final m in [0, 20]) {
          final id = await dbs.insertRun(_run(minute: m));
          await dbs.markRunSynced(id, cloudId: m + 1);
          await dbs.deleteRun(id);
        }
        expect(await dbs.getPendingCloudDeletes(), hasLength(2));
        await dbs.clearPendingCloudDeletes();
        expect(await dbs.getPendingCloudDeletes(), isEmpty);
      },
    );

    test(
      'CloudSyncService.deleteRun deletes locally even with no Supabase',
      () async {
        final id = await dbs.insertRun(_run());
        await dbs.markRunSynced(id, cloudId: 3);

        await CloudSyncService.instance.deleteRun(id);

        expect(await dbs.getRunById(id), isNull);
        // Not signed in (Supabase never initialised): stays queued for later.
        expect(await CloudSyncService.instance.pushPendingDeletes(), 1);
        expect(await dbs.getPendingCloudDeletes(), hasLength(1));
      },
    );

    test('removePendingCloudDelete clears one entry', () async {
      final id = await dbs.insertRun(_run());
      await dbs.markRunSynced(id, cloudId: 3);
      await dbs.deleteRun(id);
      final queued = await dbs.getPendingCloudDeletes();

      await dbs.removePendingCloudDelete(queued.first['id'] as int);

      expect(await dbs.getPendingCloudDeletes(), isEmpty);
    });
  });

  group('restore never brings back a run deleted here', () {
    Map<String, dynamic> row({int id = 55, String? date, double km = 6.2}) => {
      'id': id,
      'date': date ?? '2026-11-09T01:30:00.000Z',
      'distance_km': km,
    };

    test('matched by cloud id', () {
      final queued = [
        {
          'cloud_id': 55,
          'run_date': '2020-01-01T00:00:00.000Z',
          'distance_km': 1.0,
        },
      ];
      expect(CloudSyncService.isPendingDelete(row(), queued), isTrue);
      expect(CloudSyncService.isPendingDelete(row(id: 56), queued), isFalse);
    });

    test('matched by date + distance when no id was stored', () {
      final queued = [
        {
          'cloud_id': null,
          'run_date': '2026-11-09T01:30:20.000Z',
          'distance_km': 6.21,
        },
      ];
      expect(CloudSyncService.isPendingDelete(row(), queued), isTrue);
      expect(
        CloudSyncService.isPendingDelete(row(km: 10), queued),
        isFalse,
        reason: 'same time, different run distance',
      );
      expect(
        CloudSyncService.isPendingDelete(
          row(date: '2026-11-09T02:30:00.000Z'),
          queued,
        ),
        isFalse,
        reason: 'an hour apart',
      );
    });

    test('nothing queued → nothing skipped', () {
      expect(CloudSyncService.isPendingDelete(row(), const []), isFalse);
    });
  });

  group('date-window fallback deletes at most one run', () {
    final at = DateTime.utc(2026, 11, 9, 1, 30);
    test('picks the closest matching row by time', () {
      final rows = [
        {'id': 1, 'distance_km': 5.0, 'date': '2026-11-09T01:30:50.000Z'},
        {'id': 2, 'distance_km': 5.01, 'date': '2026-11-09T01:30:05.000Z'},
        {'id': 3, 'distance_km': 9.0, 'date': '2026-11-09T01:30:00.000Z'},
      ];
      expect(CloudSyncService.closestRunId(rows, date: at, distanceKm: 5.0), 2);
    });

    test('no distance match → nothing', () {
      final rows = [
        {'id': 3, 'distance_km': 9.0, 'date': '2026-11-09T01:30:00.000Z'},
      ];
      expect(
        CloudSyncService.closestRunId(rows, date: at, distanceKm: 5.0),
        isNull,
      );
    });
  });
}
