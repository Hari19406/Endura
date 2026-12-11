// lib/screens/run_photo_viewer_screen.dart
//
// Full-screen run photo viewer: swipe between photos, pinch to zoom. A media
// viewer is black in both themes (like the system gallery), so it uses plain
// black/white rather than theme tokens.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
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

  void _go(int delta) {
    final target = _index + delta;
    if (target < 0 || target >= widget.images.length) return;
    _pages.animateToPage(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  bool get _canReport =>
      widget.allowReport && !_service.isOwnPhoto(widget.images[_index].photo);

  Future<void> _report() async {
    final photo = widget.images[_index].photo;
    final reason = await showModalBottomSheet<ReportReason>(
      context: context,
      // The viewer is always dark, so its sheet uses the dark palette.
      backgroundColor: AppColors.dark.surface,
      isScrollControlled: true,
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
            // Swiping is the way to page; screen readers get the same through
            // these actions.
            Semantics(
              container: true,
              customSemanticsActions: {
                if (_index < total - 1)
                  const CustomSemanticsAction(label: 'Next photo'): () =>
                      _go(1),
                if (_index > 0)
                  const CustomSemanticsAction(label: 'Previous photo'): () =>
                      _go(-1),
              },
              child: PageView.builder(
                controller: _pages,
                itemCount: total,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) => Semantics(
                  image: true,
                  label: total > 1 ? 'Photo ${i + 1} of $total' : 'Run photo',
                  child: _Page(
                    image: widget.images[i],
                    onSwipeDown: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
            ),
            // A soft dark band so the buttons and counter stay readable on a
            // bright photo.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 120,
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const Key('run-photo-viewer-scrim'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.6),
                        Colors.black.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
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
                        child: ExcludeSemantics(
                          child: Text(
                            '${_index + 1} / $total',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    if (_canReport)
                      IconButton(
                        key: const Key('run-photo-viewer-more'),
                        tooltip: 'Report photo',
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

class _Page extends StatefulWidget {
  final RunPhotoImage image;

  /// A quick downward fling while not zoomed (closes the viewer).
  final VoidCallback onSwipeDown;

  const _Page({required this.image, required this.onSwipeDown});

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final TransformationController _zoom = TransformationController();
  Offset _doubleTapAt = Offset.zero;

  bool get _zoomed => _zoom.value.getMaxScaleOnAxis() > 1.01;

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  /// Double-tap: zoom in around the tap, or back out when already zoomed.
  void _toggleZoom() {
    if (_zoomed) {
      _zoom.value = Matrix4.identity();
      return;
    }
    const scale = 2.5;
    final p = _doubleTapAt;
    // Column-major: uniform scale, keeping the tapped point where it is.
    _zoom.value = Matrix4(
      scale,
      0,
      0,
      0, //
      0,
      scale,
      0,
      0, //
      0,
      0,
      1,
      0, //
      -p.dx * (scale - 1),
      -p.dy * (scale - 1),
      0,
      1,
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    final provider = image.display ?? image.thumb;
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return GestureDetector(
      key: const Key('run-photo-page'),
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _zoom,
        minScale: 1,
        maxScale: 4,
        onInteractionEnd: (d) {
          final v = d.velocity.pixelsPerSecond;
          if (!_zoomed && v.dy > 800 && v.dy.abs() > v.dx.abs()) {
            widget.onSwipeDown();
          }
        },
        child: Center(
          child: Hero(
            tag: 'run-photo-${image.photo.id}',
            child: provider == null
                ? const _PhotoProblem(text: "This photo isn't available.")
                : Image(
                    image: ResizeImage.resizeIfNeeded(
                      (size.longestSide * dpr).round(),
                      null,
                      provider,
                    ),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    // The thumbnail while the full photo loads, or a spinner
                    // when there is none.
                    frameBuilder: (context, child, frame, sync) {
                      if (frame != null || sync) return child;
                      if (image.thumb != null) {
                        return Image(image: image.thumb!, fit: BoxFit.contain);
                      }
                      return const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          key: Key('run-photo-loading'),
                          strokeWidth: 2,
                          color: Colors.white54,
                        ),
                      );
                    },
                    errorBuilder: (_, _, _) =>
                        const _PhotoProblem(text: "Couldn't load this photo."),
                  ),
          ),
        ),
      ),
    );
  }
}

class _PhotoProblem extends StatelessWidget {
  final String text;
  const _PhotoProblem({required this.text});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          PhosphorIconsRegular.imageBroken,
          color: Colors.white54,
          size: 40,
        ),
        const SizedBox(height: 8),
        Text(
          text,
          key: const Key('run-photo-problem'),
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
      ],
    );
  }
}

/// Reasons sheet for "Report photo". Pops the chosen [ReportReason].
class _ReportSheet extends StatelessWidget {
  const _ReportSheet();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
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
      ),
    );
  }
}
