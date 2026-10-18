/// Max's one-line reactions for the "Max Says" share card.
///
/// Deliberately separate from `CoachMessageBuilder.buildPostRunMessage`: those
/// messages run 100+ characters and some are corrective ("harder than an easy
/// run should be…"), which doesn't belong on a card people post. These are
/// short (≈3 lines on the card) and always positive, but picked from the same
/// signals. Each situation has 3 versions rotated by run count so the same
/// runner doesn't see the same line every week.
library;

enum MaxShareSituation {
  firstRun,
  milestone,
  raceDay,
  raceWeek,
  personalBest,
  longestRun,
  taper,
  cutback,
  longRun,
  tempo,
  intervals,
  easy,
  toughDay,
}

/// Everything the picker looks at. Distance text arrives pre-formatted in the
/// card's current unit (e.g. "8.24 km").
class MaxShareInputs {
  final int runNumber; // 1-based, all-time
  final String workoutType;
  final String distanceText;
  final int? rpe;
  final bool isPersonalBest;
  final bool isLongestRun;
  final bool isRaceDay;
  final int? daysToRace;
  final int? planWeeks;
  final bool isTaper;
  final bool isCutback;

  const MaxShareInputs({
    required this.runNumber,
    required this.workoutType,
    required this.distanceText,
    this.rpe,
    this.isPersonalBest = false,
    this.isLongestRun = false,
    this.isRaceDay = false,
    this.daysToRace,
    this.planWeeks,
    this.isTaper = false,
    this.isCutback = false,
  });
}

const _milestones = {
  10: 'Ten',
  25: 'Twenty-five',
  50: 'Fifty',
  100: 'A hundred',
};
const _smallNumbers = [
  'Zero',
  'One',
  'Two',
  'Three',
  'Four',
  'Five',
  'Six',
  'Seven',
];

/// Situations are checked top-down; the first that matches wins.
MaxShareSituation maxShareSituation(MaxShareInputs i) {
  final type = i.workoutType.trim().toLowerCase();
  if (i.runNumber == 1) return MaxShareSituation.firstRun;
  if (_milestones.containsKey(i.runNumber)) return MaxShareSituation.milestone;
  if (i.isRaceDay || type == 'race') return MaxShareSituation.raceDay;
  if (i.daysToRace != null && i.daysToRace! <= 7) {
    return MaxShareSituation.raceWeek;
  }
  if (i.isPersonalBest) return MaxShareSituation.personalBest;
  if (i.isLongestRun) return MaxShareSituation.longestRun;
  if (i.isTaper) return MaxShareSituation.taper;
  if (i.isCutback) return MaxShareSituation.cutback;
  if (type.contains('long')) return MaxShareSituation.longRun;
  if (type.contains('tempo') || type.contains('threshold')) {
    return MaxShareSituation.tempo;
  }
  if (type.contains('interval') ||
      type.contains('speed') ||
      type.contains('vo2')) {
    return MaxShareSituation.intervals;
  }
  if ((i.rpe ?? 0) >= 8) return MaxShareSituation.toughDay;
  return MaxShareSituation.easy;
}

List<String> maxShareLines(MaxShareSituation s, MaxShareInputs i) {
  final d = i.distanceText;
  switch (s) {
    case MaxShareSituation.firstRun:
      return const [
        "First one's in the bank. Everything starts here.",
        'Run one, done. Now we build.',
        'Day one. The hardest step is already behind you.',
      ];
    case MaxShareSituation.milestone:
      final n = _milestones[i.runNumber] ?? '${i.runNumber}';
      return [
        "$n runs in. That's not motivation any more, that's discipline.",
        '$n sessions deep. The habit is forming. Protect it.',
        "$n runs. Most people stop before this. You didn't.",
      ];
    case MaxShareSituation.raceDay:
      final weeks = i.planWeeks;
      return [
        weeks != null
            ? '$weeks weeks of work, done in one morning. You earned every metre.'
            : 'All that work, done in one morning. You earned every metre.',
        'Race day, done. Every early alarm led to this.',
        'You showed up trained and you ran like it. Proud of this one.',
      ];
    case MaxShareSituation.raceWeek:
      final days = i.daysToRace ?? 7;
      final word = days < _smallNumbers.length ? _smallNumbers[days] : '$days';
      return [
        '$word ${days == 1 ? 'day' : 'days'} out. The work is done. Stay loose, stay sharp.',
        'Race week. Nothing left to build, just keep the legs ticking.',
        'Final stretch. The fitness is already in the bank.',
      ];
    case MaxShareSituation.personalBest:
      return const [
        "New best. The work you've been putting in just showed up on the clock.",
        "PB. That's not luck, that's weeks of training paying out.",
        "Faster than you've ever been. Remember this feeling.",
      ];
    case MaxShareSituation.longestRun:
      return [
        'New longest run: $d. Your ceiling just moved.',
        "$d, the farthest you've ever run. That distance is yours now.",
        'Longest run yet. Every long run from here builds on this one.',
      ];
    case MaxShareSituation.taper:
      return const [
        'Taper run done. Legs sharp, tank full.',
        "Less is more right now. You're arriving ready, not empty.",
        'Taper week. Trust the work and stay loose.',
      ];
    case MaxShareSituation.cutback:
      return const [
        'Cutback week. Less volume, more absorbing. This is where the gains land.',
        'Easier week, on purpose. Recovery is part of the plan.',
        "Lighter load, stronger legs. That's what cutback weeks are for.",
      ];
    case MaxShareSituation.longRun:
      return [
        '$d long run done. This is where race day gets built.',
        '$d of time on feet, banked.',
        'Long run done. The engine just got bigger.',
      ];
    case MaxShareSituation.tempo:
      return const [
        "Comfortably hard, held all the way. That's threshold done right.",
        'Tempo done. Holding pace when it bites is the whole skill.',
        'Sustained, controlled, strong. Textbook threshold.',
      ];
    case MaxShareSituation.intervals:
      return const [
        "Every rep landed. Speed is a skill, and you're practising it.",
        'Intervals done. Short pain, long gains.',
        "Hard reps, honest effort. That's how you get faster.",
      ];
    case MaxShareSituation.easy:
      return [
        'Easy means easy. Another $d of base, banked.',
        "Kept it genuinely easy. Most runners can't. You just did.",
        'Easy runs build the engine. $d more in the tank.',
      ];
    case MaxShareSituation.toughDay:
      return const [
        'Not every run feels good. Showing up anyway is the whole sport.',
        'Tough one today. You still finished it, and that counts.',
        "Hard days build the toughness easy days can't.",
      ];
  }
}

/// The line for this run: situation by priority, version rotated by run count.
String pickMaxShareLine(MaxShareInputs i) {
  final lines = maxShareLines(maxShareSituation(i), i);
  return lines[i.runNumber.abs() % lines.length];
}
