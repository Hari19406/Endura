// lib/widgets/feed_media_carousel.dart
//
// The media strip on a friends-feed card when the run has photos
// (docs/activity_photos.md, Phase 3): swipe through the photos, cover first,
// with the route map as the last slide. Runs without photos keep the plain
// map, so this widget is only built when there's at least one photo.
//
// A photo tap calls [onPhotoTap] (full-screen viewer) when set; map-slide taps
// fall through to the card (which opens the activity). Double-tap on a photo
// calls [onDoubleTap]; horizontal drags page the carousel.

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/run_photo.dart';
import '../services/run_photo_service.dart';
import '../theme/app_colors.dart';
import 'run_photos_section.dart' show cloudPhotoImage;

class FeedMediaCarousel extends StatefulWidget {
  final List<RunPhoto> photos;

  /// The route map, shown as the final slide. Null = no usable route.
  final Widget? mapSlide;
  final double height;
  final RunPhotoService? service;

  /// Tap on photo [index] (e.g. open it full-screen). Null = taps fall
  /// through to the card. The map slide always falls through.
  final ValueChanged<int>? onPhotoTap;

  /// Double-tap on a photo slide (e.g. react to the run).
  final VoidCallback? onDoubleTap;

  const FeedMediaCarousel({
    super.key,
    required this.photos,
    this.mapSlide,
    this.height = 220,
    this.service,
    this.onPhotoTap,
    this.onDoubleTap,
  });

  @override
  State<FeedMediaCarousel> createState() => _FeedMediaCarouselState();
}

class _FeedMediaCarouselState extends State<FeedMediaCarousel> {
  late final RunPhotoService _service =
      widget.service ?? RunPhotoService.instance;
  final PageController _pages = PageController();
  int _index = 0;
  Map<String, String> _urls = const {};
  int _signSeq = 0;

  int get _count => widget.photos.length + (widget.mapSlide == null ? 0 : 1);

  @override
  void initState() {
    super.initState();
    _sign();
  }

  @override
  void didUpdateWidget(FeedMediaCarousel old) {
    super.didUpdateWidget(old);
    if (old.photos != widget.photos) _sign();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// Signed URLs for every rendition (already signed in one batch with the
  /// feed page, so this is normally a memo hit). Re-run on every page change:
  /// links expire after an hour and a card can stay on screen longer, and a
  /// failed signing gets another try.
  Future<void> _sign() async {
    final seq = ++_signSeq;
    final paths = [
      for (final p in widget.photos) ...[?p.storagePath, ?p.thumbPath],
    ];
    final urls = await _service.signedUrls(paths);
    if (!mounted || seq != _signSeq) return;
    if (!mapEquals(urls, _urls)) setState(() => _urls = urls);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final total = _count;
    return SizedBox(
      key: const Key('feed-card-media'),
      height: widget.height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          children: [
            PageView.builder(
              controller: _pages,
              itemCount: total,
              onPageChanged: (i) {
                setState(() => _index = i);
                _sign();
              },
              itemBuilder: (context, i) {
                final isMap = i >= widget.photos.length;
                final slide = isMap
                    ? widget.mapSlide!
                    : _PhotoSlide(
                        photo: widget.photos[i],
                        urls: _urls,
                        label: 'Run photo ${i + 1} of ${widget.photos.length}',
                      );
                // The map slide keeps a plain tap-through to the card: a
                // double-tap handler there would delay every single tap.
                if (isMap ||
                    (widget.onPhotoTap == null && widget.onDoubleTap == null)) {
                  return slide;
                }
                return Semantics(
                  button: true,
                  child: GestureDetector(
                    key: Key('feed-card-photo-$i'),
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onPhotoTap == null
                        ? null
                        : () => widget.onPhotoTap!(i),
                    onDoubleTap: widget.onDoubleTap,
                    child: slide,
                  ),
                );
              },
            ),
            if (total > 1) ...[
              Positioned(
                top: 8,
                right: 8,
                child: Container(
                  key: const Key('feed-card-media-counter'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: c.scrim.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${_index + 1} / $total',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 8,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < total; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == _index ? 16 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == _index
                              ? c.chartAccent
                              : Colors.white.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PhotoSlide extends StatelessWidget {
  final RunPhoto photo;
  final Map<String, String> urls;
  final String label;

  const _PhotoSlide({
    required this.photo,
    required this.urls,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final width =
        (MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context))
            .round();
    final displayUrl = photo.storagePath == null
        ? null
        : urls[photo.storagePath];
    final thumbUrl = photo.thumbPath == null ? null : urls[photo.thumbPath];
    final thumb = thumbUrl == null
        ? null
        : cloudPhotoImage(thumbUrl, photo.thumbPath!);
    final placeholder = ColoredBox(
      color: c.surfaceAlt,
      child: Center(
        child: Icon(PhosphorIconsRegular.image, color: c.textFaint, size: 28),
      ),
    );

    return Semantics(
      image: true,
      label: label,
      child: displayUrl == null
          ? (thumb == null
                ? placeholder
                : Image(image: thumb, fit: BoxFit.cover))
          : Image(
              image: ResizeImage.resizeIfNeeded(
                width,
                null,
                cloudPhotoImage(displayUrl, photo.storagePath!),
              ),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              // The small thumbnail stands in while the full photo loads.
              frameBuilder: (context, child, frame, sync) {
                if (frame != null || sync) return child;
                return thumb == null
                    ? placeholder
                    : Image(image: thumb, fit: BoxFit.cover);
              },
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}
