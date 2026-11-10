// lib/services/run_photo_service.dart
//
// Photos attached to runs (docs/activity_photos.md). Offline-first, like runs:
//  1. [addPhotos] processes picked images (EXIF/GPS stripped, display + thumb
//     JPEGs), writes them under the documents dir and queues a `run_photos`
//     SQLite row (state 'pending'). Works with no network / signed out.
//  2. [pushPending] uploads queued photos once their run has a cloud id —
//     objects first, then the `public.run_photos` row — and applies queued
//     deletes and reorders. Called from CloudSyncService.pushRunPhotos (every
//     sync) so retries ride on the existing triggers.
//  3. Cloud reads ([cloudPhotosForRuns], [signedUrls]) serve the detail screen
//     on a fresh install and the friends feed (Phase 2/3).
//
// Supabase access sits behind [RunPhotoRemote] so the pipeline is unit-tested
// with an in-memory fake.

import 'dart:async';
import 'dart:io';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/run_photo.dart';
import '../utils/database_service.dart';
import '../utils/photo_processor.dart';
import '../utils/uuid.dart';

/// What [RunPhotoService.addPhotos] did with a pick.
class AddPhotosResult {
  final List<RunPhoto> added;

  /// Images that couldn't be decoded (exotic formats).
  final int unreadable;

  /// Images left out because the run already has [RunPhoto.maxPerRun].
  final int overCap;

  const AddPhotosResult({
    this.added = const [],
    this.unreadable = 0,
    this.overCap = 0,
  });
}

/// Why a photo is being reported (`content_reports.reason`).
enum ReportReason {
  inappropriate('inappropriate', 'Inappropriate or offensive'),
  spam('spam', 'Spam or misleading'),
  harassment('harassment', 'Harassment or bullying'),
  other('other', 'Something else');

  final String code;
  final String label;
  const ReportReason(this.code, this.label);
}

enum ReportResult { reported, alreadyReported, failed }

/// The Supabase side of run photos.
abstract class RunPhotoRemote {
  /// Signed-in user id, or null. May throw if Supabase isn't initialised.
  String? get userId;

  /// Uploads a new object. An object already at [path] (a retry after a
  /// half-finished upload) counts as success — paths are unique per photo.
  Future<void> upload(String path, Uint8List jpeg);

  Future<void> remove(List<String> paths);

  /// Full paths of the files directly inside [folder]. Empty when the bucket
  /// doesn't exist yet (migration not applied).
  Future<List<String>> listFiles(String folder);

  /// Names of the sub-folders of [folder]. Empty when the bucket is missing.
  Future<List<String>> listFolders(String folder);

  Future<void> upsertRow(Map<String, dynamic> row);
  Future<void> deleteRow(String id);
  Future<void> reorder(int cloudRunId, List<String> idsInOrder);
  Future<List<Map<String, dynamic>>> rowsForRuns(List<int> cloudRunIds);

  /// Signed URL per object path (paths that couldn't be signed are absent).
  Future<Map<String, String>> signedUrls(List<String> paths, int expiresIn);

  /// Files a `content_reports` row. Throws on failure; a duplicate (already
  /// reported) surfaces as Postgres `23505`.
  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
    String? details,
  });
}

class SupabaseRunPhotoRemote implements RunPhotoRemote {
  static const bucket = 'run-photos';
  SupabaseClient get _c => Supabase.instance.client;
  StorageFileApi get _bucket => _c.storage.from(bucket);

  @override
  String? get userId => _c.auth.currentUser?.id;

  static bool _isMissingBucket(StorageException e) =>
      e.statusCode == '404' &&
      e.message.toLowerCase().contains('bucket not found');

  static bool _isAlreadyThere(StorageException e) =>
      e.statusCode == '409' ||
      e.message.toLowerCase().contains('already exists') ||
      e.message.toLowerCase().contains('duplicate');

  @override
  Future<void> upload(String path, Uint8List jpeg) async {
    try {
      await _bucket.uploadBinary(
        path,
        jpeg,
        fileOptions: const FileOptions(
          contentType: 'image/jpeg',
          upsert: false,
          cacheControl: '31536000', // immutable: a fresh path per photo
        ),
      );
    } on StorageException catch (e) {
      if (!_isAlreadyThere(e)) rethrow;
    }
  }

  @override
  Future<void> remove(List<String> paths) async {
    if (paths.isEmpty) return;
    await _bucket.remove(paths);
  }

  Future<List<FileObject>> _list(String folder) async {
    const page = 1000;
    final all = <FileObject>[];
    try {
      for (var offset = 0; ; offset += page) {
        final batch = await _bucket.list(
          path: folder,
          searchOptions: SearchOptions(limit: page, offset: offset),
        );
        all.addAll(batch);
        if (batch.length < page) break;
      }
    } on StorageException catch (e) {
      if (_isMissingBucket(e)) return const [];
      rethrow;
    }
    return all;
  }

  @override
  Future<List<String>> listFiles(String folder) async => [
    for (final f in await _list(folder))
      if (f.id != null) '$folder/${f.name}',
  ];

  @override
  Future<List<String>> listFolders(String folder) async => [
    for (final f in await _list(folder))
      if (f.id == null) f.name,
  ];

  @override
  Future<void> upsertRow(Map<String, dynamic> row) =>
      _c.from('run_photos').upsert(row, onConflict: 'id');

  @override
  Future<void> deleteRow(String id) =>
      _c.from('run_photos').delete().eq('id', id);

  @override
  Future<void> reorder(int cloudRunId, List<String> idsInOrder) => _c.rpc(
    'reorder_run_photos',
    params: {'p_run_id': cloudRunId, 'p_ids': idsInOrder},
  );

  @override
  Future<List<Map<String, dynamic>>> rowsForRuns(List<int> cloudRunIds) async {
    if (cloudRunIds.isEmpty) return const [];
    final rows = await _c
        .from('run_photos')
        .select(
          'id, run_id, storage_path, thumb_path, position, width, height, '
          'created_at',
        )
        .inFilter('run_id', cloudRunIds)
        .order('position');
    return (rows as List).cast<Map<String, dynamic>>();
  }

  @override
  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
    String? details,
  }) => _c.from('content_reports').insert({
    'target_type': targetType,
    'target_id': targetId,
    'reason': reason,
    'details': ?details,
  });

  @override
  Future<Map<String, String>> signedUrls(
    List<String> paths,
    int expiresIn,
  ) async {
    if (paths.isEmpty) return const {};
    final signed = await _bucket.createSignedUrls(paths, expiresIn);
    // A path that can't be signed (not visible / missing) comes back with a
    // null token, which the client turns into ".../storage/v1null".
    return {
      for (final s in signed)
        if (s.signedUrl.contains('/object/sign/')) s.path: s.signedUrl,
    };
  }
}

class RunPhotoService {
  RunPhotoService({
    RunPhotoRemote? remote,
    DatabaseService? db,
    Future<Directory> Function()? documentsDir,
    Future<ProcessedPhoto?> Function(Uint8List raw)? process,
    DateTime Function()? now,
  }) : _remote = remote ?? SupabaseRunPhotoRemote(),
       _db = db ?? DatabaseService.instance,
       _documentsDir = documentsDir ?? getApplicationDocumentsDirectory,
       _process = process ?? PhotoProcessor.processInBackground,
       _now = now ?? DateTime.now;

  static final RunPhotoService instance = RunPhotoService();

  /// Automatic retries per photo before it waits for [retryFailed].
  static const int maxAttempts = 5;

  /// Lifetime of signed URLs, and how close to expiry one is re-minted.
  static const int signedUrlSeconds = 3600;
  static const Duration _signedUrlMargin = Duration(minutes: 5);

  final RunPhotoRemote _remote;
  final DatabaseService _db;
  final Future<Directory> Function() _documentsDir;
  final Future<ProcessedPhoto?> Function(Uint8List raw) _process;
  final DateTime Function() _now;

  Future<int>? _pushing;
  final Map<String, (String, DateTime)> _signed = {};

  /// Bumped whenever a run's photos change locally — Phase 2 UI listens.
  final ValueNotifier<int> changes = ValueNotifier(0);

  Future<File> _file(String relative) async =>
      File(p.join((await _documentsDir()).path, relative));

  /// The signed-in user's id, or null.
  String? get currentUserId => _uid();

  /// True when [photo] is the signed-in user's own (its objects live in their
  /// folder) — own photos can't be reported.
  /// Signed out counts as "own" too: there's no account to report from.
  bool isOwnPhoto(RunPhoto photo) {
    final uid = _uid();
    if (photo.localRunId != null || uid == null) return true;
    final path = photo.storagePath;
    return path != null && path.startsWith('$uid/');
  }

  /// Reports someone else's [photo] for moderators to review. Never throws.
  Future<ReportResult> reportPhoto(
    RunPhoto photo,
    ReportReason reason, {
    String? details,
  }) async {
    try {
      await _remote.report(
        targetType: 'run_photo',
        targetId: photo.id,
        reason: reason.code,
        details: details,
      );
      return ReportResult.reported;
    } on PostgrestException catch (e) {
      if (e.code == '23505') return ReportResult.alreadyReported;
      debugPrint('[RunPhotos] report failed: ${e.code} ${e.message}');
      return ReportResult.failed;
    } catch (e) {
      debugPrint('[RunPhotos] report failed: $e');
      return ReportResult.failed;
    }
  }

  /// Absolute file for a local photo's [relative] path (for Image.file).
  Future<File> localFile(String relative) => _file(relative);

  String? _uid() {
    try {
      return _remote.userId;
    } catch (_) {
      return null; // Supabase never initialised (tests, previews)
    }
  }

  // ── Local: add / list / delete / reorder ─────────────────────────────────

  /// Photos shown for local run [localRunId], cover first.
  Future<List<RunPhoto>> photosForLocalRun(int localRunId) async => [
    for (final r in await _db.getRunPhotoRows(localRunId))
      RunPhoto.fromLocalMap(r),
  ];

  /// Processes [images] (raw picked bytes, in pick order) and attaches them to
  /// local run [localRunId], after any existing photos. Never exceeds
  /// [RunPhoto.maxPerRun]. Nothing touches the network.
  Future<AddPhotosResult> addPhotos(
    int localRunId,
    List<Uint8List> images,
  ) async {
    final existing = await photosForLocalRun(localRunId);
    final room = RunPhoto.maxPerRun - existing.length;
    if (room <= 0) return AddPhotosResult(overCap: images.length);
    var nextPosition = existing.isEmpty ? 0 : existing.last.position + 1;
    final added = <RunPhoto>[];
    var unreadable = 0;
    for (final raw in images.take(room)) {
      ProcessedPhoto? out;
      try {
        out = await _process(raw);
      } catch (e) {
        debugPrint('[RunPhotos] processing failed: $e');
      }
      if (out == null) {
        unreadable++;
        continue;
      }
      final id = uuidV4();
      final photo = RunPhoto(
        id: id,
        localRunId: localRunId,
        position: nextPosition++,
        width: out.width,
        height: out.height,
        displayFile: RunPhoto.localDisplayFile(localRunId, id),
        thumbFile: RunPhoto.localThumbFile(localRunId, id),
        createdAt: _now().toUtc(),
      );
      final display = await _file(photo.displayFile!);
      await display.parent.create(recursive: true);
      await display.writeAsBytes(out.display, flush: true);
      await (await _file(
        photo.thumbFile!,
      )).writeAsBytes(out.thumb, flush: true);
      await _db.upsertRunPhoto(photo.toLocalMap());
      added.add(photo);
    }
    if (added.isNotEmpty) changes.value++;
    return AddPhotosResult(
      added: added,
      unreadable: unreadable,
      overCap: (images.length - room).clamp(0, images.length),
    );
  }

  /// Removes [photo]. Its local files go now; a photo already in the cloud is
  /// queued ('pending_delete') so [pushPending] removes the cloud copy.
  Future<void> deletePhoto(RunPhoto photo) async {
    await _deleteFiles(photo);
    if (photo.state == RunPhotoState.uploaded) {
      await _db.updateRunPhotoFields(photo.id, {
        'state': RunPhotoState.pendingDelete.code,
        'display_file': null,
        'thumb_file': null,
      });
    } else {
      // Never reached the cloud — nothing to undo there. An upload already
      // in flight notices the row is gone and removes what it sent.
      await _db.deleteRunPhotoRow(photo.id);
    }
    changes.value++;
  }

  /// Sets the display order of local run [localRunId]'s photos to
  /// [idsInOrder] (first = cover). Uploaded photos are flagged so the cloud
  /// order is pushed on the next sync.
  Future<void> reorder(int localRunId, List<String> idsInOrder) async {
    final photos = {
      for (final p in await photosForLocalRun(localRunId)) p.id: p,
    };
    for (var i = 0; i < idsInOrder.length; i++) {
      final photo = photos[idsInOrder[i]];
      if (photo == null || photo.position == i) continue;
      await _db.updateRunPhotoFields(photo.id, {
        'position': i,
        if (photo.state == RunPhotoState.uploaded) 'order_synced': 0,
      });
    }
    changes.value++;
  }

  /// Copies cloud run [cloudRunId]'s photos into local run [localRunId] as
  /// 'uploaded' rows with no files — the athlete's own run on a fresh phone
  /// (after a restore) can then be shown and edited like any other; images
  /// load through [signedUrls]. Photos already known locally are left alone.
  /// Returns how many were added. Never throws.
  Future<int> hydrateFromCloud(int localRunId, int cloudRunId) async {
    try {
      final known = {
        for (final r in await _db.getRunPhotoRowsIncludingDeleted(localRunId))
          r['id'] as String,
      };
      final cloud = (await cloudPhotosForRuns([cloudRunId]))[cloudRunId];
      var added = 0;
      for (final photo in cloud ?? const <RunPhoto>[]) {
        if (known.contains(photo.id)) continue;
        await _db.upsertRunPhoto(
          RunPhoto(
            id: photo.id,
            localRunId: localRunId,
            position: photo.position,
            width: photo.width,
            height: photo.height,
            state: RunPhotoState.uploaded,
            storagePath: photo.storagePath,
            thumbPath: photo.thumbPath,
            createdAt: photo.createdAt,
          ).toLocalMap(),
        );
        added++;
      }
      if (added > 0) changes.value++;
      return added;
    } catch (e) {
      debugPrint('[RunPhotos] hydrate failed: $e');
      return 0;
    }
  }

  /// Lets photos that ran out of automatic retries try again.
  Future<void> retryFailed(int localRunId) async {
    for (final photo in await photosForLocalRun(localRunId)) {
      if (photo.state == RunPhotoState.pending && photo.attempts > 0) {
        await _db.updateRunPhotoFields(photo.id, {'attempts': 0});
      }
    }
  }

  /// Deletes local run [localRunId]'s photo files (its rows go with
  /// DatabaseService.deleteRun). Never throws.
  Future<void> deleteLocalFilesForRun(int localRunId) async {
    try {
      final dir = Directory(
        p.join((await _documentsDir()).path, RunPhoto.localDir(localRunId)),
      );
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('[RunPhotos] deleteLocalFilesForRun failed: $e');
    }
  }

  /// Deletes every local photo file (sign-out / account deletion, alongside
  /// DatabaseService.deleteAllRuns). Never throws.
  Future<void> deleteAllLocalFiles() async {
    try {
      final dir = Directory(p.join((await _documentsDir()).path, 'run_photos'));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('[RunPhotos] deleteAllLocalFiles failed: $e');
    }
    _signed.clear();
  }

  Future<void> _deleteFiles(RunPhoto photo) async {
    for (final rel in [photo.displayFile, photo.thumbFile]) {
      if (rel == null) continue;
      try {
        final f = await _file(rel);
        if (await f.exists()) await f.delete();
      } catch (e) {
        debugPrint('[RunPhotos] could not delete $rel: $e');
      }
    }
  }

  // ── Push ──────────────────────────────────────────────────────────────────

  /// Uploads queued photos, removes queued deletes and pushes reorders.
  /// Photos of runs without a cloud id yet wait (CloudSyncService fills cloud
  /// ids before calling this). Concurrent calls share one pass. Returns how
  /// many photos still have cloud work left. Never throws.
  Future<int> pushPending() =>
      _pushing ??= _pushPending().whenComplete(() => _pushing = null);

  Future<int> _pushPending() async {
    try {
      final uid = _uid();
      if (uid == null) return await _db.countRunPhotosNeedingSync();
      final queued = [
        for (final r in await _db.getRunPhotoRowsNeedingSync())
          RunPhoto.fromLocalMap(r),
      ];

      for (final photo in queued.where(
        (p) => p.state == RunPhotoState.pendingDelete,
      )) {
        await _pushDelete(photo);
      }

      final byRun = <int, List<RunPhoto>>{};
      for (final photo in queued) {
        if (photo.state == RunPhotoState.pendingDelete) continue;
        byRun.putIfAbsent(photo.localRunId!, () => []).add(photo);
      }
      for (final entry in byRun.entries) {
        await _pushRun(uid, entry.key, entry.value);
      }
      return await _db.countRunPhotosNeedingSync();
    } catch (e, stack) {
      debugPrint('[RunPhotos] push failed: $e');
      FirebaseCrashlytics.instance.recordError(
        e,
        stack,
        reason: 'run photo push failed',
      );
      return -1;
    }
  }

  Future<void> _pushDelete(RunPhoto photo) async {
    try {
      final paths = [photo.storagePath, photo.thumbPath].nonNulls.toList();
      await _remote.remove(paths);
      await _remote.deleteRow(photo.id);
      await _db.deleteRunPhotoRow(photo.id);
    } catch (e) {
      debugPrint('[RunPhotos] cloud delete deferred: $e');
    }
  }

  Future<void> _pushRun(
    String uid,
    int localRunId,
    List<RunPhoto> photos,
  ) async {
    final run = await _db.getRunById(localRunId);
    if (run == null) {
      // The run is gone (its rows should have gone with it).
      for (final photo in photos) {
        await _db.deleteRunPhotoRow(photo.id);
      }
      return;
    }
    final cloudRunId = run.cloudId;
    if (cloudRunId == null) return; // run not in the cloud yet

    for (final photo in photos.where((p) => p.state == RunPhotoState.pending)) {
      if (photo.attempts >= maxAttempts) continue;
      if (!await _uploadOne(uid, cloudRunId, photo)) break; // keep order
    }

    final current = await photosForLocalRun(localRunId);
    if (current.any(
      (p) => p.state == RunPhotoState.uploaded && !p.orderSynced,
    )) {
      try {
        // Every shown photo, so cloud positions match local ones exactly
        // (ids not in the cloud yet are ignored by the RPC but keep their
        // slot; they upload with that same position).
        await _remote.reorder(cloudRunId, [for (final p in current) p.id]);
        for (final p in current) {
          if (p.state == RunPhotoState.uploaded) {
            await _db.updateRunPhotoFields(p.id, {'order_synced': 1});
          }
        }
      } catch (e) {
        debugPrint('[RunPhotos] reorder deferred: $e');
      }
    }
  }

  /// True when [photo] is now in the cloud (or was rejected for good — the
  /// run's later photos may still go up). False on a retryable failure.
  Future<bool> _uploadOne(String uid, int cloudRunId, RunPhoto photo) async {
    final displayPath = RunPhoto.displayObjectPath(uid, cloudRunId, photo.id);
    final thumbPath = RunPhoto.thumbObjectPath(uid, cloudRunId, photo.id);
    try {
      final display = photo.displayFile == null
          ? null
          : await _file(photo.displayFile!);
      final thumb = photo.thumbFile == null
          ? null
          : await _file(photo.thumbFile!);
      if (display == null ||
          thumb == null ||
          !await display.exists() ||
          !await thumb.exists()) {
        // Files are gone (storage cleared?): nothing left to upload.
        await _db.deleteRunPhotoRow(photo.id);
        changes.value++;
        return true;
      }
      // Read both before sending anything: a delete during the upload
      // removes the files, and a half-sent photo must not be stranded.
      final thumbBytes = await thumb.readAsBytes();
      final displayBytes = await display.readAsBytes();
      await _remote.upload(thumbPath, thumbBytes);
      await _remote.upload(displayPath, displayBytes);
      await _remote.upsertRow(
        photo.toCloudRow(userId: uid, cloudRunId: cloudRunId),
      );
      if (!await _db.runPhotoExists(photo.id)) {
        // Deleted on the phone while this upload was in flight: take the
        // cloud copy straight back out.
        await _remote.remove([displayPath, thumbPath]);
        await _remote.deleteRow(photo.id);
        return true;
      }
      await _db.updateRunPhotoFields(photo.id, {
        'state': RunPhotoState.uploaded.code,
        'storage_path': displayPath,
        'thumb_path': thumbPath,
        'attempts': 0,
        'order_synced': 1,
      });
      changes.value++;
      return true;
    } on PostgrestException catch (e) {
      if (isCapError(e)) {
        try {
          await _remote.remove([displayPath, thumbPath]);
        } catch (_) {}
        await _db.updateRunPhotoFields(photo.id, {
          'state': RunPhotoState.rejected.code,
        });
        changes.value++;
        return true;
      }
      return _failedOrDeleted(photo, e, [displayPath, thumbPath]);
    } catch (e) {
      return _failedOrDeleted(photo, e, [displayPath, thumbPath]);
    }
  }

  /// A failed upload: if the athlete deleted the photo meanwhile, removes
  /// whatever already reached the cloud and reports done; otherwise counts
  /// the failure and reports a retryable error.
  Future<bool> _failedOrDeleted(
    RunPhoto photo,
    Object e,
    List<String> paths,
  ) async {
    if (!await _db.runPhotoExists(photo.id)) {
      try {
        await _remote.remove(paths);
        await _remote.deleteRow(photo.id);
      } catch (_) {
        // Offline: the leftovers go with the run's folder when it's deleted.
      }
      return true;
    }
    await _failed(photo, e);
    return false;
  }

  Future<void> _failed(RunPhoto photo, Object e) async {
    debugPrint('[RunPhotos] upload of ${photo.id} failed: $e');
    // Offline, or the backend isn't deployed yet: not the photo's fault, so
    // it keeps its retry budget (and simply goes up later).
    if (isTransient(e)) return;
    await _db.updateRunPhotoFields(photo.id, {'attempts': photo.attempts + 1});
  }

  /// True for failures that say nothing about the photo itself: no network,
  /// a timeout, or the bucket / table not deployed yet.
  @visibleForTesting
  static bool isTransient(Object e) {
    if (e is SocketException || e is TimeoutException || e is HttpException) {
      return true;
    }
    final text = e.toString().toLowerCase();
    if (text.contains('clientexception') ||
        text.contains('failed host lookup')) {
      return true;
    }
    if (e is StorageException) {
      return e.message.toLowerCase().contains('bucket not found') ||
          (e.statusCode?.startsWith('5') ?? false);
    }
    if (e is PostgrestException) {
      return e.code == 'PGRST205' || e.code == '42P01';
    }
    return false;
  }

  /// True when [e] is the server's 5-photos-per-run cap (`run_photo_cap`).
  @visibleForTesting
  static bool isCapError(PostgrestException e) =>
      e.message.contains('run_photo_cap');

  // ── Cloud cleanup (used by CloudSyncService) ──────────────────────────────

  /// Removes every object of cloud run [cloudRunId]. Call BEFORE deleting the
  /// `runs` row — the `run_photos` rows cascade with it, the objects don't.
  ///
  /// Best-effort: if Storage answers with an error (bucket missing, policy,
  /// anything server-side) the run delete still goes ahead — a leftover
  /// object is better than a deleted run staying in friends' feeds. Only a
  /// network failure throws, so the delete stays queued and retries.
  Future<void> removeCloudObjectsForRun(String uid, int cloudRunId) async {
    try {
      final files = await _remote.listFiles('$uid/$cloudRunId');
      if (files.isNotEmpty) await _remote.remove(files);
    } on StorageException catch (e) {
      _reportCleanupFailure(e);
    }
  }

  /// Removes every object [uid] has in the bucket (account deletion). Same
  /// best-effort rule as [removeCloudObjectsForRun].
  Future<void> removeAllCloudObjects(String uid) async {
    List<String> folders;
    try {
      folders = await _remote.listFolders(uid);
    } on StorageException catch (e) {
      _reportCleanupFailure(e);
      return;
    }
    for (final folder in folders) {
      final runId = int.tryParse(folder);
      if (runId != null) await removeCloudObjectsForRun(uid, runId);
    }
  }

  void _reportCleanupFailure(StorageException e) {
    debugPrint(
      '[RunPhotos] cloud cleanup skipped: ${e.statusCode} ${e.message}',
    );
    if (e.message.toLowerCase().contains('bucket not found')) return;
    try {
      FirebaseCrashlytics.instance.recordError(
        e,
        StackTrace.current,
        reason: 'run photo cleanup failed (objects left behind)',
      );
    } catch (_) {}
  }

  // ── Cloud reads ───────────────────────────────────────────────────────────

  /// Cloud photos per cloud run id, cover first. Missing key = no photos.
  /// Empty on failure (e.g. table not deployed yet) — photos are optional.
  Future<Map<int, List<RunPhoto>>> cloudPhotosForRuns(
    List<int> cloudRunIds,
  ) async {
    try {
      final out = <int, List<RunPhoto>>{};
      for (final row in await _remote.rowsForRuns(cloudRunIds)) {
        final photo = RunPhoto.fromCloudRow(row);
        out.putIfAbsent(photo.cloudRunId!, () => []).add(photo);
      }
      for (final list in out.values) {
        list.sort((a, b) {
          final c = a.position.compareTo(b.position);
          return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
        });
      }
      return out;
    } catch (e) {
      debugPrint('[RunPhotos] cloud read failed: $e');
      return const {};
    }
  }

  /// Signed URLs for object [paths], memoised until close to expiry so the
  /// same URL (and so the same image-cache entry) is reused while scrolling.
  /// Paths that couldn't be signed are absent. Never throws.
  Future<Map<String, String>> signedUrls(List<String> paths) async {
    final now = _now();
    final out = <String, String>{};
    final toSign = <String>[];
    for (final path in paths.toSet()) {
      final cached = _signed[path];
      if (cached != null && cached.$2.difference(now) > _signedUrlMargin) {
        out[path] = cached.$1;
      } else {
        toSign.add(path);
      }
    }
    if (toSign.isEmpty) return out;
    try {
      final fresh = await _remote.signedUrls(toSign, signedUrlSeconds);
      final expires = now.add(const Duration(seconds: signedUrlSeconds));
      fresh.forEach((path, url) {
        _signed[path] = (url, expires);
        out[path] = url;
      });
    } catch (e) {
      debugPrint('[RunPhotos] signing failed: $e');
    }
    return out;
  }
}
