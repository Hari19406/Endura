/// Runs ↔ shoes: a run's distance counts on the pair it's linked to, moves
/// when the run is reassigned, comes off when the run is deleted, and the
/// locker's per-pair run counts come from the linked runs.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/shoe.dart';
import 'package:run_app/services/cloud_sync_service.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

RunRecord _run(double km, {String? shoeId, int minute = 0}) => RunRecord(
  distanceKm: km,
  averagePace: '5:00',
  durationSeconds: (km * 300).round(),
  date: DateTime(2026, 10, 18, 7, minute),
  routePolyline: '',
  shoeId: shoeId,
);

void main() {
  sqfliteFfiInit();

  late Database db;
  final dbs = DatabaseService.instance;

  Future<void> addShoe(String id, double meters) => dbs.upsertShoeRow(
    Shoe(
      id: id,
      userId: 'u',
      brand: 'Brand',
      model: id,
      distanceMeters: meters,
    ).toLocalMap(synced: true),
  );

  Future<double> shoeMeters(String id) async {
    final rows = await db.query('shoes', where: 'id = ?', whereArgs: [id]);
    return (rows.first['distance_meters'] as num).toDouble();
  }

  Future<int> shoeSynced(String id) async {
    final rows = await db.query('shoes', where: 'id = ?', whereArgs: [id]);
    return rows.first['synced_to_cloud'] as int;
  }

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 14,
        onCreate: (db, _) => DatabaseService.createSchemaForTesting(db),
      ),
    );
    DatabaseService.useDatabaseForTesting(db);
    await addShoe('a', 100000);
    await addShoe('b', 0);
  });

  tearDown(() async {
    DatabaseService.useDatabaseForTesting(null);
    await db.close();
  });

  test('shoe_id round-trips through SQLite', () async {
    final id = await dbs.insertRun(_run(5, shoeId: 'a'));
    expect((await dbs.getRunById(id))!.shoeId, 'a');
    final none = await dbs.insertRun(_run(3, minute: 30));
    expect((await dbs.getRunById(none))!.shoeId, isNull);
  });

  test('reassigning a run moves its distance between pairs', () async {
    final id = await dbs.insertRun(_run(10, shoeId: 'a'));
    // Run-save accrues separately; simulate it.
    await db.rawUpdate(
      'UPDATE shoes SET distance_meters = distance_meters + 10000 WHERE id = ?',
      ['a'],
    );

    expect(await dbs.setRunShoe(id, 'b'), isTrue);
    expect(await shoeMeters('a'), 100000);
    expect(await shoeMeters('b'), 10000);
    expect(await shoeSynced('a'), 0);
    expect(await shoeSynced('b'), 0);
    expect((await dbs.getRunById(id))!.shoeId, 'b');

    // Unassigning takes it off without going below zero.
    expect(await dbs.setRunShoe(id, null), isTrue);
    expect(await shoeMeters('b'), 0);
  });

  test('assigning an older run with no shoe adds its distance', () async {
    final id = await dbs.insertRun(_run(7.5));
    expect(await dbs.setRunShoe(id, 'b'), isTrue);
    expect(await shoeMeters('b'), 7500);
    // Same pair again is a no-op.
    expect(await dbs.setRunShoe(id, 'b'), isTrue);
    expect(await shoeMeters('b'), 7500);
  });

  test('deleting a run takes its distance off its pair', () async {
    final id = await dbs.insertRun(_run(4));
    await dbs.setRunShoe(id, 'b');
    expect(await shoeMeters('b'), 4000);
    await dbs.deleteRun(id);
    expect(await shoeMeters('b'), 0);
    expect(await dbs.getRunById(id), isNull);
  });

  test('missing run → setRunShoe false, shoes untouched', () async {
    expect(await dbs.setRunShoe(999, 'a'), isFalse);
    expect(await shoeMeters('a'), 100000);
  });

  test('run stats per pair; deleted pair unlinks its runs', () async {
    await dbs.insertRun(_run(5, shoeId: 'a'));
    await dbs.insertRun(_run(10, shoeId: 'a', minute: 10));
    await dbs.insertRun(_run(3, shoeId: 'b', minute: 20));
    await dbs.insertRun(_run(2, minute: 40));

    final stats = await dbs.getShoeRunStats();
    expect(stats['a']!.runCount, 2);
    expect(stats['a']!.distanceKm, 15);
    expect(stats['b']!.runCount, 1);
    expect(stats.length, 2);

    await dbs.clearRunShoe('a');
    final after = await dbs.getShoeRunStats();
    expect(after.containsKey('a'), isFalse);
    expect(after['b']!.runCount, 1);
  });

  group('cloud payload', () {
    test('includes shoe_id only when set', () {
      final withShoe = CloudSyncService.buildRunPayload(
        userId: 'u',
        run: _run(5, shoeId: 'a'),
      );
      expect(withShoe['shoe_id'], 'a');
      final without = CloudSyncService.buildRunPayload(
        userId: 'u',
        run: _run(5),
      );
      expect(without.containsKey('shoe_id'), isFalse);
    });

    test('drops shoe_id when the column is missing on the server', () {
      final payload = CloudSyncService.buildRunPayload(
        userId: 'u',
        run: _run(5, shoeId: 'a'),
      );
      final reduced = CloudSyncService.withoutMissingOptionalColumn(
        payload,
        const PostgrestException(
          message: "Could not find the 'shoe_id' column of 'runs'",
          code: 'PGRST204',
        ),
      );
      expect(reduced, isNotNull);
      expect(reduced!.containsKey('shoe_id'), isFalse);
    });
  });
}
