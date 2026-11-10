/// The PHOTOS card: owners can add (skippable, capped) and edit; friends see
/// read-only cloud photos and nothing at all when there are none.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/run_photo.dart';
import 'package:run_app/services/run_photo_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:run_app/widgets/run_photos_section.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../services/run_photo_fakes.dart';

void main() {
  sqfliteFfiInit();

  late Database db;
  late Directory docs;
  late FakeRemote remote;
  late RunPhotoService service;
  final dbs = DatabaseService.instance;

  Widget host(Widget child) => MaterialApp(
    theme: ThemeData(extensions: const [AppColors.dark]),
    home: Scaffold(
      body: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );

  /// Lets real async work (sqflite ffi, file IO) finish, then rebuilds.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 50; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
  }

  Future<int> addRun({int? cloudId}) => dbs.insertRun(
    RunRecord(
      distanceKm: 5,
      averagePace: '5:00',
      durationSeconds: 1500,
      date: DateTime(2026, 11, 9, 7),
      routePolyline: '',
      syncedToCloud: cloudId != null,
      cloudId: cloudId,
    ),
  );

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 18,
        onCreate: (db, _) => DatabaseService.createSchemaForTesting(db),
      ),
    );
    DatabaseService.useDatabaseForTesting(db);
    docs = await Directory.systemTemp.createTemp('run_photos_widget');
    // No disk image cache in widget tests (it needs path_provider).
    cloudPhotoImageFactory = (url, _) => NetworkImage(url);
    remote = FakeRemote()..userId = null; // signed out: no uploads in tests
    service = RunPhotoService(
      remote: remote,
      db: dbs,
      documentsDir: () async => docs,
      process: fakeProcess,
    );
  });

  tearDown(() async {
    DatabaseService.useDatabaseForTesting(null);
    await db.close();
    try {
      await docs.delete(recursive: true);
    } catch (_) {
      // Windows: the image cache can still hold a file handle.
    }
  });

  testWidgets('own run with no photos: an "Add photos" prompt, no Edit', (
    t,
  ) async {
    final run = (await t.runAsync(() => addRun()))!;
    await t.pumpWidget(
      host(
        RunPhotosSection(
          localRunId: run,
          source: 'test',
          service: service,
          picker: (_) async => const [],
        ),
      ),
    );
    await settle(t);

    expect(find.text('Add your photos'), findsOneWidget);
    expect(find.byKey(const Key('run-photos-edit')), findsNothing);
  });

  testWidgets('cancelling the picker adds nothing (photos are optional)', (
    t,
  ) async {
    final run = (await t.runAsync(() => addRun()))!;
    await t.pumpWidget(
      host(
        RunPhotosSection(
          localRunId: run,
          source: 'test',
          service: service,
          picker: (_) async => const [],
        ),
      ),
    );
    await settle(t);
    await t.tap(find.byKey(const Key('run-photos-add')));
    await settle(t);

    expect(await t.runAsync(() => service.photosForLocalRun(run)), isEmpty);
    expect(find.text('Add your photos'), findsOneWidget);
  });

  testWidgets('adding shows thumbnails, the add tile and Edit; asks only for '
      'the room left', (t) async {
    final run = (await t.runAsync(() => addRun()))!;
    final asked = <int>[];
    await t.pumpWidget(
      host(
        RunPhotosSection(
          localRunId: run,
          source: 'test',
          service: service,
          picker: (limit) async {
            asked.add(limit);
            return [ok, ok];
          },
        ),
      ),
    );
    await settle(t);
    await t.tap(find.byKey(const Key('run-photos-add')));
    await settle(t);

    expect(asked, [RunPhoto.maxPerRun]);
    expect(find.byType(RunPhotoTile), findsNWidgets(2));
    expect(find.text('Cover'), findsNothing);
    expect(find.byKey(const Key('run-photos-edit')), findsOneWidget);

    await t.tap(find.byKey(const Key('run-photos-add')));
    await settle(t);
    expect(asked.last, RunPhoto.maxPerRun - 2);
  });

  testWidgets('no add tile once the run has 5 photos', (t) async {
    final run = (await t.runAsync(() => addRun()))!;
    await t.runAsync(() => service.addPhotos(run, List.filled(5, ok)));
    await t.pumpWidget(
      host(RunPhotosSection(localRunId: run, source: 'test', service: service)),
    );
    await settle(t);

    expect(find.byType(RunPhotoTile), findsNWidgets(5));
    expect(find.byKey(const Key('run-photos-add')), findsNothing);
  });

  testWidgets("a friend's run with no photos renders nothing", (t) async {
    await t.pumpWidget(
      host(
        RunPhotosSection(
          cloudRunId: () async => 42,
          source: 'test',
          service: service,
        ),
      ),
    );
    await settle(t);
    expect(find.byKey(const Key('run-photos-section')), findsNothing);
  });

  testWidgets("a friend's photos are read-only", (t) async {
    remote.userId = 'viewer';
    remote.rows['p1'] = {
      'id': 'p1',
      'run_id': 42,
      'position': 0,
      'storage_path': 'f/42/p1.jpg',
      'thumb_path': 'f/42/p1_t.jpg',
    };
    await t.pumpWidget(
      host(
        RunPhotosSection(
          cloudRunId: () async => 42,
          source: 'test',
          service: service,
        ),
      ),
    );
    await settle(t);

    expect(find.byType(RunPhotoTile), findsOneWidget);
    expect(find.byKey(const Key('run-photos-add')), findsNothing);
    expect(find.byKey(const Key('run-photos-edit')), findsNothing);
  });

  testWidgets('own run on a fresh phone pulls its cloud photos in, editable', (
    t,
  ) async {
    remote.userId = 'u1';
    final run = (await t.runAsync(() => addRun(cloudId: 77)))!;
    remote.rows['c1'] = {
      'id': 'c1',
      'run_id': 77,
      'position': 0,
      'storage_path': 'u1/77/c1.jpg',
      'thumb_path': 'u1/77/c1_t.jpg',
    };
    await t.pumpWidget(
      host(
        RunPhotosSection(
          localRunId: run,
          cloudRunId: () async => 77,
          source: 'test',
          service: service,
        ),
      ),
    );
    await settle(t);

    expect(find.byType(RunPhotoTile), findsOneWidget);
    expect(find.byKey(const Key('run-photos-edit')), findsOneWidget);
    final local = (await t.runAsync(() => service.photosForLocalRun(run)))!;
    expect(local.single.state, RunPhotoState.uploaded);
  });

  testWidgets('Edit → delete removes the photo after confirming', (t) async {
    final run = (await t.runAsync(() => addRun()))!;
    await t.runAsync(() => service.addPhotos(run, [ok, ok]));
    await t.pumpWidget(
      host(RunPhotosSection(localRunId: run, source: 'test', service: service)),
    );
    await settle(t);

    await t.tap(find.byKey(const Key('run-photos-edit')));
    await t.pumpAndSettle();
    await settle(t);
    final photos = (await t.runAsync(() => service.photosForLocalRun(run)))!;
    await t.tap(find.byKey(Key('run-photo-delete-${photos.first.id}')));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    await settle(t);

    expect(
      await t.runAsync(() => service.photosForLocalRun(run)),
      hasLength(1),
    );
    await t.tap(find.byKey(const Key('run-photos-editor-done')));
    await t.pumpAndSettle();
    await settle(t);
    expect(find.byType(RunPhotoTile), findsOneWidget);
  });
}
