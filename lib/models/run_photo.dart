// lib/models/run_photo.dart
//
// One photo attached to a run (docs/activity_photos.md). Lives in two places:
//  * locally — the `run_photos` SQLite table + two JPEGs under the app's
//    documents dir — which is also the upload outbox;
//  * in the cloud — a `public.run_photos` row + two objects in the private
//    `run-photos` bucket at {userId}/{cloudRunId}/{id}.jpg and {id}_t.jpg.

/// Where a local photo is in its sync lifecycle.
enum RunPhotoState {
  /// Saved on the phone, not in the cloud yet (or a retry is due).
  pending,

  /// Object + row are in the cloud.
  uploaded,

  /// Removed by the athlete; the cloud copy still has to be deleted.
  pendingDelete,

  /// The server refused it for good (e.g. the run already has 5 photos). Kept
  /// so the UI can say why; the athlete can delete it.
  rejected;

  String get code => switch (this) {
    pending => 'pending',
    uploaded => 'uploaded',
    pendingDelete => 'pending_delete',
    rejected => 'rejected',
  };

  static RunPhotoState fromCode(String? code) => switch (code) {
    'uploaded' => uploaded,
    'pending_delete' => pendingDelete,
    'rejected' => rejected,
    _ => pending,
  };
}

class RunPhoto {
  /// Max photos per run at launch. Must match `enforce_run_photo_cap()` in
  /// supabase/migrations/20261109095354_run_photos.sql.
  static const int maxPerRun = 5;

  /// Client-generated uuid, shared by the local and cloud rows.
  final String id;

  /// 0 = cover. Ascending = display order.
  final int position;
  final int? width;
  final int? height;
  final DateTime createdAt;

  // ── Local (null for a photo read from the cloud) ─────────────────────────
  /// SQLite `runs.id` of the run this photo is attached to.
  final int? localRunId;

  /// Paths RELATIVE to the app documents dir (iOS moves the container on app
  /// updates, so absolute paths go stale). Null once evicted / for cloud rows.
  final String? displayFile;
  final String? thumbFile;
  final RunPhotoState state;
  final int attempts;

  /// False after a local reorder that hasn't reached the cloud yet.
  final bool orderSynced;

  // ── Cloud (set once uploaded, or for a photo read from the cloud) ────────
  final int? cloudRunId;
  final String? storagePath;
  final String? thumbPath;

  const RunPhoto({
    required this.id,
    required this.position,
    required this.createdAt,
    this.width,
    this.height,
    this.localRunId,
    this.displayFile,
    this.thumbFile,
    this.state = RunPhotoState.pending,
    this.attempts = 0,
    this.orderSynced = true,
    this.cloudRunId,
    this.storagePath,
    this.thumbPath,
  });

  /// Bucket object paths for photo [photoId] on cloud run [cloudRunId].
  static String displayObjectPath(
    String userId,
    int cloudRunId,
    String photoId,
  ) => '$userId/$cloudRunId/$photoId.jpg';
  static String thumbObjectPath(
    String userId,
    int cloudRunId,
    String photoId,
  ) => '$userId/$cloudRunId/${photoId}_t.jpg';

  /// Local files for photo [photoId] of local run [localRunId], relative to
  /// the documents dir.
  static String localDir(int localRunId) => 'run_photos/$localRunId';
  static String localDisplayFile(int localRunId, String photoId) =>
      '${localDir(localRunId)}/$photoId.jpg';
  static String localThumbFile(int localRunId, String photoId) =>
      '${localDir(localRunId)}/${photoId}_t.jpg';

  Map<String, dynamic> toLocalMap() => {
    'id': id,
    'run_id': localRunId,
    'position': position,
    'display_file': displayFile,
    'thumb_file': thumbFile,
    'width': width,
    'height': height,
    'state': state.code,
    'attempts': attempts,
    'order_synced': orderSynced ? 1 : 0,
    'storage_path': storagePath,
    'thumb_path': thumbPath,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  factory RunPhoto.fromLocalMap(Map<String, dynamic> m) => RunPhoto(
    id: m['id'] as String,
    localRunId: m['run_id'] as int?,
    position: m['position'] as int? ?? 0,
    displayFile: m['display_file'] as String?,
    thumbFile: m['thumb_file'] as String?,
    width: m['width'] as int?,
    height: m['height'] as int?,
    state: RunPhotoState.fromCode(m['state'] as String?),
    attempts: m['attempts'] as int? ?? 0,
    orderSynced: (m['order_synced'] as int? ?? 1) == 1,
    storagePath: m['storage_path'] as String?,
    thumbPath: m['thumb_path'] as String?,
    createdAt:
        DateTime.tryParse(m['created_at'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  );

  /// The `public.run_photos` row for this photo on cloud run [cloudRunId].
  Map<String, dynamic> toCloudRow({
    required String userId,
    required int cloudRunId,
  }) => {
    'id': id,
    'run_id': cloudRunId,
    'user_id': userId,
    'storage_path': displayObjectPath(userId, cloudRunId, id),
    'thumb_path': thumbObjectPath(userId, cloudRunId, id),
    'position': position,
    'width': width,
    'height': height,
  };

  factory RunPhoto.fromCloudRow(Map<String, dynamic> r) => RunPhoto(
    id: r['id'] as String,
    cloudRunId: (r['run_id'] as num?)?.toInt(),
    position: (r['position'] as num?)?.toInt() ?? 0,
    width: (r['width'] as num?)?.toInt(),
    height: (r['height'] as num?)?.toInt(),
    storagePath: r['storage_path'] as String?,
    thumbPath: r['thumb_path'] as String?,
    state: RunPhotoState.uploaded,
    createdAt:
        DateTime.tryParse(r['created_at'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  );

  RunPhoto copyWith({
    int? position,
    RunPhotoState? state,
    int? attempts,
    bool? orderSynced,
    String? storagePath,
    String? thumbPath,
  }) => RunPhoto(
    id: id,
    position: position ?? this.position,
    createdAt: createdAt,
    width: width,
    height: height,
    localRunId: localRunId,
    displayFile: displayFile,
    thumbFile: thumbFile,
    state: state ?? this.state,
    attempts: attempts ?? this.attempts,
    orderSynced: orderSynced ?? this.orderSynced,
    cloudRunId: cloudRunId,
    storagePath: storagePath ?? this.storagePath,
    thumbPath: thumbPath ?? this.thumbPath,
  );
}
