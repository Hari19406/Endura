/// RaceTimes — the athlete's real race results per distance, and which fitness
/// number each kind of pace should come from.
///
/// One time means one fitness number, exactly as before. With two or more:
///   * intervals and repeats come from the SHORTEST time,
///   * easy runs, long runs and marathon pace come from the LONGEST time,
///   * tempo comes from the time nearest a one-hour race (a 10K or a half), or
///     sits between the two when the athlete has neither.
///
/// All functions are pure and stateless. No I/O.
library;

import 'dart:math' as math;

import 'vdot_calculator.dart';

/// Distance keys in the current-time page's vocabulary, shortest first.
const List<String> kRaceTimeDistances = ['5k', '10k', 'half', 'marathon'];

double raceTimeDistanceKm(String distanceKey) => switch (distanceKey) {
  '10k' => 10.0,
  'half' || 'half_marathon' => 21.0975,
  'marathon' => 42.195,
  _ => 5.0,
};

String raceTimeDistanceLabel(String distanceKey) => switch (distanceKey) {
  '10k' => '10K',
  'half' => 'Half',
  'marathon' => 'Marathon',
  _ => '5K',
};

/// `20:38`, or `1:47:00` past an hour.
String formatRaceTime(int totalSeconds) {
  final h = totalSeconds ~/ 3600;
  final m = (totalSeconds % 3600) ~/ 60;
  final s = totalSeconds % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h == 0) return '$m:$ss';
  return '$h:${m.toString().padLeft(2, '0')}:$ss';
}

/// One real result at one distance.
class RaceTimeEntry {
  final String distance;
  final int seconds;

  /// When the athlete entered it, or when the effort was run. Null for a time
  /// carried over from before this was recorded.
  final DateTime? recordedAt;

  /// The athlete said this was a tough day: kept on record, sets no paces.
  final bool excluded;

  /// The athlete said a big gap is real, so we don't ask again.
  final bool confirmed;

  const RaceTimeEntry({
    required this.distance,
    required this.seconds,
    this.recordedAt,
    this.excluded = false,
    this.confirmed = false,
  });

  double get km => raceTimeDistanceKm(distance);

  int get vdot => vdotFromPr(
    prTimeSeconds: seconds,
    prDistanceKm: km,
    confidence: PrConfidence.high,
  );

  RaceTimeEntry copyWith({
    int? seconds,
    DateTime? recordedAt,
    bool? excluded,
    bool? confirmed,
  }) => RaceTimeEntry(
    distance: distance,
    seconds: seconds ?? this.seconds,
    recordedAt: recordedAt ?? this.recordedAt,
    excluded: excluded ?? this.excluded,
    confirmed: confirmed ?? this.confirmed,
  );

  Map<String, dynamic> toJson() => {
    'distance': distance,
    'seconds': seconds,
    if (recordedAt != null) 'recordedAt': recordedAt!.toIso8601String(),
    if (excluded) 'excluded': true,
    if (confirmed) 'confirmed': true,
  };

  /// Null when the row is unreadable, so one bad row can't lose the rest.
  static RaceTimeEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final distance = raw['distance'];
    final seconds = raw['seconds'];
    if (distance is! String || seconds is! num || seconds <= 0) return null;
    if (!kRaceTimeDistances.contains(distance)) return null;
    return RaceTimeEntry(
      distance: distance,
      seconds: seconds.toInt(),
      recordedAt: DateTime.tryParse('${raw['recordedAt'] ?? ''}'),
      excluded: raw['excluded'] == true,
      confirmed: raw['confirmed'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RaceTimeEntry &&
      other.distance == distance &&
      other.seconds == seconds &&
      other.excluded == excluded &&
      other.confirmed == confirmed;

  @override
  int get hashCode => Object.hash(distance, seconds, excluded, confirmed);
}

/// The three fitness numbers paces come from. [endurance] is the athlete's
/// `vdotScore`; the other two are stored as offsets from it so a weekly vDOT
/// nudge moves every pace together and keeps the gap between them.
class PaceSplit {
  final int endurance;
  final int tempo;
  final int speed;

  const PaceSplit({
    required this.endurance,
    required this.tempo,
    required this.speed,
  });

  const PaceSplit.uniform(int vdot) : this(endurance: vdot, tempo: vdot, speed: vdot);

  /// Rebuilds a split from the stored vDOT and offsets.
  factory PaceSplit.fromOffsets(
    int vdot, {
    int tempoOffset = 0,
    int speedOffset = 0,
  }) => PaceSplit(
    endurance: vdot,
    tempo: vdot + tempoOffset,
    speed: vdot + speedOffset,
  );

  int get tempoOffset => tempo - endurance;
  int get speedOffset => speed - endurance;

  @override
  bool operator ==(Object other) =>
      other is PaceSplit &&
      other.endurance == endurance &&
      other.tempo == tempo &&
      other.speed == speed;

  @override
  int get hashCode => Object.hash(endurance, tempo, speed);
}

/// How far an endurance-strong runner's harder paces may sit below their easier
/// ones. Past this, tempo would come out faster than intervals (or slower than
/// marathon pace), which no workout should prescribe.
const int _maxHarderZoneDeficit = 3;

/// The times that set paces, shortest distance first.
List<RaceTimeEntry> countedRaceTimes(Iterable<RaceTimeEntry> times) =>
    times.where((t) => !t.excluded && t.seconds > 0).toList()
      ..sort((a, b) => a.km.compareTo(b.km));

/// Null when no time counts. See the library comment for the rules.
PaceSplit? paceSplitFrom(Iterable<RaceTimeEntry> times) {
  final counted = countedRaceTimes(times);
  if (counted.isEmpty) return null;

  final endurance = counted.last.vdot;
  final shortest = counted.first.vdot;

  // A 10K or half is the nearest thing to a one-hour race; the closer of the
  // two wins. With neither, tempo sits between the shortest and longest times.
  final tempoFrom =
      tempoSourceFrom(counted)?.vdot ?? ((shortest + endurance) / 2).round();

  final tempo = tempoFrom < endurance - _maxHarderZoneDeficit
      ? endurance - _maxHarderZoneDeficit
      : tempoFrom;
  final speed = shortest < tempo - _maxHarderZoneDeficit
      ? tempo - _maxHarderZoneDeficit
      : shortest;

  return PaceSplit(endurance: endurance, tempo: tempo, speed: speed);
}

/// The fitness number nearest [distanceKey], for judging a goal at that
/// distance. Null when no time counts.
int? vdotNearestDistance(Iterable<RaceTimeEntry> times, String distanceKey) {
  final counted = countedRaceTimes(times);
  if (counted.isEmpty) return null;
  // By ratio, not kilometres: a marathon says more about a half than a 5K does,
  // though the half is nearer the 5K on the road.
  final km = raceTimeDistanceKm(distanceKey);
  double apart(RaceTimeEntry t) => (math.log(t.km / km)).abs();
  return counted.reduce((a, b) => apart(a) <= apart(b) ? a : b).vdot;
}

/// Times this close to what each other predict say the same thing.
const double kRaceTimesAlignedFraction = 0.03;

/// Past this, one of the two times may have been an off day, so we ask.
const double kRaceTimesBigGapFraction = 0.12;

/// How a longer race compares with what a shorter one predicts.
class RaceTimeGap {
  final RaceTimeEntry shorter;
  final RaceTimeEntry longer;

  /// What [shorter] predicts at [longer]'s distance.
  final int predictedLongerSeconds;

  const RaceTimeGap({
    required this.shorter,
    required this.longer,
    required this.predictedLongerSeconds,
  });

  /// Positive when [longer] is slower than predicted: speed ahead of endurance.
  double get fraction =>
      (longer.seconds - predictedLongerSeconds) / predictedLongerSeconds;

  bool get longerIsSlower => fraction > 0;

  /// The weaker of the two results: the one a tough day would explain.
  RaceTimeEntry get weaker => longerIsSlower ? longer : shorter;

  bool get isAligned => fraction.abs() <= kRaceTimesAlignedFraction;
  bool get isBig => fraction.abs() > kRaceTimesBigGapFraction;

  /// Ask about it only if the athlete hasn't already told us it's real.
  bool get needsCheck => isBig && !weaker.confirmed;

  /// Whole percent, unsigned: "15".
  int get percent => (fraction.abs() * 100).round();
}

/// The widest gap among the times that count, or null with fewer than two.
RaceTimeGap? widestRaceTimeGap(Iterable<RaceTimeEntry> times) {
  final counted = countedRaceTimes(times);
  RaceTimeGap? widest;
  for (var i = 0; i < counted.length; i++) {
    for (var j = i + 1; j < counted.length; j++) {
      final a = counted[i], b = counted[j];
      final raw = vdotRawFromPerformance(
        timeSeconds: a.seconds.toDouble(),
        distanceKm: a.km,
      );
      if (raw == null) continue;
      final gap = RaceTimeGap(
        shorter: a,
        longer: b,
        predictedLongerSeconds: secondsForVdot(raw, b.km),
      );
      if (widest == null || gap.fraction.abs() > widest.fraction.abs()) {
        widest = gap;
      }
    }
  }
  return widest;
}

/// The time tempo comes from, or null when it sits between two times.
RaceTimeEntry? tempoSourceFrom(Iterable<RaceTimeEntry> times) {
  final hourRaces = countedRaceTimes(
    times,
  ).where((t) => t.distance == '10k' || t.distance == 'half');
  if (hourRaces.isEmpty) return null;
  return hourRaces.reduce(
    (a, b) => (a.seconds - 3600).abs() <= (b.seconds - 3600).abs() ? a : b,
  );
}
