// lib/widgets/run_photos_section.dart
//
// The PHOTOS card shown on the post-run summary and the activity detail
// screen (docs/activity_photos.md, Phase 2).
//
//  * Own run ([localRunId] set): photos come from the phone (RunPhotoService)
//    and can be added, reordered and deleted. On a fresh phone the run's cloud
//    photos are pulled in first, so they're editable too.
//  * Someone else's run ([localRunId] null): read-only cloud photos, hidden
//    entirely when there are none.

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/run_photo.dart';
import '../screens/run_photo_viewer_screen.dart';
import '../services/analytics_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/run_photo_service.dart';
import '../theme/app_colors.dart';
import 'glass_card.dart';
import 'run_photos_editor_sheet.dart';

/// Picks up to [limit] images and returns their bytes (empty = cancelled).
typedef RunPhotoPicker = Future<List<Uint8List>> Function(int limit);

/// The real gallery picker. image_picker downscales natively first (keeps the
/// isolate decode cheap) and, given these options, hands back JPEG on iOS
/// instead of HEIC.
Future<List<Uint8List>> pickRunPhotosFromGallery(int limit) async {
  final picker = ImagePicker();
  final List<XFile> files;
  if (limit <= 1) {
    final one = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 90,
    );
    files = [?one];
  } else {
    files = await picker.pickMultiImage(
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 90,
      limit: limit,
    );
  }
  return [for (final f in files.take(limit)) await f.readAsBytes()];
}

/// A run photo from the cloud: disk-cached under its object [path], which
/// never changes (a fresh path per photo). Signed URLs change every time
/// they're minted, so keying on the URL would re-download on every launch.
ImageProvider cloudPhotoImage(String url, String path) =>
    cloudPhotoImageFactory(url, path);

/// Test seam: widget tests swap the disk cache (which needs path_provider
/// and runs cleanup timers) for a plain network image.
@visibleForTesting
ImageProvider Function(String url, String path) cloudPhotoImageFactory =
    (url, path) => CachedNetworkImageProvider(url, cacheKey: path);

/// A photo plus the image providers to draw it with (local file or signed
/// cloud URL). Either provider can be null when the image isn't reachable.
class RunPhotoImage {
  final RunPhoto photo;
  final ImageProvider? thumb;
  final ImageProvider? display;
  const RunPhotoImage(this.photo, {this.thumb, this.display});
}

/// Resolves image providers for [photos]: local files when present, else
/// signed URLs for the cloud objects.
Future<List<RunPhotoImage>> resolveRunPhotoImages(
  RunPhotoService service,
  List<RunPhoto> photos,
) async {
  final needUrls = <String>[
    for (final p in photos) ...[
      if (p.thumbFile == null && p.thumbPath != null) p.thumbPath!,
      if (p.displayFile == null && p.storagePath != null) p.storagePath!,
    ],
  ];
  final urls = needUrls.isEmpty
      ? const <String, String>{}
      : await service.signedUrls(needUrls);
  final out = <RunPhotoImage>[];
  for (final p in photos) {
    Future<ImageProvider?> provider(String? file, String? path) async {
      if (file != null) {
        final f = await service.localFile(file);
        if (f.existsSync()) return FileImage(f);
      }
      final url = path == null ? null : urls[path];
      return url == null ? null : cloudPhotoImage(url, path!);
    }

    out.add(
      RunPhotoImage(
        p,
        thumb: await provider(p.thumbFile, p.thumbPath),
        display: await provider(p.displayFile, p.storagePath),
      ),
    );
  }
  return out;
}

/// A run's photos with image providers, for pickers outside the PHOTOS card
/// (e.g. the share card's background). [localRunId] = the viewer's own run
/// on this phone; otherwise [cloudRunId]. Empty on any failure.
Future<List<RunPhotoImage>> loadRunPhotoImages({
  int? localRunId,
  int? cloudRunId,
  RunPhotoService? service,
}) async {
  final s = service ?? RunPhotoService.instance;
  try {
    final photos = localRunId != null
        ? await s.photosForLocalRun(localRunId)
        : cloudRunId != null
        ? (await s.cloudPhotosForRuns([cloudRunId]))[cloudRunId] ?? const []
        : const <RunPhoto>[];
    return await resolveRunPhotoImages(s, photos);
  } catch (e) {
    debugPrint('[RunPhotos] loadRunPhotoImages failed: $e');
    return const [];
  }
}

class RunPhotosSection extends StatefulWidget {
  /// SQLite `runs.id` of the viewer's own run — enables adding and editing.
  final int? localRunId;

  /// Resolves the run's Supabase `runs.id` (friends' runs; own runs on a
  /// fresh phone). Null result = cloud photos unavailable.
  final Future<int?> Function()? cloudRunId;

  /// Where this card is, for analytics: 'summary' or 'detail'.
  final String source;

  final RunPhotoService? service;
  final RunPhotoPicker? picker;

  /// Card padding/spacing to match the host screen's other cards.
  final EdgeInsetsGeometry padding;

  /// Shows the owner's photos without the add / edit controls, and nothing at
  /// all when there are none — the Activity screen, where photos are changed
  /// from Edit Activity instead.
  final bool readOnly;

  /// Space around the card, dropped with it when there's nothing to show.
  final EdgeInsetsGeometry margin;

  const RunPhotosSection({
    super.key,
    this.localRunId,
    this.cloudRunId,
    required this.source,
    this.service,
    this.picker,
    this.padding = const EdgeInsets.all(20),
    this.readOnly = false,
    this.margin = EdgeInsets.zero,
  });

  @override
  State<RunPhotosSection> createState() => _RunPhotosSectionState();
}

class _RunPhotosSectionState extends State<RunPhotosSection> {
  late final RunPhotoService _service =
      widget.service ?? RunPhotoService.instance;
  late final RunPhotoPicker _pick = widget.picker ?? pickRunPhotosFromGallery;

  List<RunPhotoImage> _images = const [];
  bool _loaded = false;
  bool _busy = false;
  bool _hydrated = false;
  int _loadSeq = 0;

  bool get _own => widget.localRunId != null;

  /// The owner, on a surface that allows changes.
  bool get _editable => _own && !widget.readOnly;

  @override
  void initState() {
    super.initState();
    _service.changes.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(RunPhotosSection old) {
    super.didUpdateWidget(old);
    if (old.localRunId != widget.localRunId) {
      _hydrated = false;
      _load();
    }
  }

  @override
  void dispose() {
    _service.changes.removeListener(_load);
    super.dispose();
  }

  /// Never fails: anything the cloud side can't provide (offline, signed out,
  /// Supabase unavailable) just means fewer photos — the owner can always
  /// still add some.
  Future<void> _load() async {
    final seq = ++_loadSeq;
    var photos = const <RunPhoto>[];
    final local = widget.localRunId;
    try {
      if (local != null) {
        photos = await _service.photosForLocalRun(local);
        if (photos.isEmpty && !_hydrated && widget.cloudRunId != null) {
          _hydrated = true;
          final cloudId = await widget.cloudRunId!();
          if (cloudId != null &&
              await _service.hydrateFromCloud(local, cloudId) > 0) {
            photos = await _service.photosForLocalRun(local);
          }
        }
      } else {
        final cloudId = await widget.cloudRunId?.call();
        photos = cloudId == null
            ? const []
            : (await _service.cloudPhotosForRuns([cloudId]))[cloudId] ??
                  const [];
      }
    } catch (e) {
      debugPrint('[RunPhotosSection] load failed: $e');
    }
    List<RunPhotoImage> images;
    try {
      images = await resolveRunPhotoImages(_service, photos);
    } catch (e) {
      debugPrint('[RunPhotosSection] image resolve failed: $e');
      images = [for (final p in photos) RunPhotoImage(p)];
    }
    if (!mounted || seq != _loadSeq) return;
    setState(() {
      _images = images;
      _loaded = true;
    });
  }

  int get _room => RunPhoto.maxPerRun - _images.length;

  Future<void> _add() async {
    final runId = widget.localRunId;
    if (runId == null || _busy || _room <= 0) return;
    HapticFeedback.lightImpact();
    final List<Uint8List> picked;
    try {
      picked = await _pick(_room);
    } catch (e) {
      _snack("Couldn't open your photos.");
      return;
    }
    if (picked.isEmpty || !mounted) return;
    setState(() => _busy = true);
    final result = await _service.addPhotos(runId, picked);
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.added.isNotEmpty) {
      Analytics.runPhotosAdded(
        count: result.added.length,
        source: widget.source,
        unreadable: result.unreadable,
        overCap: result.overCap,
      );
      unawaited(CloudSyncService.instance.pushRunPhotos());
    }
    final notes = [
      if (result.unreadable > 0)
        result.unreadable == 1
            ? "1 photo couldn't be added"
            : "${result.unreadable} photos couldn't be added",
      if (result.overCap > 0) 'Up to ${RunPhoto.maxPerRun} photos per run',
    ];
    if (notes.isNotEmpty) _snack(notes.join(' · '));
  }

  Future<void> _edit() async {
    final runId = widget.localRunId;
    if (runId == null) return;
    HapticFeedback.lightImpact();
    await showRunPhotosEditor(
      context,
      localRunId: runId,
      service: _service,
      onAdd: _room > 0 ? _add : null,
    );
    unawaited(CloudSyncService.instance.pushRunPhotos());
  }

  Future<void> _open(int index) async {
    HapticFeedback.lightImpact();
    Analytics.runPhotoOpened(own: _own);
    await Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (_, _, _) => RunPhotoViewerScreen(
          images: _images,
          initialIndex: index,
          allowReport: !_own,
          service: _service,
        ),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  Future<void> _retry() async {
    final runId = widget.localRunId;
    if (runId == null) return;
    await _service.retryFailed(runId);
    unawaited(CloudSyncService.instance.pushRunPhotos());
    _snack('Trying the upload again');
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    if (!_editable && _images.isEmpty) return const SizedBox.shrink();
    final c = context.colors;
    final stuck = _images.any(
      (i) =>
          i.photo.state == RunPhotoState.pending &&
          i.photo.attempts >= RunPhotoService.maxAttempts,
    );

    return Container(
      key: const Key('run-photos-section'),
      width: double.infinity,
      margin: widget.margin,
      decoration: glassCardDecoration(
        c,
        borderRadius: BorderRadius.circular(16),
      ),
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'PHOTOS',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: c.textTertiary,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              if (_editable && _images.isNotEmpty)
                GestureDetector(
                  key: const Key('run-photos-edit'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _edit,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      'Edit',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.chartAccent,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_editable && _images.isEmpty)
            _UploadBox(busy: _busy, onTap: _add)
          else
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _images.length + (_editable && _room > 0 ? 1 : 0),
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  if (i == _images.length) {
                    return _AddTile(busy: _busy, onTap: _add);
                  }
                  final image = _images[i];
                  return RunPhotoTile(
                    key: ValueKey('run-photo-${image.photo.id}'),
                    image: image,
                    size: 96,
                    onTap: () => _open(i),
                  );
                },
              ),
            ),
          if (stuck) ...[
            const SizedBox(height: 10),
            GestureDetector(
              onTap: _retry,
              child: Text(
                "Some photos haven't uploaded yet. Tap to retry.",
                style: TextStyle(fontSize: 12, color: c.textSecondary),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One square photo thumbnail with its upload state.
class RunPhotoTile extends StatelessWidget {
  final RunPhotoImage image;
  final double size;
  final VoidCallback? onTap;

  const RunPhotoTile({
    super.key,
    required this.image,
    required this.size,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final provider = image.thumb;
    final state = image.photo.state;
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: c.surfaceAlt),
              if (provider != null)
                Hero(
                  tag: 'run-photo-${image.photo.id}',
                  child: Image(
                    image: ResizeImage.resizeIfNeeded(
                      (size * dpr).round(),
                      null,
                      provider,
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => _broken(c),
                  ),
                )
              else
                _broken(c),
              if (state == RunPhotoState.pending)
                Positioned(
                  right: 6,
                  top: 6,
                  child: Icon(
                    PhosphorIconsBold.cloudArrowUp,
                    size: 14,
                    color: Colors.white.withValues(alpha: 0.9),
                    shadows: const [Shadow(blurRadius: 4)],
                  ),
                ),
              if (state == RunPhotoState.rejected)
                Positioned(
                  right: 6,
                  top: 6,
                  child: Icon(
                    PhosphorIconsBold.warningCircle,
                    size: 14,
                    color: c.danger,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _broken(AppColors c) => Center(
    child: Icon(PhosphorIconsRegular.image, color: c.textFaint, size: 22),
  );
}

/// The "+" tile at the end of the photo strip, in the same dashed style as
/// the empty-state upload box.
class _AddTile extends StatelessWidget {
  final bool busy;
  final VoidCallback onTap;
  const _AddTile({required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      key: const Key('run-photos-add'),
      onTap: busy ? null : onTap,
      child: CustomPaint(
        painter: _DashedBorderPainter(color: c.chartAccent, radius: 8),
        child: SizedBox(
          width: 96,
          height: 96,
          child: Center(
            child: busy
                ? _Spinner(color: c.chartAccent)
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(PhosphorIconsRegular.plus, color: c.chartAccent),
                      const SizedBox(height: 4),
                      Text(
                        'Add',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.chartAccent,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Empty state: one dashed upload box across the card.
class _UploadBox extends StatelessWidget {
  final bool busy;
  final VoidCallback onTap;
  const _UploadBox({required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      key: const Key('run-photos-add'),
      behavior: HitTestBehavior.opaque,
      onTap: busy ? null : onTap,
      child: CustomPaint(
        painter: _DashedBorderPainter(color: c.chartAccent, radius: 10),
        child: SizedBox(
          width: double.infinity,
          height: 120,
          child: busy
              ? Center(child: _Spinner(color: c.chartAccent))
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        PhosphorIconsRegular.imageSquare,
                        size: 28,
                        color: c.chartAccent,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Add your photos',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Up to ${RunPhoto.maxPerRun} from your gallery',
                        style: TextStyle(fontSize: 12, color: c.textSecondary),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  final Color color;
  const _Spinner({required this.color});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 20,
    height: 20,
    child: CircularProgressIndicator(strokeWidth: 2, color: color),
  );
}

/// A dashed rounded-rectangle outline with a faint tint inside.
class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;
  const _DashedBorderPainter({required this.color, required this.radius});

  static const double _dash = 6;
  static const double _gap = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    canvas.drawRRect(rrect, Paint()..color = color.withValues(alpha: 0.06));
    final stroke = Paint()
      ..color = color.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final outline = Path()..addRRect(rrect.deflate(0.6));
    for (final metric in outline.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += _dash + _gap) {
        canvas.drawPath(metric.extractPath(d, d + _dash), stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) =>
      old.color != color || old.radius != radius;
}
