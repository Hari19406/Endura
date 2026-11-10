/// Run photos: offline-first add, upload once the run has a cloud id, deletes
/// and reorders reach the cloud, the 5-photo cap, and cloud cleanup.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/run_photo.dart';
import 'package:run_app/services/run_photo_service.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, StorageException;

import 'run_photo_fakes.dart';

void main() {
  sqfliteFfiInit();

  late Database db;
  late Directory docs;
  late FakeRemote remote;
  late RunPhotoService service;
  late DateTime now;
  final dbs = DatabaseService.instance;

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
    docs = await Directory.systemTemp.createTemp('run_photos_test');
    remote = FakeRemote();
    now = DateTime.utc(2026, 11, 9, 8);
    service = RunPhotoService(
      remote: remote,
      db: dbs,
      documentsDir: () async => docs,
      process: fakeProcess,
      now: () => now,
    );
  });

  tearDown(() async {
    DatabaseService.useDatabaseForTesting(null);
    await db.close();
    await docs.delete(recursive: true);
  });

  group('addPhotos', () {
    test('writes both files and queues pending rows in pick order', () async {
      final run = await addRun();
      final result = await service.addPhotos(run, [ok, ok]);

      expect(result.added, hasLength(2));
      final photos = await service.photosForLocalRun(run);
      expect(photos.map((p) => p.position), [0, 1]);
      expect(photos.every((p) => p.state == RunPhotoState.pending), isTrue);
      final first = photos.first;
      expect(first.displayFile, 'run_photos/$run/${first.id}.jpg');
      expect(await File('${docs.path}/${first.displayFile}').readAsBytes(), [
        9,
        9,
        9,
      ]);
      expect(await File('${docs.path}/${first.thumbFile}').readAsBytes(), [7]);
      expect(remote.objects, isEmpty, reason: 'nothing touches the network');
    });

    test('caps at 5 per run, across several picks', () async {
      final run = await addRun();
      await service.addPhotos(run, [ok, ok, ok]);
      final second = await service.addPhotos(run, [ok, ok, ok, ok]);

      expect(second.added, hasLength(2));
      expect(second.overCap, 2);
      expect(await service.photosForLocalRun(run), hasLength(5));
      expect((await service.addPhotos(run, [ok])).overCap, 1);
    });

    test('counts unreadable images and keeps the rest', () async {
      final run = await addRun();
      final result = await service.addPhotos(run, [bad, ok]);
      expect(result.unreadable, 1);
      expect(result.added, hasLength(1));
    });
  });

  group('pushPending', () {
    test('waits while the run has no cloud id', () async {
      final run = await addRun();
      await service.addPhotos(run, [ok]);

      expect(await service.pushPending(), 1);
      expect(remote.objects, isEmpty);
    });

    test(
      'uploads thumb + display, then the row, once the run is in the cloud',
      () async {
        final run = await addRun(cloudId: 77);
        await service.addPhotos(run, [ok, ok]);

        expect(await service.pushPending(), 0);

        final photos = await service.photosForLocalRun(run);
        for (final p in photos) {
          expect(p.state, RunPhotoState.uploaded);
          expect(p.storagePath, 'u1/77/${p.id}.jpg');
          expect(p.thumbPath, 'u1/77/${p.id}_t.jpg');
          expect(
            remote.objects.keys,
            containsAll([p.storagePath, p.thumbPath]),
          );
          expect(remote.rows[p.id]!['run_id'], 77);
          expect(remote.rows[p.id]!['user_id'], 'u1');
          expect(remote.rows[p.id]!['position'], p.position);
        }
      },
    );

    test('signed out → nothing is sent', () async {
      remote.userId = null;
      final run = await addRun(cloudId: 77);
      await service.addPhotos(run, [ok]);
      expect(await service.pushPending(), 1);
      expect(remote.objects, isEmpty);
    });

    test(
      'an offline upload keeps order and retries later (no attempt used)',
      () async {
        final run = await addRun(cloudId: 77);
        await service.addPhotos(run, [ok, ok]);
        remote.failUploads = 1;

        expect(
          await service.pushPending(),
          2,
          reason: 'stops at the first failure',
        );
        final photos = await service.photosForLocalRun(run);
        expect(
          photos.first.attempts,
          0,
          reason: 'offline is not a photo fault',
        );
        expect(remote.rows, isEmpty);

        expect(await service.pushPending(), 0);
      },
    );

    test('stops retrying after maxAttempts until retryFailed', () async {
      final run = await addRun(cloudId: 77);
      await service.addPhotos(run, [ok]);
      remote.rejectUploads = RunPhotoService.maxAttempts;
      for (var i = 0; i < RunPhotoService.maxAttempts; i++) {
        await service.pushPending();
      }
      await service.pushPending(); // skipped — no attempt left
      expect(remote.objects, isEmpty);

      await service.retryFailed(run);
      expect(await service.pushPending(), 0);
    });

    test('server cap → photo rejected and its objects removed', () async {
      final run = await addRun(cloudId: 77);
      remote.cap = 1;
      await service.addPhotos(run, [ok, ok]);

      await service.pushPending();

      final photos = await service.photosForLocalRun(run);
      expect(photos[0].state, RunPhotoState.uploaded);
      expect(photos[1].state, RunPhotoState.rejected);
      expect(
        remote.objects.keys.where((k) => k.contains(photos[1].id)),
        isEmpty,
      );
    });

    test('concurrent calls share one pass (no double upload)', () async {
      final run = await addRun(cloudId: 77);
      await service.addPhotos(run, [ok]);
      final results = await Future.wait([
        service.pushPending(),
        service.pushPending(),
      ]);
      expect(results, [0, 0]);
      expect(remote.rows, hasLength(1));
    });
  });

  group('delete & reorder', () {
    test('deleting a never-uploaded photo just drops it locally', () async {
      final run = await addRun();
      await service.addPhotos(run, [ok]);
      final photo = (await service.photosForLocalRun(run)).single;

      await service.deletePhoto(photo);

      expect(await service.photosForLocalRun(run), isEmpty);
      expect(await dbs.getRunPhotoRowsNeedingSync(), isEmpty);
      expect(File('${docs.path}/${photo.displayFile}').existsSync(), isFalse);
    });

    test('deleting an uploaded photo removes the cloud copy on push', () async {
      final run = await addRun(cloudId: 77);
      await service.addPhotos(run, [ok]);
      await service.pushPending();
      final photo = (await service.photosForLocalRun(run)).single;

      await service.deletePhoto(photo);
      expect(
        await service.photosForLocalRun(run),
        isEmpty,
        reason: 'hidden now',
      );
      expect(remote.rows, hasLength(1), reason: 'cloud copy until the push');

      expect(await service.pushPending(), 0);
      expect(remote.rows, isEmpty);
      expect(remote.objects, isEmpty);
    });

    test('reordering uploaded photos pushes the new order', () async {
      final run = await addRun(cloudId: 77);
      await service.addPhotos(run, [ok, ok, ok]);
      await service.pushPending();
      final ids = [for (final p in await service.photosForLocalRun(run)) p.id];

      await service.reorder(run, [ids[2], ids[0], ids[1]]);
      expect(
        [for (final p in await service.photosForLocalRun(run)) p.id],
        [ids[2], ids[0], ids[1]],
      );
      expect(await service.pushPending(), 0);
      expect(remote.reorders.single, [ids[2], ids[0], ids[1]]);
      expect(remote.rows[ids[2]]!['position'], 0);

      await service.pushPending();
      expect(remote.reorders, hasLength(1), reason: 'order now in sync');
    });

    test(
      'deleting a run deletes its photo rows; files via the service',
      () async {
        final run = await addRun();
        await service.addPhotos(run, [ok]);

        await service.deleteLocalFilesForRun(run);
        await dbs.deleteRun(run);

        expect(await service.photosForLocalRun(run), isEmpty);
        expect(Directory('${docs.path}/run_photos/$run').existsSync(), isFalse);
      },
    );
  });

  group('review fixes', () {
    test('a photo deleted mid-upload is taken back out of the cloud', () async {
      final run = await addRun(cloudId: 77);
      await service.addPhotos(run, [ok]);
      final photo = (await service.photosForLocalRun(run)).single;
      var deleted = false;
      remote.onUpload = () async {
        if (deleted) return;
        deleted = true;
        await service.deletePhoto(photo); // athlete deletes while uploading
      };

      await service.pushPending();

      expect(remote.rows, isEmpty);
      expect(remote.objects, isEmpty);
      expect(await dbs.getRunPhotoRowsNeedingSync(), isEmpty);
    });

    test('reorder sends every shown photo, pending ones included', () async {
      final run = await addRun(cloudId: 77);
      await service.addPhotos(run, [ok, ok]);
      await service.pushPending();
      remote.failUploads = 100; // the third photo can't upload yet
      await service.addPhotos(run, [ok]);
      final ids = [for (final p in await service.photosForLocalRun(run)) p.id];

      await service.reorder(run, [ids[2], ids[1], ids[0]]);
      await service.pushPending();

      expect(remote.reorders.single, [ids[2], ids[1], ids[0]]);
      expect(remote.rows[ids[1]]!['position'], 1);
      expect(remote.rows[ids[0]]!['position'], 2);
    });

    test(
      'Storage errors never block a run delete (best-effort cleanup)',
      () async {
        remote.objects['u1/77/a.jpg'] = ok;
        remote.listError = const StorageException(
          'Bucket not found',
          statusCode: '404',
        );
        await service.removeCloudObjectsForRun('u1', 77);
        await service.removeAllCloudObjects('u1');
      },
    );

    test(
      'network failures during cleanup still throw (delete stays queued)',
      () async {
        final s = RunPhotoService(
          remote: _NetworkDownRemote(),
          db: dbs,
          documentsDir: () async => docs,
          process: fakeProcess,
        );
        await expectLater(
          s.removeCloudObjectsForRun('u1', 77),
          throwsA(isA<SocketException>()),
        );
      },
    );

    test('isTransient', () {
      expect(RunPhotoService.isTransient(const SocketException('x')), isTrue);
      expect(
        RunPhotoService.isTransient(
          const StorageException('Bucket not found', statusCode: '404'),
        ),
        isTrue,
      );
      expect(
        RunPhotoService.isTransient(
          const PostgrestException(message: 'm', code: 'PGRST205'),
        ),
        isTrue,
      );
      expect(
        RunPhotoService.isTransient(
          const StorageException('payload too large', statusCode: '413'),
        ),
        isFalse,
      );
    });
  });

  group('reporting', () {
    RunPhoto friendPhoto(String id) => RunPhoto(
      id: id,
      position: 0,
      cloudRunId: 9,
      storagePath: 'friend/9/$id.jpg',
      thumbPath: 'friend/9/${id}_t.jpg',
      state: RunPhotoState.uploaded,
      createdAt: DateTime.utc(2026, 11, 9),
    );

    test(
      "reports a friend's photo once; a repeat says already reported",
      () async {
        final photo = friendPhoto('p1');
        expect(
          await service.reportPhoto(photo, ReportReason.spam),
          ReportResult.reported,
        );
        expect(remote.reports.single['target_type'], 'run_photo');
        expect(remote.reports.single['target_id'], 'p1');
        expect(remote.reports.single['reason'], 'spam');
        expect(
          await service.reportPhoto(photo, ReportReason.other),
          ReportResult.alreadyReported,
        );
      },
    );

    test('own photos are recognised (never reportable)', () async {
      expect(service.isOwnPhoto(friendPhoto('p1')), isFalse);
      expect(
        service.isOwnPhoto(
          RunPhoto(
            id: 'mine',
            position: 0,
            storagePath: 'u1/77/mine.jpg',
            createdAt: DateTime.utc(2026),
          ),
        ),
        isTrue,
      );
      final run = await addRun();
      await service.addPhotos(run, [ok]);
      final local = (await service.photosForLocalRun(run)).single;
      expect(service.isOwnPhoto(local), isTrue);
    });
  });

  group('cloud cleanup & reads', () {
    test('removeCloudObjectsForRun / removeAllCloudObjects', () async {
      remote.objects
        ..['u1/77/a.jpg'] = ok
        ..['u1/77/a_t.jpg'] = ok
        ..['u1/78/b.jpg'] = ok
        ..['u2/77/c.jpg'] = ok;

      await service.removeCloudObjectsForRun('u1', 77);
      expect(
        remote.objects.keys,
        unorderedEquals(['u1/78/b.jpg', 'u2/77/c.jpg']),
      );

      await service.removeAllCloudObjects('u1');
      expect(remote.objects.keys, ['u2/77/c.jpg']);
    });

    test('cloudPhotosForRuns groups by run, cover first', () async {
      remote.rows
        ..['b'] = {'id': 'b', 'run_id': 5, 'position': 1, 'storage_path': 's/b'}
        ..['a'] = {'id': 'a', 'run_id': 5, 'position': 0, 'storage_path': 's/a'}
        ..['c'] = {
          'id': 'c',
          'run_id': 6,
          'position': 0,
          'storage_path': 's/c',
        };

      final byRun = await service.cloudPhotosForRuns([5, 6]);
      expect(byRun[5]!.map((p) => p.id), ['a', 'b']);
      expect(byRun[6]!.single.storagePath, 's/c');
    });

    test('signed URLs are reused until close to expiry', () async {
      final first = await service.signedUrls(['x', 'y']);
      final again = await service.signedUrls(['x']);
      expect(again['x'], first['x']);
      expect(remote.signCalls, 1);

      now = now.add(const Duration(minutes: 56));
      final renewed = await service.signedUrls(['x']);
      expect(renewed['x'], isNot(first['x']));
      expect(remote.signCalls, 2);
    });
  });
}

class _NetworkDownRemote extends FakeRemote {
  @override
  Future<List<String>> listFiles(String folder) async =>
      throw const SocketException('offline');
}
