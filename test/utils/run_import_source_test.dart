/// Imported watch runs: provenance (source / source_app / external_id)
/// round-trips through SQLite and the cloud payload, the same source record
/// can never be stored twice, and a Supabase project without the columns yet
/// still accepts the upload.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/run_source.dart';
import 'package:run_app/services/cloud_sync_service.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

RunRecord _run({String? externalId, int minute = 0}) => RunRecord(
  distanceKm: 5,
  averagePace: '5:00',
  durationSeconds: 1500,
  date: DateTime(2026, 10, 18, 7, minute),
  routePolyline: '',
  source: externalId == null ? null : RunSource.healthConnect,
  sourceApp: externalId == null ? null : 'Garmin Connect',
  externalId: externalId,
);

void main() {
  sqfliteFfiInit();

  late Database db;
  final dbs = DatabaseService.instance;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 15,
        onCreate: (db, _) => DatabaseService.createSchemaForTesting(db),
      ),
    );
    DatabaseService.useDatabaseForTesting(db);
  });

  tearDown(() async {
    DatabaseService.useDatabaseForTesting(null);
    await db.close();
  });

  test('provenance round-trips; live runs have none', () async {
    final imported = await dbs.insertRun(_run(externalId: 'hc-1'));
    final live = await dbs.insertRun(_run(minute: 40));

    final i = (await dbs.getRunById(imported))!;
    expect(i.source, RunSource.healthConnect);
    expect(i.sourceApp, 'Garmin Connect');
    expect(i.externalId, 'hc-1');

    final l = (await dbs.getRunById(live))!;
    expect(l.source, isNull);
    expect(l.externalId, isNull);

    expect(await dbs.getImportedExternalIds(), {'hc-1'});
  });

  test('one local row per external id', () async {
    await dbs.insertRun(_run(externalId: 'hc-1'));
    await expectLater(
      db.insert('runs', _run(externalId: 'hc-1', minute: 50).toMap()),
      throwsA(isA<DatabaseException>()),
    );
    // Many live runs (null external id) are fine.
    await dbs.insertRun(_run(minute: 10));
    await dbs.insertRun(_run(minute: 20));
    expect((await dbs.getAllRuns()).length, 3);
  });

  test('run windows cover start (end minus duration) to end', () async {
    await dbs.insertRun(_run(minute: 30));
    final windows = await dbs.getRunWindowsSince(DateTime(2026, 10, 18));
    expect(windows, hasLength(1));
    expect(windows.first.$1, DateTime(2026, 10, 18, 7, 5));
    expect(windows.first.$2, DateTime(2026, 10, 18, 7, 30));
  });

  group('cloud payload', () {
    test('includes provenance only for imported runs', () {
      final imported = CloudSyncService.buildRunPayload(
        userId: 'u',
        run: _run(externalId: 'hc-1'),
      );
      expect(imported['source'], RunSource.healthConnect);
      expect(imported['source_app'], 'Garmin Connect');
      expect(imported['external_id'], 'hc-1');

      final live = CloudSyncService.buildRunPayload(userId: 'u', run: _run());
      expect(live.containsKey('source'), isFalse);
      expect(live.containsKey('external_id'), isFalse);
    });

    test('drops provenance when the columns are missing remotely', () {
      final payload = CloudSyncService.buildRunPayload(
        userId: 'u',
        run: _run(externalId: 'hc-1'),
      );
      final reduced = CloudSyncService.withoutMissingOptionalColumn(
        payload,
        const PostgrestException(
          message:
              "Could not find the 'external_id' column of 'runs' in the schema cache",
          code: 'PGRST204',
        ),
      );
      expect(reduced, isNotNull);
      expect(reduced!.keys, isNot(contains('source')));
      expect(reduced.keys, isNot(contains('source_app')));
      expect(reduced.keys, isNot(contains('external_id')));
      expect(reduced['distance_km'], 5);
    });
  });
}
