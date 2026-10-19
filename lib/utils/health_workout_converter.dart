// lib/utils/health_workout_converter.dart

import 'dart:math' as math;

import '../services/health_bridge_service.dart';
import 'database_service.dart';
import 'elevation_gain.dart';
import 'gap_calculator.dart';
import 'hr_analytics.dart';
import 'run_title.dart';

/// Turns a watch workout read from Health Connect / HealthKit into the same
/// [RunRecord] shape Endura's live recorder saves, so imported runs get the
/// same map, splits, charts, best efforts and HR zones.
///
/// Real data or nothing: without a GPS route there are no splits or track
/// samples (never distance interpolated from time), and cadence is only the
/// session average from the watch's own step count.
abstract final class HealthWorkoutConverter {
  /// Shortest run worth importing — same floor the live recorder saves at.
  static const double minDistanceM = 80;
  static const int minDurationSeconds = 60;

  /// Track sample cadence, matching the live recorder (every ~15 s or 150 m).
  static const double sampleEverySeconds = 15;
  static const double sampleEveryMeters = 150;

  /// Fixes implying a faster speed than this are GPS spikes, dropped.
  static const double maxPlausibleSpeedMps = 12;

  /// The run, or null when the workout is too short or has no distance.
  static RunRecord? toRunRecord({
    required HealthRunWorkout workout,
    required HealthRoute route,
    required List<HealthHrSample> heartRate,
    required String source,
    required String sourceApp,
    String? shoeId,
  }) {
    final durationSeconds = workout.end.difference(workout.start).inSeconds;
    if (durationSeconds < minDurationSeconds) return null;

    final points = cleanRoute(route.points, workout.start, workout.end);
    final cumulative = cumulativeMeters(points);
    final routeM = cumulative.isEmpty ? 0.0 : cumulative.last;

    final reportedM = route.distanceM ?? workout.distanceM;
    final distanceM = (reportedM != null && reportedM > 0)
        ? reportedM
        : (routeM > 0 ? routeM : null);
    if (distanceM == null || distanceM < minDistanceM) return null;

    // Stretch the GPS track onto the watch's reported distance (footpod /
    // calibrated stride usually beats raw GPS), unless they disagree so much
    // that one of them is clearly wrong — then keep the track as recorded.
    final ratio = routeM > 0 ? distanceM / routeM : 1.0;
    final scale = (ratio >= 0.8 && ratio <= 1.25) ? ratio : 1.0;
    final scaled = [for (final d in cumulative) d * scale];

    final hrInWindow = [
      for (final s in heartRate)
        if (!s.time.isBefore(workout.start) && !s.time.isAfter(workout.end)) s,
    ]..sort((a, b) => a.time.compareTo(b.time));

    final trackSamples = buildTrackSamples(
      points: points,
      cumulativeM: scaled,
      start: workout.start,
      heartRate: hrInWindow,
    );
    final splits = buildSplits(
      points: points,
      cumulativeM: scaled,
      start: workout.start,
    );

    final hr = HrAnalytics.summary([
      for (final s in hrInWindow) HrPoint(bpm: s.bpm),
    ]);

    final km = distanceM / 1000;
    final gapSecPerKm = GapCalculator.averageGapSecPerKm(trackSamples);

    return RunRecord(
      distanceKm: km,
      averagePace: formatPace(durationSeconds / km),
      durationSeconds: durationSeconds,
      // Live runs are dated at their end; match it.
      date: workout.end,
      routePolyline: encodeRouteToPolyline([
        for (final p in points) {'lat': p.lat, 'lng': p.lng},
      ]),
      workoutType: 'easy',
      elevationGain: ElevationGain.fromTrackSamples(trackSamples) ?? 0,
      splits: splits,
      avgHeartRate: hr?.avg,
      peakHeartRate: hr?.peak,
      avgCadence: averageCadence(workout.steps, durationSeconds),
      gapAveragePace: gapSecPerKm != null ? formatPace(gapSecPerKm) : null,
      trackSamples: trackSamples,
      title: RunTitle.resolve(startedAt: workout.start, isFreeRun: true),
      shoeId: shoeId,
      source: source,
      sourceApp: sourceApp,
      externalId: workout.id,
    );
  }

  /// In-window fixes in time order, without duplicate timestamps or spikes.
  static List<HealthRoutePoint> cleanRoute(
    List<HealthRoutePoint> raw,
    DateTime start,
    DateTime end,
  ) {
    final from = start.subtract(const Duration(seconds: 30));
    final to = end.add(const Duration(seconds: 30));
    final sorted = [
      for (final p in raw)
        if (!p.time.isBefore(from) && !p.time.isAfter(to)) p,
    ]..sort((a, b) => a.time.compareTo(b.time));

    final kept = <HealthRoutePoint>[];
    for (final p in sorted) {
      if (kept.isEmpty) {
        kept.add(p);
        continue;
      }
      final prev = kept.last;
      final dt = p.time.difference(prev.time).inMilliseconds / 1000;
      if (dt <= 0) continue;
      if (haversineMeters(prev, p) / dt > maxPlausibleSpeedMps) continue;
      kept.add(p);
    }
    return kept;
  }

  /// Running distance (m) at each point; empty for an empty route.
  static List<double> cumulativeMeters(List<HealthRoutePoint> points) {
    final out = <double>[];
    var total = 0.0;
    for (var i = 0; i < points.length; i++) {
      if (i > 0) total += haversineMeters(points[i - 1], points[i]);
      out.add(total);
    }
    return out;
  }

  /// `{t, d, alt?, pace?, hr?}` samples in the live recorder's format.
  static List<Map<String, dynamic>> buildTrackSamples({
    required List<HealthRoutePoint> points,
    required List<double> cumulativeM,
    required DateTime start,
    required List<HealthHrSample> heartRate,
  }) {
    if (points.length < 2) return [];
    final samples = <Map<String, dynamic>>[];
    double? lastT;
    double? lastD;
    var windowStart = 0;
    for (var i = 0; i < points.length; i++) {
      final t = _secondsSince(start, points[i].time);
      final d = cumulativeM[i];
      final isLast = i == points.length - 1;
      if (lastT != null &&
          !isLast &&
          t - lastT < sampleEverySeconds &&
          d - lastD! < sampleEveryMeters) {
        continue;
      }

      // Pace over the trailing ~30 s, like the live smoothed pace.
      while (windowStart < i &&
          _secondsSince(start, points[windowStart].time) < t - 30) {
        windowStart++;
      }
      double? pace;
      final dd = d - cumulativeM[windowStart];
      final dt = t - _secondsSince(start, points[windowStart].time);
      if (dd >= 20 && dt > 0) pace = dt / dd * 1000;

      samples.add({
        't': t,
        'd': d,
        if (points[i].altitudeM != null) 'alt': points[i].altitudeM,
        'pace': pace,
        'hr': nearestBpm(heartRate, points[i].time),
        'cad': null,
      });
      lastT = t;
      lastD = d;
    }
    return samples;
  }

  /// Per-km `{km, seconds}` splits (duration of each full km), interpolated
  /// between the fixes either side of each km crossing.
  static List<Map<String, dynamic>> buildSplits({
    required List<HealthRoutePoint> points,
    required List<double> cumulativeM,
    required DateTime start,
  }) {
    if (points.length < 2) return [];
    final splits = <Map<String, dynamic>>[];
    var nextKm = 1;
    var prevCrossing = 0.0;
    for (var i = 1; i < points.length; i++) {
      while (cumulativeM[i] >= nextKm * 1000) {
        final d0 = cumulativeM[i - 1];
        final d1 = cumulativeM[i];
        final t0 = _secondsSince(start, points[i - 1].time);
        final t1 = _secondsSince(start, points[i].time);
        final f = d1 > d0 ? (nextKm * 1000 - d0) / (d1 - d0) : 1.0;
        final crossing = t0 + (t1 - t0) * f;
        final seconds = (crossing - prevCrossing).round();
        splits.add({'km': nextKm, 'seconds': math.max(seconds, 1)});
        prevCrossing = crossing;
        nextKm++;
      }
    }
    return splits;
  }

  /// The bpm of the reading closest to [at], if one is within 20 s.
  static int? nearestBpm(List<HealthHrSample> sorted, DateTime at) {
    if (sorted.isEmpty) return null;
    var lo = 0;
    var hi = sorted.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (sorted[mid].time.isBefore(at)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    HealthHrSample? best;
    var bestGap = 1 << 30;
    for (final i in [lo - 1, lo]) {
      if (i < 0 || i >= sorted.length) continue;
      final gap = sorted[i].time.difference(at).inSeconds.abs();
      if (gap < bestGap) {
        bestGap = gap;
        best = sorted[i];
      }
    }
    if (best == null || bestGap > 20) return null;
    return HrAnalytics.isValidBpm(best.bpm) ? best.bpm : null;
  }

  /// Session-average steps/min from the watch's own step count, or null when
  /// absent or not a running cadence.
  static int? averageCadence(int? steps, int durationSeconds) {
    if (steps == null || steps <= 0 || durationSeconds <= 0) return null;
    final spm = (steps / (durationSeconds / 60)).round();
    return (spm >= 100 && spm <= 240) ? spm : null;
  }

  static String formatPace(double secPerKm) {
    final rounded = secPerKm.round();
    return '${rounded ~/ 60}:${(rounded % 60).toString().padLeft(2, '0')}';
  }

  static double haversineMeters(HealthRoutePoint a, HealthRoutePoint b) {
    const r = 6371000.0;
    final dLat = _rad(b.lat - a.lat);
    final dLng = _rad(b.lng - a.lng);
    final h =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(_rad(a.lat)) *
            math.cos(_rad(b.lat)) *
            math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.min(1, math.sqrt(h)));
  }

  static double _rad(double deg) => deg * math.pi / 180;

  static double _secondsSince(DateTime start, DateTime t) =>
      math.max(0, t.difference(start).inMilliseconds / 1000);
}
