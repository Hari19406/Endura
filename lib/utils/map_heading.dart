import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Pure helpers for the live-run map: heading smoothing, dead-reckoning and
/// the map-orientation blend. No Flutter imports so they stay unit-testable.

/// Wraps [degrees] into [-180, 180).
double wrapDegrees(double degrees) => ((degrees + 180) % 360) - 180;

/// Normalises [degrees] into [0, 360).
double normalizeDegrees(double degrees) => degrees % 360;

/// Eight-point compass label for the direction at the top of the screen.
String cardinalLabel(double degrees) {
  const labels = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  return labels[((normalizeDegrees(degrees) + 22.5) ~/ 45) % 8];
}

/// Result of [resolveMapRotation].
class MapRotationStep {
  /// Rotation to apply to the map this frame, degrees clockwise.
  final double rotation;

  /// Whether the ease-back is still running.
  final bool easingBack;

  const MapRotationStep(this.rotation, this.easingBack);
}

/// Decides the map rotation for one frame.
///
/// * While [panned] (the runner dragged the map away) the rotation is frozen at
///   [last], so the map does not turn under their finger.
/// * Right after following resumes ([easingBack]) it eases from [last] to
///   [target] over a fraction of a second instead of snapping.
/// * Otherwise it is simply [target].
MapRotationStep resolveMapRotation({
  required double target,
  required double? last,
  required bool panned,
  required bool easingBack,
  required double dtSeconds,
  double easeTau = 0.25,
}) {
  if (last == null) return MapRotationStep(target, false);
  if (panned) return MapRotationStep(last, easingBack);
  if (easingBack) {
    final diff = wrapDegrees(target - last);
    if (diff.abs() < 0.5) return MapRotationStep(target, false);
    return MapRotationStep(
      last + diff * (1 - math.exp(-dtSeconds / easeTau)),
      true,
    );
  }
  return MapRotationStep(target, false);
}

/// Ease-in-out curve for [t] in 0..1 (used for the heading-up / north-up
/// rotation blend).
double smoothstep01(double t) {
  final x = t.clamp(0.0, 1.0);
  return x * x * (3 - 2 * x);
}

/// Ground resolution of one logical map pixel at [latitude] / [zoom].
double metersPerPixel(double latitude, double zoom) =>
    156543.03392 * math.cos(latitude * math.pi / 180) / math.pow(2, zoom);

/// The point [meters] away from [from] along [bearingDegrees] (clockwise from
/// north). Flat-earth approximation, fine for the few metres used here.
LatLng offsetLatLng(LatLng from, double bearingDegrees, double meters) {
  final rad = bearingDegrees * math.pi / 180;
  final north = math.cos(rad) * meters;
  final east = math.sin(rad) * meters;
  return _shiftMeters(from, east, north);
}

/// [fix] moved by a velocity (east / north, metres per second) for [seconds].
LatLng deadReckon(
  LatLng fix, {
  required double eastMps,
  required double northMps,
  required double seconds,
}) => _shiftMeters(fix, eastMps * seconds, northMps * seconds);

LatLng _shiftMeters(LatLng from, double east, double north) {
  const metersPerDegLat = 111320.0;
  final cosLat = math.max(0.01, math.cos(from.latitude * math.pi / 180));
  return LatLng(
    from.latitude + north / metersPerDegLat,
    from.longitude + east / (metersPerDegLat * cosLat),
  );
}

/// Produces the heading shown on the map: a compass stream, corrected by GPS
/// course while moving, eased per frame so the map never snaps.
///
/// * Compass samples go through a circular low-pass so 359°→0° never spins.
/// * While running fast enough for GPS course to be trustworthy, a slow bias
///   term learns the difference between compass and course. That absorbs
///   magnetic interference and a phone worn on an arm or in a pocket.
/// * [update] eases the shown heading toward the target along the shortest
///   arc: time-based (no dependence on frame rate), with a small deadband so
///   sensor noise does not jitter the map, and a rate cap.
/// * With no compass (no magnetometer / permission), GPS course is used
///   directly above [minCourseSpeedMps] and the heading holds when slower.
class HeadingSmoother {
  HeadingSmoother({
    this.tau = 0.22,
    this.deadbandDeg = 1.5,
    this.maxRateDegPerSec = 240,
    this.compassTau = 0.12,
    this.biasTau = 4.0,
    this.biasMinSpeedMps = 2.0,
    this.minCourseSpeedMps = 1.0,
  });

  /// Easing time constant for the shown heading, in seconds.
  final double tau;
  final double deadbandDeg;
  final double maxRateDegPerSec;
  final double compassTau;
  final double biasTau;
  final double biasMinSpeedMps;
  final double minCourseSpeedMps;

  double? _sin;
  double? _cos;
  double _biasDeg = 0;
  double? _courseDeg;
  double _courseSpeed = 0;
  double? _display;

  /// Heading currently shown, 0..360 clockwise from north. Null until the
  /// first usable reading.
  double? get display => _display;

  bool get hasCompass => _sin != null;

  double get _compassDeg =>
      normalizeDegrees(math.atan2(_sin!, _cos!) * 180 / math.pi);

  /// Feed a raw compass heading (degrees) and the seconds since the last one.
  void addCompass(double headingDegrees, double dtSeconds) {
    final rad = headingDegrees * math.pi / 180;
    if (_sin == null || _cos == null) {
      _sin = math.sin(rad);
      _cos = math.cos(rad);
      return;
    }
    final a = 1 - math.exp(-dtSeconds.clamp(0.0, 1.0) / compassTau);
    _sin = _sin! + (math.sin(rad) - _sin!) * a;
    _cos = _cos! + (math.cos(rad) - _cos!) * a;
  }

  /// Feed a GPS course (null when invalid), the speed in m/s and the seconds
  /// since the previous course sample.
  void addGpsCourse(double? courseDegrees, double speedMps, double dtSeconds) {
    _courseDeg = courseDegrees;
    _courseSpeed = speedMps;
    if (courseDegrees == null || !hasCompass || speedMps < biasMinSpeedMps) {
      return;
    }
    final err = wrapDegrees(courseDegrees - (_compassDeg + _biasDeg));
    final a = 1 - math.exp(-dtSeconds.clamp(0.2, 5.0) / biasTau);
    _biasDeg = wrapDegrees(_biasDeg + err * a);
  }

  double? _target() {
    if (hasCompass) return normalizeDegrees(_compassDeg + _biasDeg);
    final course = _courseDeg;
    if (course != null && _courseSpeed >= minCourseSpeedMps) return course;
    return null;
  }

  /// Advance the shown heading by [dtSeconds]; returns it (null if unknown).
  double? update(double dtSeconds) {
    final target = _target();
    if (target == null) return _display;
    final current = _display;
    if (current == null) {
      _display = target;
      return _display;
    }
    final diff = wrapDegrees(target - current);
    if (diff.abs() <= deadbandDeg) return _display;
    final rate = (diff / tau).clamp(-maxRateDegPerSec, maxRateDegPerSec);
    var step = rate * dtSeconds;
    if (step.abs() > diff.abs()) step = diff;
    _display = normalizeDegrees(current + step);
    return _display;
  }

  void reset() {
    _sin = null;
    _cos = null;
    _biasDeg = 0;
    _courseDeg = null;
    _courseSpeed = 0;
    _display = null;
  }
}
