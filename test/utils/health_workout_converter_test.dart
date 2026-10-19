import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/run_source.dart';
import 'package:run_app/services/health_bridge_service.dart';
import 'package:run_app/services/health_import_service.dart';
import 'package:run_app/utils/health_workout_converter.dart';

/// A straight northbound route at a steady [secPerKm], one fix per second.
List<HealthRoutePoint> _route(
  DateTime start, {
  required double km,
  required int secPerKm,
  double altitude = 10,
}) {
  // 1 degree of latitude ≈ 111,195 m on the haversine sphere used.
  const mPerDegLat = 6371000 * 3.141592653589793 / 180;
  final totalSeconds = (km * secPerKm).round();
  final speed = 1000 / secPerKm;
  return [
    for (var s = 0; s <= totalSeconds; s++)
      HealthRoutePoint(
        start.add(Duration(seconds: s)),
        12.0 + (s * speed) / mPerDegLat,
        77.0,
        altitude,
      ),
  ];
}

HealthRunWorkout _workout(
  DateTime start,
  Duration length, {
  String id = 'w1',
  double? distanceM,
  int? steps,
  String source = 'com.garmin.android.apps.connectmobile',
  bool manual = false,
}) => HealthRunWorkout(
  id: id,
  start: start,
  end: start.add(length),
  sourceName: source,
  distanceM: distanceM,
  steps: steps,
  manualEntry: manual,
);

void main() {
  final start = DateTime(2026, 10, 18, 6, 30);

  group('HealthWorkoutConverter.toRunRecord', () {
    test('a 5 km watch run becomes a full Endura run', () {
      final w = _workout(
        start,
        const Duration(seconds: 1500),
        distanceM: 5000,
        steps: 4250,
      );
      final run = HealthWorkoutConverter.toRunRecord(
        workout: w,
        route: HealthRoute(
          status: 'data',
          points: _route(start, km: 5, secPerKm: 300),
          distanceM: 5000,
        ),
        heartRate: [
          for (var s = 0; s <= 1500; s += 5)
            HealthHrSample(start.add(Duration(seconds: s)), 150),
        ],
        source: RunSource.healthConnect,
        sourceApp: 'Garmin Connect',
      )!;

      expect(run.distanceKm, closeTo(5, 1e-9));
      expect(run.durationSeconds, 1500);
      expect(run.averagePace, '5:00');
      expect(run.date, w.end);
      expect(run.avgHeartRate, 150);
      expect(run.peakHeartRate, 150);
      expect(run.avgCadence, 170);
      expect(run.source, RunSource.healthConnect);
      expect(run.sourceApp, 'Garmin Connect');
      expect(run.externalId, 'w1');
      expect(run.routePolyline, isNotEmpty);

      // Five full-km splits of ~300 s each.
      expect(run.splits, hasLength(5));
      for (final s in run.splits) {
        expect(s['seconds'] as int, inInclusiveRange(299, 301));
      }

      // Live-recorder sample shape, every ~15 s.
      expect(run.trackSamples.length, inInclusiveRange(95, 105));
      final mid = run.trackSamples[50];
      expect(mid.keys, containsAll(['t', 'd', 'alt', 'pace', 'hr']));
      expect(mid['pace'] as double, closeTo(300, 3));
      expect(mid['hr'], 150);
    });

    test('route is stretched onto the watch-reported distance', () {
      final run = HealthWorkoutConverter.toRunRecord(
        workout: _workout(start, const Duration(seconds: 1500)),
        route: HealthRoute(
          status: 'data',
          points: _route(start, km: 5, secPerKm: 300),
          distanceM: 5200, // footpod says a bit further than GPS
        ),
        heartRate: const [],
        source: RunSource.healthConnect,
        sourceApp: 'Garmin Connect',
      )!;
      expect(run.distanceKm, closeTo(5.2, 1e-9));
      expect(run.trackSamples.last['d'] as double, closeTo(5200, 1));
      expect(run.splits, hasLength(5));
    });

    test('no route: summary only, never invented splits or samples', () {
      final run = HealthWorkoutConverter.toRunRecord(
        workout: _workout(start, const Duration(minutes: 30), distanceM: 6000),
        route: HealthRoute.unavailable,
        heartRate: [HealthHrSample(start.add(const Duration(minutes: 5)), 140)],
        source: RunSource.appleHealth,
        sourceApp: 'Apple Watch',
      )!;
      expect(run.distanceKm, 6);
      expect(run.averagePace, '5:00');
      expect(run.routePolyline, isEmpty);
      expect(run.splits, isEmpty);
      expect(run.trackSamples, isEmpty);
      expect(run.avgHeartRate, 140);
      expect(run.elevationGain, 0);
    });

    test('too short or distance-less workouts are not imported', () {
      expect(
        HealthWorkoutConverter.toRunRecord(
          workout: _workout(start, const Duration(seconds: 30), distanceM: 200),
          route: HealthRoute.unavailable,
          heartRate: const [],
          source: RunSource.healthConnect,
          sourceApp: 'x',
        ),
        isNull,
      );
      expect(
        HealthWorkoutConverter.toRunRecord(
          workout: _workout(start, const Duration(minutes: 20)),
          route: HealthRoute.unavailable,
          heartRate: const [],
          source: RunSource.healthConnect,
          sourceApp: 'x',
        ),
        isNull,
      );
    });

    test('GPS spikes are dropped from the route', () {
      final points = _route(start, km: 1, secPerKm: 300);
      final spiked = [...points]
        ..insert(
          100,
          HealthRoutePoint(
            start.add(const Duration(milliseconds: 100500)),
            13.0, // ~110 km north, in half a second
            77.0,
          ),
        );
      final clean = HealthWorkoutConverter.cleanRoute(
        spiked,
        start,
        start.add(const Duration(seconds: 300)),
      );
      expect(clean.length, points.length);
    });

    test('implausible step counts give no cadence', () {
      expect(HealthWorkoutConverter.averageCadence(100, 1800), isNull);
      expect(HealthWorkoutConverter.averageCadence(null, 1800), isNull);
      expect(HealthWorkoutConverter.averageCadence(5100, 1800), 170);
    });
  });

  group('HealthImportService.filterPending', () {
    final a = _workout(start, const Duration(minutes: 30), id: 'a');
    final b = _workout(
      start.add(const Duration(days: 1)),
      const Duration(minutes: 30),
      id: 'b',
    );

    test('drops imported, skipped, manual and Endura-written workouts', () {
      final manual = _workout(
        start.add(const Duration(days: 2)),
        const Duration(minutes: 20),
        id: 'm',
        manual: true,
      );
      final ours = _workout(
        start.add(const Duration(days: 3)),
        const Duration(minutes: 20),
        id: 'e',
        source: 'com.hari.endura',
      );
      final c = _workout(
        start.add(const Duration(days: 4)),
        const Duration(minutes: 20),
        id: 'c',
      );
      final pending = HealthImportService.filterPending(
        [a, b, manual, ours, c],
        importedIds: {'a'},
        skippedIds: {'b'},
        existingRuns: const [],
      );
      expect(pending.map((w) => w.id), ['c']);
    });

    test('drops a watch run the athlete also recorded live in Endura', () {
      final live = (
        start.add(const Duration(minutes: 2)),
        start.add(const Duration(minutes: 31)),
      );
      final pending = HealthImportService.filterPending(
        [a, b],
        importedIds: const {},
        skippedIds: const {},
        existingRuns: [live],
      );
      expect(pending.map((w) => w.id), ['b']);
    });

    test('Android package names map to readable app names', () {
      expect(
        HealthImportService.friendlySourceName(
          'com.garmin.android.apps.connectmobile',
        ),
        'Garmin Connect',
      );
      expect(
        HealthImportService.friendlySourceName('Apple Watch'),
        'Apple Watch',
      );
    });
  });
}
