/// Shared fakes for run-photo tests (service + widgets).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:run_app/models/run_photo.dart';
import 'package:run_app/services/run_photo_service.dart';
import 'package:run_app/utils/photo_processor.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, StorageException;

class FakeRemote implements RunPhotoRemote {
  @override
  String? userId = 'u1';

  final Map<String, Uint8List> objects = {};
  final Map<String, Map<String, dynamic>> rows = {};
  final List<List<String>> reorders = [];
  int signCalls = 0;

  /// Fail the next N uploads with a network-style error.
  int failUploads = 0;

  /// Fail the next N uploads with a non-transient server error.
  int rejectUploads = 0;

  /// Runs during each successful upload (to simulate races).
  Future<void> Function()? onUpload;

  /// Make folder listing fail like a missing bucket / policy error.
  StorageException? listError;

  /// Reject row inserts past this many rows per run (server cap).
  int cap = RunPhoto.maxPerRun;

  @override
  Future<void> upload(String path, Uint8List jpeg) async {
    if (failUploads > 0) {
      failUploads--;
      throw const SocketException('offline');
    }
    if (rejectUploads > 0) {
      rejectUploads--;
      throw const StorageException('payload too large', statusCode: '413');
    }
    objects[path] = jpeg;
    await onUpload?.call();
  }

  @override
  Future<void> remove(List<String> paths) async {
    for (final p in paths) {
      objects.remove(p);
    }
  }

  @override
  Future<List<String>> listFiles(String folder) async {
    if (listError != null) throw listError!;
    return _files(folder);
  }

  @override
  Future<List<String>> listFolders(String folder) async {
    if (listError != null) throw listError!;
    return _folders(folder);
  }

  List<String> _files(String folder) => [
    for (final k in objects.keys)
      if (k.startsWith('$folder/') &&
          !k.substring(folder.length + 1).contains('/'))
        k,
  ];

  List<String> _folders(String folder) => {
    for (final k in objects.keys)
      if (k.startsWith('$folder/'))
        k.substring(folder.length + 1).split('/').first,
  }.toList();

  @override
  Future<void> upsertRow(Map<String, dynamic> row) async {
    final id = row['id'] as String;
    final onRun = rows.values.where((r) => r['run_id'] == row['run_id']);
    if (!rows.containsKey(id) && onRun.length >= cap) {
      throw const PostgrestException(message: 'run_photo_cap', code: 'P0001');
    }
    rows[id] = row;
  }

  @override
  Future<void> deleteRow(String id) async => rows.remove(id);

  @override
  Future<void> reorder(int cloudRunId, List<String> idsInOrder) async {
    reorders.add(idsInOrder);
    for (var i = 0; i < idsInOrder.length; i++) {
      rows[idsInOrder[i]]?['position'] = i;
    }
  }

  @override
  Future<List<Map<String, dynamic>>> rowsForRuns(List<int> ids) async => [
    for (final r in rows.values)
      if (ids.contains(r['run_id'])) r,
  ];

  final List<Map<String, String?>> reports = [];

  @override
  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
    String? details,
  }) async {
    if (reports.any((r) => r['target_id'] == targetId)) {
      throw const PostgrestException(message: 'duplicate', code: '23505');
    }
    reports.add({
      'target_type': targetType,
      'target_id': targetId,
      'reason': reason,
      'details': details,
    });
  }

  @override
  Future<Map<String, String>> signedUrls(List<String> paths, int exp) async {
    signCalls++;
    return {for (final p in paths) p: 'https://signed/$p?n=$signCalls'};
  }
}

final ok = Uint8List.fromList([1]);
final bad = Uint8List.fromList([0]);

Future<ProcessedPhoto?> fakeProcess(Uint8List raw) async => raw.first == 0
    ? null
    : ProcessedPhoto(
        display: Uint8List.fromList([9, 9, 9]),
        thumb: Uint8List.fromList([7]),
        width: 1600,
        height: 1200,
      );
