import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/utils/max_share_lines.dart';

MaxShareInputs _inputs({
  int runNumber = 7,
  String type = 'easy',
  int? rpe,
  bool pb = false,
  bool longest = false,
  bool raceDay = false,
  int? daysToRace,
  bool taper = false,
  bool cutback = false,
}) => MaxShareInputs(
  runNumber: runNumber,
  workoutType: type,
  distanceText: '8.24 km',
  rpe: rpe,
  isPersonalBest: pb,
  isLongestRun: longest,
  isRaceDay: raceDay,
  daysToRace: daysToRace,
  planWeeks: 16,
  isTaper: taper,
  isCutback: cutback,
);

void main() {
  test('situations follow the priority order', () {
    expect(
      maxShareSituation(_inputs(runNumber: 1, pb: true)),
      MaxShareSituation.firstRun,
    );
    expect(
      maxShareSituation(_inputs(runNumber: 10, raceDay: true)),
      MaxShareSituation.milestone,
    );
    expect(
      maxShareSituation(_inputs(raceDay: true, pb: true)),
      MaxShareSituation.raceDay,
    );
    expect(
      maxShareSituation(_inputs(daysToRace: 6, pb: true)),
      MaxShareSituation.raceWeek,
    );
    expect(
      maxShareSituation(_inputs(pb: true, longest: true)),
      MaxShareSituation.personalBest,
    );
    expect(
      maxShareSituation(_inputs(longest: true, taper: true)),
      MaxShareSituation.longestRun,
    );
    expect(
      maxShareSituation(_inputs(taper: true, type: 'long')),
      MaxShareSituation.taper,
    );
    expect(
      maxShareSituation(_inputs(cutback: true, type: 'tempo')),
      MaxShareSituation.cutback,
    );
    expect(maxShareSituation(_inputs(type: 'long')), MaxShareSituation.longRun);
    expect(maxShareSituation(_inputs(type: 'tempo')), MaxShareSituation.tempo);
    expect(
      maxShareSituation(_inputs(type: 'interval')),
      MaxShareSituation.intervals,
    );
    expect(maxShareSituation(_inputs(rpe: 9)), MaxShareSituation.toughDay);
    expect(maxShareSituation(_inputs()), MaxShareSituation.easy);
  });

  test('every situation has 3 short versions', () {
    for (final s in MaxShareSituation.values) {
      final lines = maxShareLines(s, _inputs(runNumber: 25, daysToRace: 3));
      expect(lines, hasLength(3), reason: s.name);
      for (final l in lines) {
        expect(l.length, lessThanOrEqualTo(80), reason: l);
      }
    }
  });

  test('versions rotate by run number and fill in real values', () {
    final a = pickMaxShareLine(_inputs(runNumber: 6));
    final b = pickMaxShareLine(_inputs(runNumber: 7));
    expect(a, isNot(b));
    expect(pickMaxShareLine(_inputs(runNumber: 6)), contains('8.24 km'));
    expect(
      maxShareLines(MaxShareSituation.raceWeek, _inputs(daysToRace: 1)).first,
      startsWith('One day out.'),
    );
  });
}
