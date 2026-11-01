import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/run_source.dart';
import 'package:run_app/services/health_bridge_service.dart';
import 'package:run_app/services/health_import_service.dart';
import 'package:run_app/utils/database_service.dart';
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

  group('HealthImportService.classify', () {
    final a = _workout(start, const Duration(minutes: 30), id: 'a');
    final b = _workout(
      start.add(const Duration(days: 1)),
      const Duration(minutes: 30),
      id: 'b',
    );
    RunRecord saved(String id, {String polyline = 'abc', int? hr = 150}) =>
        RunRecord(
          id: 7,
          distanceKm: 5,
          averagePace: '6:00',
          durationSeconds: 1800,
          date: start.add(const Duration(minutes: 30)),
          routePolyline: polyline,
          avgHeartRate: hr,
          externalId: id,
        );
    WatchRunState stateOf(List<WatchRunEntry> e, String id) =>
        e.firstWhere((x) => x.workout.id == id).state;

    test('gives every workout its real state; drops Endura-written ones', () {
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
      final failed = _workout(
        start.add(const Duration(days: 4)),
        const Duration(minutes: 20),
        id: 'f',
      );
      final removed = _workout(
        start.add(const Duration(days: 5)),
        const Duration(minutes: 20),
        id: 'r',
      );
      final c = _workout(
        start.add(const Duration(days: 6)),
        const Duration(minutes: 20),
        id: 'c',
      );
      final at = DateTime(2026, 10, 30);
      final entries = HealthImportService.classify(
        [a, b, manual, ours, failed, removed, c],
        importedRuns: {'a': saved('a')},
        skippedIds: {'b'},
        log: {
          'f': ImportLogEntry(imported: false, reason: 'No distance', at: at),
          'r': ImportLogEntry(imported: true, at: at),
        },
        existingRuns: const [],
      );
      expect(entries.map((e) => e.workout.id), ['c', 'r', 'f', 'm', 'b', 'a']);
      expect(stateOf(entries, 'a'), WatchRunState.imported);
      expect(stateOf(entries, 'b'), WatchRunState.skipped);
      expect(stateOf(entries, 'm'), WatchRunState.manualEntry);
      expect(
        entries.firstWhere((e) => e.workout.id == 'm').reason,
        startsWith('Typed in by hand in Garmin Connect'),
      );
      expect(stateOf(entries, 'f'), WatchRunState.failed);
      expect(
        entries.firstWhere((e) => e.workout.id == 'f').reason,
        'No distance',
      );
      expect(stateOf(entries, 'r'), WatchRunState.removed);
      expect(stateOf(entries, 'c'), WatchRunState.ready);
    });

    test('a watch run also recorded live in Endura is not offered', () {
      final live = (
        start.add(const Duration(minutes: 2)),
        start.add(const Duration(minutes: 31)),
      );
      final entries = HealthImportService.classify(
        [a, b],
        importedRuns: const {},
        skippedIds: const {},
        log: const {},
        existingRuns: [live],
      );
      expect(stateOf(entries, 'a'), WatchRunState.alreadyInEndura);
      expect(stateOf(entries, 'b'), WatchRunState.ready);
    });

    test('imports from before the log still say what they lack', () {
      final entries = HealthImportService.classify(
        [a],
        importedRuns: {'a': saved('a', polyline: '', hr: null)},
        skippedIds: const {},
        log: const {},
        existingRuns: const [],
      );
      expect(entries.single.warnings, ['No map', 'No heart rate recorded']);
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

  group('HealthImportService import reasons', () {
    final noAccess = HealthAccessStatus.fromAndroid({
      'sdk': 'available',
      'granted': ['android.permission.health.READ_EXERCISE'],
    });
    final allAccess = HealthAccessStatus.fromAndroid({
      'sdk': 'available',
      'granted': [for (final a in HealthReadAccess.values) a.androidPermission],
    });

    test('rejections name the real cause', () {
      final short = _workout(start, const Duration(seconds: 40));
      final noDist = _workout(start, const Duration(minutes: 20));
      final tiny = _workout(start, const Duration(minutes: 20), distanceM: 50);
      const none = HealthRoute(status: 'none');
      expect(
        HealthImportService.rejectReason(short, none, allAccess),
        'Shorter than a minute',
      );
      expect(
        HealthImportService.rejectReason(noDist, none, noAccess),
        'No distance: Distance access is off',
      );
      expect(
        HealthImportService.rejectReason(noDist, none, allAccess),
        'No distance recorded for this run',
      );
      expect(
        HealthImportService.rejectReason(tiny, none, allAccess),
        'Shorter than 80 m',
      );
    });

    test('verified imports list missing map and heart rate', () {
      final run = RunRecord(
        distanceKm: 5,
        averagePace: '6:00',
        durationSeconds: 1800,
        date: start,
        routePolyline: '',
      );
      expect(
        HealthImportService.importWarnings(
          run,
          const HealthRoute(status: 'consent_required'),
          noAccess,
        ),
        [
          'No map: route access not allowed',
          'No heart rate: Heart rate access is off',
        ],
      );
    });

    test('access status reads granted permissions and platform state', () {
      expect(noAccess.canImport, isTrue);
      expect(noAccess.missing, isNot(contains(HealthReadAccess.exercise)));
      expect(noAccess.missing, contains(HealthReadAccess.heartRate));
      final off = HealthAccessStatus.fromAndroid({
        'sdk': 'available',
        'granted': <String>[],
      });
      expect(off.canImport, isFalse);
      final missing = HealthAccessStatus.fromAndroid({
        'sdk': 'unavailable',
        'granted': <String>[],
      });
      expect(missing.platform, HealthPlatformState.notInstalled);
      expect(missing.canImport, isFalse);
    });
  });
}
