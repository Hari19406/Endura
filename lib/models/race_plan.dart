import '../utils/plan_calendar.dart';
import 'training_phase.dart';

class WeekTarget {
  final int week;
  final double targetKm;
  final TrainingPhase phase;
  final int qualityCount;
  final bool hasLongRun;
  final double longRunKm;
  final String keySession;

  /// Quality sessions WeekResolver books this week instead of its default
  /// (`HardDayPlanner.qualityCountFor`). Null for every race, General-fitness
  /// and Intro plan, so their weeks resolve exactly as before. Set only by
  /// Run-faster plans (two quality sessions on 4-day weeks too). The resolver
  /// still caps it on cutback weeks and below 4 training days.
  final int? qualityCountOverride;

  const WeekTarget({
    required this.week,
    required this.targetKm,
    required this.phase,
    required this.qualityCount,
    required this.hasLongRun,
    required this.longRunKm,
    required this.keySession,
    this.qualityCountOverride,
  });

  WeekTarget copyWith({
    double? targetKm,
    TrainingPhase? phase,
    int? qualityCount,
    bool? hasLongRun,
    double? longRunKm,
    String? keySession,
  }) => WeekTarget(
    week: week,
    targetKm: targetKm ?? this.targetKm,
    phase: phase ?? this.phase,
    qualityCount: qualityCount ?? this.qualityCount,
    hasLongRun: hasLongRun ?? this.hasLongRun,
    longRunKm: longRunKm ?? this.longRunKm,
    keySession: keySession ?? this.keySession,
    qualityCountOverride: qualityCountOverride,
  );

  WeekTarget copyWithTarget(double newTargetKm) =>
      copyWith(targetKm: newTargetKm);

  Map<String, dynamic> toJson() => {
    'week': week,
    'targetKm': targetKm,
    'phase': phase.name,
    'qualityCount': qualityCount,
    'hasLongRun': hasLongRun,
    'longRunKm': longRunKm,
    'keySession': keySession,
    // Written only when set, so existing plans serialise byte-identically.
    if (qualityCountOverride != null)
      'qualityCountOverride': qualityCountOverride,
  };

  factory WeekTarget.fromJson(Map<String, dynamic> j) => WeekTarget(
    week: (j['week'] as num).toInt(),
    targetKm: (j['targetKm'] as num).toDouble(),
    phase: TrainingPhase.values.firstWhere(
      (p) => p.name == j['phase'],
      orElse: () => TrainingPhase.base,
    ),
    qualityCount: (j['qualityCount'] as num).toInt(),
    hasLongRun: j['hasLongRun'] as bool,
    longRunKm: (j['longRunKm'] as num).toDouble(),
    keySession: j['keySession'] as String,
    qualityCountOverride: (j['qualityCountOverride'] as num?)?.toInt(),
  );
}

class RacePlan {
  final String goalRace;
  final DateTime raceDate;

  /// The instant the athlete actually created the plan — deliberately NOT
  /// snapped to a Monday: plan-id uniqueness and the plan-history "started"
  /// stamp depend on it being real. Weeks count from [weekAnchor] instead.
  final DateTime createdAt;
  final double startingWeeklyKm;
  final String experienceLevel;
  final List<WeekTarget> weeks;

  const RacePlan({
    required this.goalRace,
    required this.raceDate,
    required this.createdAt,
    required this.startingWeeklyKm,
    required this.experienceLevel,
    required this.weeks,
  });

  int get totalWeeks => weeks.length;

  /// Monday (date-only) of the week the plan was created in — the anchor every
  /// plan week and calendar date derives from. Week N is the seven days from
  /// `weekAnchor + (N-1)*7`, so weeks always run Monday–Sunday and a day slot's
  /// weekday index is its real calendar weekday.
  DateTime get weekAnchor => PlanCalendar.mondayOf(createdAt);

  /// The athlete's actual first day on the plan (date-only). Week-1 days before
  /// this are pre-plan: they belong to the week but were never the athlete's.
  DateTime get startDate => PlanCalendar.dateOnly(createdAt);

  int _weekIndexOf(DateTime now) =>
      PlanCalendar.daysBetween(weekAnchor, now) ~/ 7;

  WeekTarget? currentWeek(DateTime now) {
    // Floor-divide: a date before the anchor is week index -1, not 0.
    final days = PlanCalendar.daysBetween(weekAnchor, now);
    final weekIndex = days < 0 ? -1 : days ~/ 7;
    if (weekIndex < 0 || weekIndex >= weeks.length) return null;
    return weeks[weekIndex];
  }

  int currentWeekNumber(DateTime now) {
    return (_weekIndexOf(now) + 1).clamp(1, weeks.length);
  }

  bool isComplete(DateTime now) => now.isAfter(raceDate);

  Map<String, dynamic> toJson() => {
    'goalRace': goalRace,
    'raceDate': raceDate.toIso8601String(),
    'createdAt': createdAt.toIso8601String(),
    'startingWeeklyKm': startingWeeklyKm,
    'experienceLevel': experienceLevel,
    'weeks': weeks.map((w) => w.toJson()).toList(),
  };

  factory RacePlan.fromJson(Map<String, dynamic> j) => RacePlan(
    goalRace: j['goalRace'] as String? ?? 'fitness',
    raceDate: DateTime.tryParse('${j['raceDate'] ?? ''}') ?? DateTime.now(),
    createdAt: DateTime.tryParse('${j['createdAt'] ?? ''}') ?? DateTime.now(),
    startingWeeklyKm: (j['startingWeeklyKm'] as num?)?.toDouble() ?? 0.0,
    experienceLevel: j['experienceLevel'] as String? ?? 'beginner',
    weeks: (j['weeks'] is List)
        ? (j['weeks'] as List)
              .map((w) {
                if (w is Map) {
                  return WeekTarget.fromJson(Map<String, dynamic>.from(w));
                }
                return null;
              })
              .whereType<WeekTarget>()
              .toList()
        : const [],
  );
}
