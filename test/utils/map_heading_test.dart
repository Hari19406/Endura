import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:run_app/utils/map_heading.dart';

void main() {
  group('angle helpers', () {
    test('wrapDegrees keeps the shortest signed arc', () {
      expect(wrapDegrees(350), closeTo(-10, 1e-9));
      expect(wrapDegrees(-190), closeTo(170, 1e-9));
      expect(wrapDegrees(10), closeTo(10, 1e-9));
    });

    test('normalizeDegrees lands in 0..360', () {
      expect(normalizeDegrees(-10), closeTo(350, 1e-9));
      expect(normalizeDegrees(370), closeTo(10, 1e-9));
    });

    test('cardinalLabel names the eight directions', () {
      expect(cardinalLabel(0), 'N');
      expect(cardinalLabel(44), 'NE');
      expect(cardinalLabel(90), 'E');
      expect(cardinalLabel(181), 'S');
      expect(cardinalLabel(271), 'W');
      expect(cardinalLabel(359), 'N');
    });

    test('smoothstep01 is 0 at 0, 1 at 1 and clamps', () {
      expect(smoothstep01(0), 0);
      expect(smoothstep01(1), 1);
      expect(smoothstep01(0.5), closeTo(0.5, 1e-9));
      expect(smoothstep01(-1), 0);
      expect(smoothstep01(2), 1);
    });
  });

  group('geometry', () {
    test('offsetLatLng moves north and east', () {
      const p = LatLng(51.5, 0);
      final north = offsetLatLng(p, 0, 111.32);
      expect(north.latitude, closeTo(51.5 + 0.001, 1e-6));
      expect(north.longitude, closeTo(0, 1e-9));
      final east = offsetLatLng(p, 90, 100);
      expect(east.latitude, closeTo(51.5, 1e-9));
      expect(east.longitude, greaterThan(0));
    });

    test('deadReckon matches offsetLatLng for the same displacement', () {
      const p = LatLng(10, 20);
      final a = deadReckon(p, eastMps: 3, northMps: 4, seconds: 2);
      final b = offsetLatLng(p, 36.8698976, 10);
      expect(a.latitude, closeTo(b.latitude, 1e-6));
      expect(a.longitude, closeTo(b.longitude, 1e-6));
    });

    test('metersPerPixel halves per zoom level', () {
      final z17 = metersPerPixel(0, 17);
      final z18 = metersPerPixel(0, 18);
      expect(z17 / z18, closeTo(2, 1e-9));
    });
  });

  group('HeadingSmoother', () {
    test('is null until it has a source', () {
      final s = HeadingSmoother();
      expect(s.update(0.016), isNull);
    });

    test('first compass reading is shown immediately', () {
      final s = HeadingSmoother()..addCompass(123, 0.02);
      expect(s.update(0.016), closeTo(123, 1e-6));
    });

    test('turns the short way across north', () {
      final s = HeadingSmoother()..addCompass(350, 0.02);
      s.update(0.016);
      // Compass swings to 10 degrees: the shown heading must pass through 0,
      // never sweep back through 180.
      for (var i = 0; i < 40; i++) {
        s.addCompass(10, 0.016);
        final h = s.update(0.016)!;
        expect(h > 90 && h < 270, isFalse, reason: 'swept the long way: $h');
      }
      expect(wrapDegrees(s.display! - 10).abs(), lessThan(3));
    });

    test('ignores noise inside the deadband', () {
      final s = HeadingSmoother()..addCompass(90, 0.02);
      s.update(0.016);
      s.addCompass(90.8, 1.0);
      final before = s.display!;
      s.update(0.016);
      expect(s.display, before);
    });

    test('never exceeds the rate cap', () {
      final s = HeadingSmoother(maxRateDegPerSec: 100)..addCompass(0, 0.02);
      s.update(0.016);
      s.addCompass(180, 5);
      final before = s.display!;
      s.update(0.1);
      expect(
        wrapDegrees(s.display! - before).abs(),
        lessThanOrEqualTo(10.0001),
      );
    });

    test('eases by time, not by frame count', () {
      HeadingSmoother run(double dt) {
        final s = HeadingSmoother()..addCompass(0, 0.02);
        s.update(dt);
        s.addCompass(90, 5);
        for (var t = 0.0; t < 0.5; t += dt) {
          s.update(dt);
        }
        return s;
      }

      final fast = run(1 / 120).display!;
      final slow = run(1 / 30).display!;
      expect((fast - slow).abs(), lessThan(8));
    });

    test('learns a constant compass offset from GPS course while running', () {
      final s = HeadingSmoother()..addCompass(100, 0.02);
      // Phone worn so the compass reads 30 degrees low; course says 130.
      for (var i = 0; i < 40; i++) {
        s.addCompass(100, 0.05);
        s.addGpsCourse(130, 3.0, 1.0);
        s.update(0.05);
      }
      for (var i = 0; i < 100; i++) {
        s.update(0.016);
      }
      expect(wrapDegrees(s.display! - 130).abs(), lessThan(4));
    });

    test('does not learn bias at walking pace', () {
      final s = HeadingSmoother()..addCompass(100, 0.02);
      for (var i = 0; i < 20; i++) {
        s.addGpsCourse(160, 1.0, 1.0);
      }
      for (var i = 0; i < 50; i++) {
        s.update(0.016);
      }
      expect(wrapDegrees(s.display! - 100).abs(), lessThan(2));
    });

    test('falls back to GPS course when there is no compass', () {
      final s = HeadingSmoother();
      s.addGpsCourse(45, 3.0, 1.0);
      expect(s.update(0.016), closeTo(45, 1e-6));
      // Too slow to trust: holds the last heading.
      s.addGpsCourse(200, 0.3, 1.0);
      s.update(0.016);
      expect(s.display, closeTo(45, 1e-6));
    });
  });

  group('resolveMapRotation', () {
    test('passes the target through while following', () {
      final r = resolveMapRotation(
        target: -40,
        last: -35,
        panned: false,
        easingBack: false,
        dtSeconds: 0.016,
      );
      expect(r.rotation, -40);
      expect(r.easingBack, isFalse);
    });

    test('freezes while the runner has panned away', () {
      final r = resolveMapRotation(
        target: 120,
        last: -35,
        panned: true,
        easingBack: false,
        dtSeconds: 0.016,
      );
      expect(r.rotation, -35);
    });

    test('eases back after follow resumes, then settles on the target', () {
      var last = -35.0;
      var easing = true;
      var steps = 0;
      while (easing && steps < 600) {
        final r = resolveMapRotation(
          target: 60,
          last: last,
          panned: false,
          easingBack: true,
          dtSeconds: 1 / 60,
        );
        // Moves toward the target the short way each frame, never past it.
        expect(
          wrapDegrees(60 - r.rotation).abs(),
          lessThanOrEqualTo(wrapDegrees(60 - last).abs() + 1e-9),
        );
        last = r.rotation;
        easing = r.easingBack;
        steps++;
      }
      expect(easing, isFalse);
      expect(last, 60);
      expect(steps, greaterThan(5));
      expect(steps, lessThan(120));
    });

    test('uses the target straight away on the very first frame', () {
      final r = resolveMapRotation(
        target: 15,
        last: null,
        panned: true,
        easingBack: false,
        dtSeconds: 0.016,
      );
      expect(r.rotation, 15);
    });
  });
}
