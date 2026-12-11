// lib/widgets/run_photos_editor_sheet.dart
//
// Owner-only "Edit photos" bottom sheet: long-press and drag to reorder (the
// first photo leads in the feed), tap ✕ to delete, add more while there's room.
// Changes are saved locally at once; the caller pushes them to the cloud when
// the sheet closes.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/run_photo.dart';
import '../services/analytics_service.dart';
import '../services/run_photo_service.dart';
import '../theme/app_colors.dart';
import 'run_photos_section.dart';

Future<void> showRunPhotosEditor(
  BuildContext context, {
  required int localRunId,
  required RunPhotoService service,
  Future<void> Function()? onAdd,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.colors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => RunPhotosEditorSheet(
      localRunId: localRunId,
      service: service,
      onAdd: onAdd,
    ),
  );
}

class RunPhotosEditorSheet extends StatefulWidget {
  final int localRunId;
  final RunPhotoService service;
  final Future<void> Function()? onAdd;

  const RunPhotosEditorSheet({
    super.key,
    required this.localRunId,
    required this.service,
    this.onAdd,
  });

  @override
  State<RunPhotosEditorSheet> createState() => _RunPhotosEditorSheetState();
}

class _RunPhotosEditorSheetState extends State<RunPhotosEditorSheet> {
  List<RunPhotoImage> _images = const [];
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    widget.service.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.service.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    List<RunPhotoImage> images;
    try {
      final photos = await widget.service.photosForLocalRun(widget.localRunId);
      images = await resolveRunPhotoImages(widget.service, photos);
    } catch (e) {
      debugPrint('[RunPhotosEditor] load failed: $e');
      return;
    }
    if (!mounted || seq != _seq) return;
    setState(() => _images = images);
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex == oldIndex) return;
    HapticFeedback.selectionClick();
    final next = [..._images];
    next.insert(newIndex, next.removeAt(oldIndex));
    setState(() => _images = next);
    await widget.service.reorder(widget.localRunId, [
      for (final i in next) i.photo.id,
    ]);
    Analytics.runPhotosReordered();
  }

  Future<void> _delete(RunPhotoImage image) async {
    final c = context.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: c.surface,
        title: Text(
          'Delete this photo?',
          style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w600),
        ),
        content: Text(
          "It's removed from this run for you and your friends.",
          style: TextStyle(color: c.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: Text('Cancel', style: TextStyle(color: c.textPrimary)),
          ),
          TextButton(
            onPressed: () {
              HapticFeedback.heavyImpact();
              Navigator.pop(dctx, true);
            },
            child: Text('Delete', style: TextStyle(color: c.danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.service.deletePhoto(image.photo);
    Analytics.runPhotoDeleted();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final room = RunPhoto.maxPerRun - _images.length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Edit photos',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                Text(
                  '${_images.length} / ${RunPhoto.maxPerRun}',
                  style: TextStyle(fontSize: 13, color: c.textTertiary),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Hold and drag to reorder.',
              style: TextStyle(fontSize: 12, color: c.textSecondary),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 120,
              child: _images.isEmpty
                  ? Center(
                      child: Text(
                        'No photos on this run',
                        style: TextStyle(color: c.textTertiary),
                      ),
                    )
                  : ReorderableListView.builder(
                      key: const Key('run-photos-reorder-list'),
                      scrollDirection: Axis.horizontal,
                      itemCount: _images.length,
                      onReorder: _reorder,
                      proxyDecorator: (child, _, _) =>
                          Material(color: Colors.transparent, child: child),
                      itemBuilder: (context, i) {
                        final image = _images[i];
                        return Padding(
                          key: ValueKey(image.photo.id),
                          padding: const EdgeInsets.only(right: 4),
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 10,
                                  right: 10,
                                ),
                                child: RunPhotoTile(image: image, size: 104),
                              ),
                              Positioned(
                                right: 0,
                                top: 0,
                                child: Semantics(
                                  button: true,
                                  label: 'Delete photo',
                                  child: GestureDetector(
                                    key: Key(
                                      'run-photo-delete-${image.photo.id}',
                                    ),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _delete(image),
                                    // 44px target around the 24px badge.
                                    child: SizedBox(
                                      width: 44,
                                      height: 44,
                                      child: Center(
                                        child: Container(
                                          width: 24,
                                          height: 24,
                                          decoration: BoxDecoration(
                                            color: c.surface,
                                            shape: BoxShape.circle,
                                            border: Border.all(color: c.border),
                                          ),
                                          child: Icon(
                                            PhosphorIconsBold.x,
                                            size: 12,
                                            color: c.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (widget.onAdd != null && room > 0)
                  TextButton.icon(
                    onPressed: () {
                      // Close first: the add flow's messages show as
                      // snackbars on the screen behind this sheet.
                      Navigator.pop(context);
                      widget.onAdd!();
                    },
                    icon: Icon(
                      PhosphorIconsRegular.plus,
                      size: 16,
                      color: c.chartAccent,
                    ),
                    label: Text(
                      'Add photos',
                      style: TextStyle(color: c.chartAccent),
                    ),
                  ),
                const Spacer(),
                TextButton(
                  key: const Key('run-photos-editor-done'),
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    'Done',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
