/// Run photos are resized to a display + thumb JPEG with ALL metadata gone —
/// above all the GPS position a phone camera writes into EXIF.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:run_app/utils/photo_processor.dart';

/// A [w]×[h] camera-style JPEG with GPS + orientation EXIF.
Uint8List _cameraJpeg(int w, int h, {int orientation = 1}) {
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y += 7) {
    for (var x = 0; x < w; x += 7) {
      image.setPixelRgb(x, y, x % 255, y % 255, (x + y) % 255);
    }
  }
  image.exif.gpsIfd.setGpsLocation(latitude: 12.9716, longitude: 77.5946);
  image.exif.imageIfd.orientation = orientation;
  image.exif.imageIfd['Make'] = 'TestPhone';
  return img.encodeJpg(image, quality: 95);
}

void main() {
  test('the fixture really carries GPS EXIF (guards the test itself)', () {
    final decoded = img.decodeJpg(_cameraJpeg(64, 48))!;
    expect(decoded.exif.gpsIfd.gpsLatitude, closeTo(12.97, 0.01));
  });

  test('strips GPS and every other EXIF field from both renditions', () {
    final out = PhotoProcessor.process(_cameraJpeg(2400, 1600))!;
    for (final bytes in [out.display, out.thumb]) {
      final decoded = img.decodeJpg(bytes)!;
      expect(decoded.exif.gpsIfd.isEmpty, isTrue);
      expect(decoded.exif.isEmpty, isTrue);
    }
  });

  test('display ≤ 1600 px and thumb ≤ 480 px on the long edge', () {
    final out = PhotoProcessor.process(_cameraJpeg(2400, 1600))!;
    final display = img.decodeJpg(out.display)!;
    final thumb = img.decodeJpg(out.thumb)!;
    expect(display.width, 1600);
    expect(display.height, closeTo(1067, 1));
    expect((out.width, out.height), (display.width, display.height));
    expect(thumb.width, 480);
    expect(
      out.display.length,
      lessThanOrEqualTo(PhotoProcessor.displayTargetBytes),
    );
    expect(
      out.thumb.length,
      lessThanOrEqualTo(PhotoProcessor.thumbTargetBytes),
    );
  });

  test('bakes EXIF orientation into the pixels before stripping it', () {
    // Orientation 6 = rotate 90° — a landscape-stored portrait shot.
    final out = PhotoProcessor.process(
      _cameraJpeg(2400, 1600, orientation: 6),
    )!;
    final display = img.decodeJpg(out.display)!;
    expect(display.height, 1600, reason: 'now portrait');
    expect(display.width, closeTo(1067, 1));
    expect(display.exif.imageIfd.hasOrientation, isFalse);
  });

  test('never upscales a small photo', () {
    final out = PhotoProcessor.process(_cameraJpeg(300, 200))!;
    expect((out.width, out.height), (300, 200));
  });

  test('undecodable bytes → null', () {
    expect(PhotoProcessor.process(Uint8List.fromList([1, 2, 3, 4])), isNull);
  });
}
