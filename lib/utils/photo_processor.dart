// lib/utils/photo_processor.dart
//
// Turns a picked gallery photo into the two JPEGs a run photo is stored as
// (docs/activity_photos.md §3): a display rendition (<= 1600 px long edge) and
// a thumbnail (<= 480 px). Pure Dart (`package:image`, like AvatarCompressor),
// run off the UI thread via [PhotoProcessor.processInBackground].
//
// PRIVACY: all metadata is dropped. `package:image` keeps decoded EXIF on the
// image and its JPEG encoder writes it back out — GPS position included — so
// orientation is baked into the pixels first and the EXIF is then cleared.

import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

class ProcessedPhoto {
  final Uint8List display;
  final Uint8List thumb;

  /// Pixel size of [display].
  final int width;
  final int height;

  const ProcessedPhoto({
    required this.display,
    required this.thumb,
    required this.width,
    required this.height,
  });
}

class PhotoProcessor {
  static const int displayMaxEdge = 1600;
  static const int thumbMaxEdge = 480;
  static const int displayTargetBytes = 400 * 1024;
  static const int thumbTargetBytes = 60 * 1024;

  /// Both renditions of [raw], or null if it can't be decoded (e.g. HEIC that
  /// wasn't converted by the picker).
  static ProcessedPhoto? process(Uint8List raw) {
    img.Image? decoded;
    try {
      decoded = img.decodeImage(raw); // throws on some malformed input
    } catch (_) {
      return null;
    }
    if (decoded == null) return null;

    final upright = img.bakeOrientation(decoded);
    final display = _strip(_fit(upright, displayMaxEdge));
    final thumb = _strip(_fit(display, thumbMaxEdge));

    return ProcessedPhoto(
      display: _encode(display, displayTargetBytes, const [82, 76, 70, 62]),
      thumb: _encode(thumb, thumbTargetBytes, const [78, 70, 62, 54]),
      width: display.width,
      height: display.height,
    );
  }

  /// [process] on a background isolate, so a multi-photo pick never janks.
  static Future<ProcessedPhoto?> processInBackground(Uint8List raw) =>
      Isolate.run(() => process(raw));

  /// [src] scaled down so its long edge is at most [maxEdge] (never up).
  static img.Image _fit(img.Image src, int maxEdge) {
    final long = src.width >= src.height ? src.width : src.height;
    if (long <= maxEdge) return src;
    return src.width >= src.height
        ? img.copyResize(
            src,
            width: maxEdge,
            interpolation: img.Interpolation.average,
          )
        : img.copyResize(
            src,
            height: maxEdge,
            interpolation: img.Interpolation.average,
          );
  }

  /// Removes every piece of metadata from [image] in place (EXIF incl. GPS,
  /// ICC, text). Safe: every image here is our own copy (bakeOrientation and
  /// copyResize return new images).
  static img.Image _strip(img.Image image) {
    image.exif = img.ExifData();
    image.iccProfile = null;
    image.textData = null;
    return image;
  }

  /// JPEG of [image], stepping quality down until it fits [targetBytes]
  /// (the last quality is used regardless).
  static Uint8List _encode(img.Image image, int targetBytes, List<int> qs) {
    late Uint8List bytes;
    for (final q in qs) {
      bytes = img.encodeJpg(image, quality: q);
      if (bytes.length <= targetBytes) break;
    }
    return bytes;
  }
}
