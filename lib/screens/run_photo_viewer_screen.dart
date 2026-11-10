// lib/screens/run_photo_viewer_screen.dart
//
// Full-screen run photo viewer: swipe between photos, pinch to zoom. A media
// viewer is black in both themes (like the system gallery), so it uses plain
// black/white rather than theme tokens.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../services/analytics_service.dart';
import '../services/run_photo_service.dart';
import '../theme/app_colors.dart';
import '../widgets/run_photos_section.dart';

class RunPhotoViewerScreen extends StatefulWidget {
  final List<RunPhotoImage> images;
  final int initialIndex;

  /// Offer "Report photo" on photos that aren't the viewer's own (a friend's
  /// run). Off for the athlete's own runs.
  final bool allowReport;
  final RunPhotoService? service;

  const RunPhotoViewerScreen({
    super.key,
    required this.images,
    this.initialIndex = 0,
    this.allowReport = false,
    this.service,
  });

  @override
  State<RunPhotoViewerScreen> createState() => _RunPhotoViewerScreenState();
}

class _RunPhotoViewerScreenState extends State<RunPhotoViewerScreen> {
  late final PageController _pages = PageController(
    initialPage: widget.initialIndex,
  );
  late int _index = widget.initialIndex;
  late final RunPhotoService _service =
      widget.service ?? RunPhotoService.instance;

  bool get _canReport =>
      widget.allowReport && !_service.isOwnPhoto(widget.images[_index].photo);

  Future<void> _report() async {
    final photo = widget.images[_index].photo;
    final reason = await showModalBottomSheet<ReportReason>(
      context: context,
      // The viewer is always dark, so its sheet uses the dark palette.
      backgroundColor: AppColors.dark.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _ReportSheet(),
    );
    if (reason == null || !mounted) return;
    final result = await _service.reportPhoto(photo, reason);
    if (!mounted) return;
    if (result != ReportResult.failed) {
      Analytics.capture(
        'run_photo_reported',
        properties: {'reason': reason.code},
      );
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(switch (result) {
            ReportResult.reported => "Thanks. We'll review this photo.",
            ReportResult.alreadyReported =>
              "You've already reported this photo.",
            ReportResult.failed => "Couldn't send the report. Try again.",
          }),
        ),
      );
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.images.length;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            PageView.builder(
              controller: _pages,
              itemCount: total,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (context, i) => _Page(image: widget.images[i]),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    IconButton(
                      key: const Key('run-photo-viewer-close'),
                      tooltip: 'Close',
                      icon: const Icon(
                        PhosphorIconsRegular.x,
                        color: Colors.white,
                      ),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    const Spacer(),
                    if (total > 1)
                      Padding(
                        padding: EdgeInsets.only(right: _canReport ? 0 : 12),
                        child: Text(
                          '${_index + 1} / $total',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (_canReport)
                      IconButton(
                        key: const Key('run-photo-viewer-more'),
                        tooltip: 'More',
                        icon: const Icon(
                          PhosphorIconsRegular.dotsThreeVertical,
                          color: Colors.white,
                        ),
                        onPressed: _report,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  final RunPhotoImage image;
  const _Page({required this.image});

  @override
  Widget build(BuildContext context) {
    final provider = image.display ?? image.thumb;
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      child: Center(
        child: Hero(
          tag: 'run-photo-${image.photo.id}',
          child: provider == null
              ? const Icon(
                  PhosphorIconsRegular.image,
                  color: Colors.white54,
                  size: 40,
                )
              : Image(
                  image: ResizeImage.resizeIfNeeded(
                    (size.longestSide * dpr).round(),
                    null,
                    provider,
                  ),
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  // Show the thumbnail while the full photo loads.
                  frameBuilder: (context, child, frame, sync) {
                    if (frame != null || sync || image.thumb == null) {
                      return child;
                    }
                    return Image(image: image.thumb!, fit: BoxFit.contain);
                  },
                  errorBuilder: (_, _, _) => const Icon(
                    PhosphorIconsRegular.imageBroken,
                    color: Colors.white54,
                    size: 40,
                  ),
                ),
        ),
      ),
    );
  }
}

/// Reasons sheet for "Report photo". Pops the chosen [ReportReason].
class _ReportSheet extends StatelessWidget {
  const _ReportSheet();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Report photo',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              "Tell us what's wrong. The athlete won't see who reported it.",
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 8),
            for (final r in ReportReason.values)
              ListTile(
                key: Key('report-reason-${r.code}'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  r.label,
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                ),
                trailing: const Icon(
                  PhosphorIconsRegular.caretRight,
                  color: Colors.white54,
                  size: 18,
                ),
                onTap: () => Navigator.pop(context, r),
              ),
          ],
        ),
      ),
    );
  }
}
