import 'dart:ui' show PathMetric;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_colors.dart';
import '../engines/core/pace_table.dart';
import '../engines/core/race_times.dart';
import '../engines/core/vdot_calculator.dart' show secondsForVdot;
import '../engines/memory/engine_memory.dart';
import '../engines/memory/engine_memory_service.dart';
import '../engines/planner/race_plan_builder.dart';
import '../engines/plan/adaptation_coordinator.dart';
import '../engines/plan/plan_adaptation.dart';
import '../engines/plan/plan_materialization_coordinator.dart';
import '../engines/plan/plan_store.dart';
import '../engines/plan/walk_run_program.dart' show isIntroGoal;
import '../models/race_plan.dart';
import '../models/training_phase.dart';
import '../onboarding/race_time_defaults.dart';
import '../onboarding/run_capability.dart' show firstTimerTimeDistances;
import '../services/best_efforts_service.dart' show DistanceCategory;
import '../services/profile_service.dart';
import '../services/training_days_service.dart';
import '../utils/database_service.dart';
import '../utils/plan_goal_copy.dart';
import '../utils/unit_utils.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/glass_surface.dart';
import '../widgets/race_time_sheet.dart';
import '../widgets/tappable.dart';
import '../widgets/top_notice.dart';

/// A run's fastest effort at one race distance.
typedef RecentBest = ({int seconds, DateTime date});

class ManagePlanScreen extends StatefulWidget {
  final VoidCallback? onPlanChanged;

  /// Clears the plan fields on the cloud profile before Remove Plan touches
  /// anything local; false aborts. Defaults to
  /// [ProfileService.clearPlanFields]. Overridable for tests.
  final Future<bool> Function()? clearCloudPlanFields;

  /// The fastest effort per race-time distance over the last 6 months, for the
  /// "use it?" tip. Defaults to the local Best Efforts. Overridable for tests.
  final Future<Map<String, RecentBest>> Function()? loadRecentBests;

  const ManagePlanScreen({
    super.key,
    this.onPlanChanged,
    this.clearCloudPlanFields,
    this.loadRecentBests,
  });

  @override
  State<ManagePlanScreen> createState() => _ManagePlanScreenState();
}

class _ManagePlanScreenState extends State<ManagePlanScreen> {
  static const _goalOptions = ['5k', '10k', 'half_marathon', 'marathon'];

  String _goalRace = 'half_marathon';
  DateTime _raceDate = DateTime.now().add(const Duration(days: 84));
  RacePlan? _racePlan;
  List<int> _trainingDays = const [];
  int? _longRunDayIndex;
  bool _isSaving = false;
  bool _isLoading = true;
  bool _loadFailed = false;

  /// Remove Plan is running (confirmed, waiting on the server).
  bool _removing = false;

  /// Race, first-timer (synthetic end date) or General fitness (no race) —
  /// only changes labels; the edit/save path is the same for all three.
  PlanGoalKind _goalKind = PlanGoalKind.race;

  /// Race times as they stand on screen, and as last saved.
  List<RaceTimeEntry> _raceTimes = const [];
  List<RaceTimeEntry> _savedRaceTimes = const [];

  /// Distances changed on this visit, marked NEW until saved.
  final Set<String> _editedDistances = {};

  Map<String, RecentBest> _recentBests = const {};

  /// Tips the athlete dismissed: distance → the effort they said no to. A
  /// faster effort asks again.
  final Map<String, int> _dismissedTips = {};

  /// Plan fields as loaded, to tell a race-time edit from a plan edit.
  String? _loadedGoalRace;
  DateTime? _loadedRaceDate;
  int? _loadedLongRunDay;

  bool get _isFitness => _goalKind == PlanGoalKind.fitness;

  /// Anything Save Changes would write.
  bool get _dirty =>
      !_isLoading &&
      !_loadFailed &&
      (_goalRace != _loadedGoalRace ||
          _raceDate != _loadedRaceDate ||
          _longRunDayIndex != _loadedLongRunDay ||
          !listEquals(_raceTimes, _savedRaceTimes));

  Future<bool> _confirmDiscard() async {
    final c = context.colors;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: c.surface,
        title: Text(
          'Discard changes?',
          style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
        ),
        content: Text(
          "Your plan changes aren't saved yet.",
          style: TextStyle(color: c.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Keep editing', style: TextStyle(color: c.textPrimary)),
          ),
          TextButton(
            key: const Key('discard-plan-changes'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Discard',
              style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    return leave == true;
  }

  @override
  void initState() {
    super.initState();
    _loadCurrentPlan();
  }

  Future<void> _loadCurrentPlan() async {
    if (_loadFailed) {
      setState(() {
        _loadFailed = false;
        _isLoading = true;
      });
    }
    try {
      await _readPlan();
    } catch (e) {
      debugPrint('[ManagePlan] load failed: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _loadFailed = true;
        });
      }
    }
  }

  Future<void> _readPlan() async {
    final memory = await EngineMemoryService().load();
    final prefs = await SharedPreferences.getInstance();
    final trainingDays = await TrainingDaysService.loadOrDefault(
      prefs.getInt('runs_per_week') ?? 4,
    );

    if (!mounted) return;
    setState(() {
      _trainingDays = trainingDays;
      if (memory.hasRacePlan && memory.racePlan != null) {
        _racePlan = memory.racePlan;
        _goalRace = memory.racePlan!.goalRace;
        _raceDate = memory.racePlan!.raceDate;
      }
      _goalKind = planGoalKindFor(
        goalRace: _goalRace,
        isFirstTimeRunner: prefs.getBool('is_first_time_runner') ?? false,
        hasRaceId: prefs.getString('race_id') != null,
      );
      _longRunDayIndex =
          (memory.longRunDayIndex != null &&
              trainingDays.contains(memory.longRunDayIndex))
          ? memory.longRunDayIndex
          : (trainingDays.isEmpty
                ? null
                : trainingDays.reduce((a, b) => a > b ? a : b));
      _loadedGoalRace = _goalRace;
      _loadedRaceDate = _raceDate;
      _loadedLongRunDay = _longRunDayIndex;
      _raceTimes = _savedRaceTimes = _initialRaceTimes(memory, prefs);
      for (final d in kRaceTimeDistances) {
        final dismissed = prefs.getInt('race_time_tip_dismissed_$d');
        if (dismissed != null) _dismissedTips[d] = dismissed;
      }
      _isLoading = false;
    });
    _loadBests();
  }

  /// The stored race times. An athlete from before they were stored has only
  /// their onboarding time, which counts if it was real rather than the
  /// wheel's placeholder (the same test onboarding's re-plan prefill uses).
  List<RaceTimeEntry> _initialRaceTimes(
    EngineMemory memory,
    SharedPreferences prefs,
  ) {
    if (memory.raceTimes.isNotEmpty) return _sorted(memory.raceTimes);
    final minutes = prefs.getInt('pace_minutes');
    if (minutes == null ||
        memory.vdotIsProvisional ||
        prefs.getBool('vdot_is_provisional') == true) {
      return const [];
    }
    final seconds =
        (prefs.getInt('pace_hours') ?? 0) * 3600 +
        minutes * 60 +
        (prefs.getInt('pace_seconds') ?? 0);
    if (seconds <= 0) return const [];
    return [
      RaceTimeEntry(
        distance: prefs.getString('pace_distance') ?? '5k',
        seconds: seconds,
      ),
    ];
  }

  List<RaceTimeEntry> _sorted(Iterable<RaceTimeEntry> times) =>
      times.toList()..sort((a, b) => a.km.compareTo(b.km));

  Future<void> _loadBests() async {
    try {
      final bests = await (widget.loadRecentBests ?? _bestsFromDatabase)();
      if (mounted) setState(() => _recentBests = bests);
    } catch (e) {
      debugPrint('[ManagePlan] recent bests unavailable: $e');
    }
  }

  static Future<Map<String, RecentBest>> _bestsFromDatabase() async {
    const categories = {
      '5k': DistanceCategory.k5,
      '10k': DistanceCategory.k10,
      'half': DistanceCategory.half,
      'marathon': DistanceCategory.marathon,
    };
    final cutoff = DateTime.now().subtract(const Duration(days: 183));
    final bests = <String, RecentBest>{};
    for (final entry in categories.entries) {
      final efforts = await DatabaseService.instance.getBestEffortSeries(
        entry.value,
      );
      for (final e in efforts) {
        if (e.date.isBefore(cutoff)) continue;
        final best = bests[entry.key];
        if (best == null || e.seconds < best.seconds) {
          bests[entry.key] = (seconds: e.seconds, date: e.date);
        }
      }
    }
    return bests;
  }

  Future<void> _pickRaceDate() async {
    final c = context.colors;
    final first = DateTime.now().add(const Duration(days: 14));
    final last = DateTime.now().add(const Duration(days: 730));
    // A race already inside the earliest allowed date would start the picker
    // outside its own range.
    final initial = _raceDate.isBefore(first)
        ? first
        : (_raceDate.isAfter(last) ? last : _raceDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme:
              ColorScheme.fromSeed(
                seedColor: c.accent,
                brightness: Theme.of(ctx).brightness,
              ).copyWith(
                primary: c.accent,
                onPrimary: c.onAccent,
                surface: c.surface,
                onSurface: c.textPrimary,
              ),
        ),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _raceDate = picked);
  }

  // ── Race times ────────────────────────────────────────────────────────────

  List<String> get _raceTimeDistances => _goalKind == PlanGoalKind.firstTimer
      ? firstTimerTimeDistances(_goalRace)
      : kRaceTimeDistances;

  RaceTimeEntry? _timeFor(String distance) {
    for (final t in _raceTimes) {
      if (t.distance == distance) return t;
    }
    return null;
  }

  int _suggestedSecondsFor(String distance) {
    final nearest = vdotNearestDistance(_raceTimes, distance);
    if (nearest == null) {
      final t = defaultRaceTimeFor(distance);
      return t.hours * 3600 + t.minutes * 60 + t.seconds;
    }
    return secondsForVdot(nearest.toDouble(), raceTimeDistanceKm(distance));
  }

  void _setRaceTime(String distance, int seconds, {DateTime? recordedAt}) {
    setState(() {
      _raceTimes = _sorted([
        for (final t in _raceTimes)
          if (t.distance != distance) t,
        RaceTimeEntry(
          distance: distance,
          seconds: seconds,
          recordedAt: recordedAt ?? DateTime.now(),
        ),
      ]);
      _editedDistances.add(distance);
    });
  }

  Future<void> _openRaceTimeSheet(String distance) async {
    final c = context.colors;
    final existing = _timeFor(distance);
    final result = await showGlassBottomSheet<RaceTimeSheetResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => RaceTimeSheet(
        style: RaceTimeSheetStyle(
          accent: c.accent,
          onAccent: c.onAccent,
          surface: c.surface,
          border: c.border,
          textPrimary: c.textPrimary,
          textSecondary: c.textSecondary,
          muted: c.textTertiary,
        ),
        distances: _raceTimeDistances,
        takenDistances: {
          for (final t in _raceTimes)
            if (t.distance != distance) t.distance,
        },
        initialDistance: distance,
        initialSecondsFor: (d) => existing?.seconds ?? _suggestedSecondsFor(d),
        editing: existing != null,
        addTitle: 'Add a race time',
      ),
    );
    if (result == null || !mounted) return;
    if (result.removed) {
      setState(() {
        _raceTimes = [
          for (final t in _raceTimes)
            if (t.distance != result.distance) t,
        ];
        _editedDistances.remove(result.distance);
      });
    } else {
      _setRaceTime(result.distance, result.seconds);
    }
  }

  /// A recent effort faster than the saved time, or at a distance without one.
  ({String distance, RecentBest best})? get _raceTimeTip {
    for (final d in _raceTimeDistances) {
      final best = _recentBests[d];
      if (best == null || _dismissedTips[d] == best.seconds) continue;
      final saved = _timeFor(d);
      if (saved != null && best.seconds >= saved.seconds) continue;
      return (distance: d, best: best);
    }
    return null;
  }

  Future<void> _dismissTip(String distance, int seconds) async {
    setState(() => _dismissedTips[distance] = seconds);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('race_time_tip_dismissed_$distance', seconds);
  }

  /// The big-gap question: [real] keeps the weaker time and stops asking;
  /// otherwise it sets no paces.
  void _answerGap(RaceTimeEntry weaker, bool real) {
    HapticFeedback.selectionClick();
    setState(() {
      _raceTimes = [
        for (final t in _raceTimes)
          t.distance == weaker.distance
              ? t.copyWith(confirmed: real, excluded: !real)
              : t,
      ];
    });
  }

  String _paceWindow(PaceTable table, PaceZone zone) {
    final useMiles = UnitUtils.useMilesNotifier.value;
    String f(int s) => UnitUtils.formatSeconds(
      UnitUtils.displayPaceSeconds(s.toDouble(), useMiles).round(),
    );
    final p = table.resolve(zone);
    return '${f(p.minSecondsPerKm)}–${f(p.maxSecondsPerKm)}';
  }

  /// Which time a pace comes from, for the sheet's rows.
  String _raceTimeSource(RaceTimeEntry? source) {
    final counted = countedRaceTimes(_raceTimes);
    if (source != null) return 'From ${raceTimeDistanceLabel(source.distance)}';
    return 'Between ${raceTimeDistanceLabel(counted.first.distance)} and '
        '${raceTimeDistanceLabel(counted.last.distance)}';
  }

  /// What applying [to] would first change in the stored plan. Null date with a
  /// plan: nothing left in it runs at the paces that move.
  Future<({bool hasPlan, DateTime? first})> _previewPaceChange(
    PaceSplit to,
  ) async {
    final plan = await PlanStore.instance.load();
    if (plan == null) return (hasPlan: false, first: null);
    final result = PlanAdaptation.recalibratePaces(
      plan: plan,
      newVdot: to.endurance,
      tempoVdotOffset: to.tempoOffset,
      speedVdotOffset: to.speedOffset,
      asOfDate: DateTime.now(),
    );
    return (
      hasPlan: true,
      first: PlanAdaptation.firstPaceChange(plan, result.plan),
    );
  }

  String _workoutDate(DateTime date) => DateFormat('EEE, MMM d').format(date);

  /// True to apply the new paces, false to save the time alone, null to go back
  /// to the screen without saving.
  Future<bool?> _askToUpdatePaces(
    PaceSplit from,
    PaceSplit to,
    ({bool hasPlan, DateTime? first}) preview,
  ) {
    final counted = countedRaceTimes(_raceTimes);
    final tempoSource = tempoSourceFrom(counted);
    final firstChange = preview.first;
    final before = PaceTable(
      from.endurance,
      tempoOffset: from.tempoOffset,
      speedOffset: from.speedOffset,
    );
    final after = PaceTable(
      to.endurance,
      tempoOffset: to.tempoOffset,
      speedOffset: to.speedOffset,
    );
    final edited = _editedDistances.length == 1
        ? _timeFor(_editedDistances.first)
        : null;
    return showGlassBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final c = ctx.colors;
        final tt = Theme.of(ctx).textTheme;

        Widget row(Color color, String name, String source, PaceZone zone) {
          final old = _paceWindow(before, zone);
          final now = _paceWindow(after, zone);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: tt.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                      ),
                      Text(
                        source,
                        style: tt.labelSmall?.copyWith(color: c.textTertiary),
                      ),
                    ],
                  ),
                ),
                if (old == now)
                  Text(
                    '$now · same',
                    style: tt.bodySmall?.copyWith(color: c.textTertiary),
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        old,
                        style: tt.labelSmall?.copyWith(
                          color: c.textTertiary,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                      Text(
                        now,
                        style: tt.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          );
        }

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Update your paces?',
                  style: tt.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  edited == null
                      ? 'Your new times change the paces below.'
                      : 'Your new ${raceTimeDistanceLabel(edited.distance)} '
                            'time of ${formatRaceTime(edited.seconds)} changes '
                            'the paces below.',
                  style: tt.bodyMedium?.copyWith(
                    color: c.textSecondary,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'PER ${UnitUtils.useMilesNotifier.value ? 'MILE' : 'KM'}',
                  style: tt.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: c.textTertiary,
                    letterSpacing: 1.2,
                  ),
                ),
                row(
                  c.workoutInterval,
                  'Intervals and strides',
                  _raceTimeSource(counted.first),
                  PaceZone.vo2Intervals,
                ),
                row(
                  c.workoutTempo,
                  'Tempo',
                  _raceTimeSource(tempoSource),
                  PaceZone.tempo,
                ),
                row(
                  c.workoutEasy,
                  'Easy and long runs',
                  _raceTimeSource(counted.last),
                  PaceZone.aerobicEasy,
                ),
                const SizedBox(height: 6),
                Text(
                  '${firstChange != null
                      ? 'The first workout that changes is on '
                            '${_workoutDate(firstChange)}. '
                      : preview.hasPlan
                      ? 'None of the workouts left in your plan run at these '
                            'paces. '
                      : ''}'
                  "Runs you've already done stay as they are, and your weekly "
                  "distance doesn't change.",
                  style: tt.bodySmall?.copyWith(
                    color: c.textTertiary,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    key: const ValueKey('update-paces'),
                    onPressed: () => Navigator.of(ctx).pop(true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: c.accent,
                      foregroundColor: c.onAccent,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Update paces',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('save-time-only'),
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(
                    'Save time only',
                    style: tt.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Saves the race times, and with [applied] makes them the athlete's fitness:
  /// a time they entered is the new starting point, so the weekly adaptation's
  /// limits measure from it rather than pulling the new paces back.
  Future<void> _persistRaceTimes(PaceSplit? applied) async {
    final prefs = await SharedPreferences.getInstance();
    final service = EngineMemoryService();
    final memory = await service.load();
    final times = [
      for (final t in _raceTimes)
        t.copyWith(recordedAt: t.recordedAt ?? DateTime.now()),
    ];
    await service.save(
      applied == null
          ? memory.copyWith(raceTimes: times)
          : memory.copyWith(
              raceTimes: times,
              vdotScore: applied.endurance,
              tempoVdotOffset: applied.tempoOffset,
              speedVdotOffset: applied.speedOffset,
              vdotIsProvisional: false,
              vdotAtPlanStart: applied.endurance,
              pendingVdotNudge: 0,
              clearLastVdotUpwardShiftDate: true,
            ),
    );
    if (applied != null) {
      await prefs.setInt('vdot_score', applied.endurance);
      await prefs.setBool('vdot_is_provisional', false);
      final profile = ProfileService.instance;
      profile.updateField('vdot_score', applied.endurance).ignore();
      profile.updateField('vdot_is_provisional', false).ignore();
    }
    await _syncOnboardingTime(prefs, times, applied: applied != null);
    _savedRaceTimes = _raceTimes;
    _editedDistances.clear();
  }

  /// A re-plan prefills its wheel from the fields onboarding saved, so they
  /// follow an edit here. Untouched while they hold a placeholder, unless the
  /// athlete just made a real time their fitness.
  Future<void> _syncOnboardingTime(
    SharedPreferences prefs,
    List<RaceTimeEntry> times, {
    required bool applied,
  }) async {
    if (!applied && prefs.getBool('vdot_is_provisional') == true) return;
    if (times.isEmpty) {
      await prefs.remove('pace_minutes');
      return;
    }
    final stored = prefs.getString('pace_distance');
    final main = times.firstWhere(
      (t) => t.distance == stored,
      orElse: () => times.first,
    );
    final hours = main.seconds ~/ 3600;
    final minutes = (main.seconds % 3600) ~/ 60;
    final seconds = main.seconds % 60;
    await prefs.setString('pace_distance', main.distance);
    await prefs.setInt('pace_hours', hours);
    await prefs.setInt('pace_minutes', minutes);
    await prefs.setInt('pace_seconds', seconds);
    final profile = ProfileService.instance;
    profile.updateField('pace_distance', main.distance).ignore();
    profile.updateField('pace_hours', hours).ignore();
    profile.updateField('pace_minutes', minutes).ignore();
    profile.updateField('pace_seconds', seconds).ignore();
  }

  Future<void> _saveChanges() async {
    final raceTimesChanged = !listEquals(_raceTimes, _savedRaceTimes);
    final editedTime = _editedDistances.length == 1
        ? raceTimeDistanceLabel(_editedDistances.first)
        : null;
    final savedTitle = editedTime == null
        ? 'Race times saved'
        : '$editedTime time saved';
    var pacesApplied = false;
    final planChanged =
        _goalRace != _loadedGoalRace ||
        _raceDate != _loadedRaceDate ||
        _longRunDayIndex != _loadedLongRunDay;

    if (raceTimesChanged) {
      final stored = await EngineMemoryService().load();
      final current = PaceSplit.fromOffsets(
        stored.vdotScore,
        tempoOffset: stored.tempoVdotOffset,
        speedOffset: stored.speedVdotOffset,
      );
      final next = paceSplitFrom(_raceTimes);
      var apply = false;
      final pacesWouldMove = next != null && next != current;
      if (pacesWouldMove) {
        setState(() => _isSaving = true);
        final preview = await _previewPaceChange(next);
        if (!mounted) return;
        setState(() => _isSaving = false);
        final answer = await _askToUpdatePaces(current, next, preview);
        if (answer == null || !mounted) return;
        apply = answer;
      }
      setState(() => _isSaving = true);
      await _persistRaceTimes(apply ? next : null);
      pacesApplied = apply;

      // Only times changed: re-price what's left of the plan, and leave its
      // days, distances and workouts exactly as they are.
      if (!planChanged) {
        var title = savedTitle;
        String? detail = pacesWouldMove ? 'Your paces stay the same.' : null;
        if (apply) {
          final before = await PlanStore.instance.load();
          final applied = await AdaptationCoordinator.instance.reconcileNow(
            paceOnly: true,
          );
          final after = await PlanStore.instance.load();
          final first = before == null || after == null
              ? null
              : PlanAdaptation.firstPaceChange(before, after);
          title = 'Paces updated';
          detail = first != null
              ? 'The first workout that changes is on ${_workoutDate(first)}.'
              : applied.isNotEmpty
              ? 'None of the workouts left in your plan run at these paces.'
              : 'Your plan keeps its current paces for now.';
        }
        if (mounted) {
          setState(() => _isSaving = false);
          if (apply) widget.onPlanChanged?.call();
          showTopNotice(context, title: title, detail: detail);
          Navigator.of(context).pop();
        }
        return;
      }
    }

    setState(() => _isSaving = true);
    final memory = await EngineMemoryService().load();
    final currentPlan = memory.racePlan;

    final originalStart = currentPlan?.createdAt ?? DateTime.now();

    final newPlan = RacePlanBuilder.build(
      currentWeeklyKm: currentPlan?.startingWeeklyKm ?? 20.0,
      goalRace: _goalRace,
      raceDate: _raceDate,
      experienceLevel: currentPlan?.experienceLevel ?? 'beginner',
      now: originalStart,
    );

    await EngineMemoryService().saveRacePlan(newPlan);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('goal_race', _goalRace);
    await prefs.setString('race_date', _raceDate.toIso8601String());
    await prefs.setString('plan_start_date', originalStart.toIso8601String());
    await prefs.setInt('plan_weeks', newPlan.totalWeeks);

    // Re-materialise the whole plan for the edited inputs. Completed weeks in
    // the stored plan stay frozen; everything from the current week on is
    // rebuilt.
    try {
      final trainingDays = await TrainingDaysService.loadOrDefault(
        prefs.getInt('runs_per_week') ?? 4,
      );
      final materialized = await PlanMaterializationCoordinator.instance
          .recompute(
            skeleton: newPlan,
            trainingDayIndices: trainingDays,
            longRunDayIndex: _longRunDayIndex,
            goalRace: _goalRace,
            experienceLevel: currentPlan?.experienceLevel ?? 'intermediate',
            vdot: memory.vdotScore,
            tempoVdotOffset: memory.tempoVdotOffset,
            speedVdotOffset: memory.speedVdotOffset,
            goalTimeSeconds:
                prefs.getInt('target_finish_seconds') ??
                prefs.getInt('time_to_beat_seconds'),
          )
          .timeout(const Duration(seconds: 20));
      if (materialized != null) {
        await EngineMemoryService().save(
          (await EngineMemoryService().load()).copyWith(
            materializedPlanId: materialized.planId,
            sessionProgress: materialized.sessionProgress,
            ladderPositions: materialized.ladderState,
            longRunDayIndex: _longRunDayIndex,
          ),
          syncToCloud: false,
        );
      }
    } catch (e) {
      debugPrint('[ManagePlan] Re-materialisation error (non-fatal): $e');
    }

    if (mounted) {
      setState(() => _isSaving = false);
      widget.onPlanChanged?.call();
      showTopNotice(
        context,
        title: pacesApplied ? 'Plan and paces updated' : 'Plan updated',
      );
      Navigator.of(context).pop();
    }
  }

  Future<void> _confirmDeletePlan() async {
    final confirmed = await showGlassBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final c = ctx.colors;
        final tt = Theme.of(ctx).textTheme;
        return SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Remove your plan?',
                    style: tt.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Your past logged runs will stay safe, but your current '
                    'training schedule will be archived. This cannot be undone.',
                    style: tt.bodyMedium?.copyWith(
                      color: c.textSecondary,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.danger,
                        side: BorderSide(color: c.danger),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'Remove Plan',
                        style: tt.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: c.danger,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: Text(
                        'Cancel',
                        style: tt.labelLarge?.copyWith(color: c.textSecondary),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (confirmed == true) {
      if (_removing) return;
      setState(() => _removing = true);
      // Cloud first: if the profile can't be cleared (offline), abort before
      // touching anything local — otherwise Home's profile hydration rebuilds
      // the removed plan from the stale cloud profile.
      final cloudCleared =
          await (widget.clearCloudPlanFields ??
              ProfileService.instance.clearPlanFields)();
      if (!cloudCleared) {
        if (mounted) {
          setState(() => _removing = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                "Couldn't remove your plan. Check your connection and try again.",
              ),
            ),
          );
        }
        return;
      }

      await EngineMemoryService().resetCurrentPlan();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('goal_race');
      await prefs.remove('plan_start_date');
      await prefs.remove('plan_weeks');
      await prefs.remove('race_date');

      if (mounted) {
        widget.onPlanChanged?.call();
        Navigator.of(context).pop(true);
      }
    }
  }

  Widget _loadErrorView(AppColors c) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(PhosphorIconsRegular.wifiSlash, size: 36, color: c.textTertiary),
          const SizedBox(height: 12),
          Text(
            "Couldn't load your plan.",
            style: TextStyle(fontSize: 14, color: c.textSecondary),
          ),
          TextButton(
            key: const Key('manage-plan-retry'),
            style: TextButton.styleFrom(minimumSize: const Size(96, 48)),
            onPressed: _loadCurrentPlan,
            child: Text('Try again', style: TextStyle(color: c.textPrimary)),
          ),
        ],
      ),
    ),
  );

  String _raceLabel(String key) => goalDisplayLabel(key);

  /// Caption under the end date: "Race day" for a real race, the first-timer's
  /// goal for a synthetic date, "Plan ends" for General fitness (no race).
  String get _dateCaption => switch (_goalKind) {
    PlanGoalKind.race => 'Race day',
    PlanGoalKind.firstTimer => 'Your first ${_raceLabel(_goalRace)}',
    PlanGoalKind.fitness => 'Plan ends',
  };

  String get _dateSectionLabel => switch (_goalKind) {
    PlanGoalKind.race => 'RACE DATE',
    PlanGoalKind.firstTimer => 'GOAL DATE',
    PlanGoalKind.fitness => 'PLAN END DATE',
  };

  int _weeksRemaining() =>
      (_raceDate.difference(DateTime.now()).inDays / 7).ceil().clamp(0, 999);

  // ── Sections ──────────────────────────────────────────────────────────────

  Widget _sectionLabel(BuildContext context, String text) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    return Text(
      text,
      style: tt.labelSmall?.copyWith(
        fontWeight: FontWeight.w700,
        color: c.textTertiary,
        letterSpacing: 1.2,
      ),
    );
  }

  Widget _overviewCard(BuildContext context) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    final plan = _racePlan;
    final now = DateTime.now();
    final currentWeek = plan?.currentWeek(now);
    final phase =
        currentWeek?.phase ??
        plan?.weeks.firstOrNull?.phase ??
        TrainingPhase.base;
    final weeklyKm = currentWeek?.targetKm ?? plan?.startingWeeklyKm;
    final weeksLeft = _weeksRemaining();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '${phase.displayName.toUpperCase()} PHASE',
              style: tt.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: c.accent,
                letterSpacing: 1.2,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _raceLabel(_goalRace),
            style: tt.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: c.textPrimary,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            DateFormat('EEEE, MMM d, y').format(_raceDate),
            style: tt.bodyMedium?.copyWith(
              fontWeight: FontWeight.w500,
              color: c.textSecondary,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _statTile(
                  context,
                  label: 'WEEKS LEFT',
                  value: '$weeksLeft',
                ),
              ),
              Container(width: 1, height: 30, color: c.divider),
              const SizedBox(width: 16),
              Expanded(
                child: _statTile(
                  context,
                  label: 'WEEKLY VOLUME',
                  value: weeklyKm == null
                      ? '—'
                      : '${UnitUtils.displayDistance(weeklyKm, UnitUtils.useMilesNotifier.value).round()} '
                            '${UnitUtils.unitLabel(UnitUtils.useMilesNotifier.value)}',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statTile(
    BuildContext context, {
    required String label,
    required String value,
  }) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: tt.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: tt.labelSmall?.copyWith(
            color: c.textTertiary,
            letterSpacing: 1.0,
          ),
        ),
      ],
    );
  }

  Widget _goalGrid(BuildContext context) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.9);
    return GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        // Taller tiles when the text is larger, so a label never clips.
        mainAxisExtent: 56 * scale,
      ),
      children: _goalOptions.map((key) {
        final selected = _goalRace == key;
        return Tappable(
          key: ValueKey('goal-$key'),
          onTap: () => setState(() => _goalRace = key),
          selected: selected,
          semanticLabel: _raceLabel(key),
          borderRadius: BorderRadius.circular(14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? c.accent : c.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? c.accent : c.border),
          ),
          child: Text(
            _raceLabel(key),
            textAlign: TextAlign.center,
            style: tt.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: selected ? c.onAccent : c.textPrimary,
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _raceDateCard(BuildContext context) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    final weeksLeft = _weeksRemaining();
    return Tappable(
      key: const Key('race-date-card'),
      onTap: _pickRaceDate,
      semanticLabel:
          '${DateFormat('EEEE, MMM d, y').format(_raceDate)}, $_dateCaption. '
          'Change date',
      borderRadius: BorderRadius.circular(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.border),
      ),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                PhosphorIconsRegular.calendar,
                size: 20,
                color: c.accent,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    DateFormat('EEEE, MMM d, y').format(_raceDate),
                    style: tt.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _dateCaption,
                    style: tt.labelSmall?.copyWith(
                      color: c.textTertiary,
                      letterSpacing: 0.6,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$weeksLeft ${weeksLeft == 1 ? 'week' : 'weeks'} left',
                  textAlign: TextAlign.center,
                  style: tt.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: c.accent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _longRunDaySelector(BuildContext context) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    return Row(
      children: List.generate(7, (i) {
        final enabled = _trainingDays.contains(i);
        final selected = _longRunDayIndex == i;
        final name = TrainingDaysService.dayNames[i];
        return Expanded(
          child: Tappable(
            key: ValueKey('long-run-day-$i'),
            onTap: enabled ? () => setState(() => _longRunDayIndex = i) : null,
            selected: enabled ? selected : null,
            semanticLabel: enabled ? name : '$name, not a training day',
            margin: EdgeInsets.only(right: i == 6 ? 0 : 3),
            borderRadius: BorderRadius.circular(10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? c.accent : c.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? c.accent
                    : (enabled ? c.border : c.border.withValues(alpha: 0.5)),
              ),
            ),
            child: Text(
              name.substring(0, 3),
              maxLines: 1,
              style: tt.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                decoration: enabled ? null : TextDecoration.lineThrough,
                color: !enabled
                    ? c.textFaint
                    : (selected ? c.onAccent : c.textPrimary),
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _raceTimesSection(BuildContext context) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    final tip = _raceTimeTip;
    final gap = widestRaceTimeGap(_raceTimes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 2,
          children: [
            _sectionLabel(context, 'YOUR RACE TIMES'),
            Text(
              'Sets your paces',
              style: tt.labelSmall?.copyWith(color: c.textTertiary),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final d in _raceTimeDistances) ...[
          _raceTimeRow(context, d),
          const SizedBox(height: 8),
        ],
        if (tip != null) ...[
          const SizedBox(height: 2),
          _raceTimeTipCard(context, tip.distance, tip.best),
        ],
        if (gap != null && gap.needsCheck) ...[
          const SizedBox(height: 2),
          _raceTimeGapCard(context, gap),
        ],
      ],
    );
  }

  Widget _raceTimeRow(BuildContext context, String distance) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    final label = raceTimeDistanceLabel(distance);
    final entry = _timeFor(distance);

    if (entry == null) {
      return Tappable(
        key: ValueKey('race-time-row-$distance'),
        onTap: () => _openRaceTimeSheet(distance),
        semanticLabel: '$label, no time yet. Add time',
        borderRadius: BorderRadius.circular(14),
        child: CustomPaint(
          painter: _DashedBorderPainter(color: c.border, radius: 14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: tt.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: c.textTertiary,
                    ),
                  ),
                ),
                Flexible(
                  child: Text(
                    '+ Add time',
                    textAlign: TextAlign.end,
                    style: tt.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final recordedAt = entry.recordedAt;
    final String? tag = entry.excluded
        ? 'NOT USED'
        : (_editedDistances.contains(distance) ? 'NEW' : null);
    return Tappable(
      key: ValueKey('race-time-row-$distance'),
      onTap: () => _openRaceTimeSheet(distance),
      semanticLabel:
          '$label, ${formatRaceTime(entry.seconds)}'
          '${recordedAt == null ? '' : ', ${DateFormat('MMM y').format(recordedAt)}'}'
          '${tag == null ? '' : ', ${tag.toLowerCase()}'}. Edit',
      borderRadius: BorderRadius.circular(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 74, maxWidth: 110),
              child: Text(
                label,
                style: tt.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    formatRaceTime(entry.seconds),
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (recordedAt != null)
                    Text(
                      DateFormat('MMM y').format(recordedAt),
                      style: tt.labelSmall?.copyWith(color: c.textTertiary),
                    ),
                ],
              ),
            ),
            if (tag != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: (tag == 'NEW' ? c.chartAccent : c.textTertiary)
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  tag,
                  style: tt.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                    color: tag == 'NEW' ? c.chartAccent : c.textTertiary,
                  ),
                ),
              ),
            const SizedBox(width: 8),
            ExcludeSemantics(
              child: Icon(
                PhosphorIconsRegular.caretRight,
                size: 14,
                color: c.textFaint,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _raceTimeTipCard(
    BuildContext context,
    String distance,
    RecentBest best,
  ) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    final label = raceTimeDistanceLabel(distance);
    final saved = _timeFor(distance);
    final date = DateFormat('MMM d').format(best.date);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.chartAccent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.chartAccent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            saved == null
                ? 'Your run on $date included a $label in '
                      '${formatRaceTime(best.seconds)}. Use it as your $label '
                      'time?'
                : 'Your run on $date included a $label in '
                      '${formatRaceTime(best.seconds)}. That\'s faster than '
                      'your saved ${formatRaceTime(saved.seconds)}. Use it?',
            style: tt.bodySmall?.copyWith(color: c.textSecondary, height: 1.45),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _smallButton(
                context,
                key: const ValueKey('race-time-tip-use'),
                label: 'Use ${formatRaceTime(best.seconds)}',
                primary: true,
                onTap: () =>
                    _setRaceTime(distance, best.seconds, recordedAt: best.date),
              ),
              _smallButton(
                context,
                key: const ValueKey('race-time-tip-dismiss'),
                label: 'Dismiss',
                onTap: () => _dismissTip(distance, best.seconds),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _raceTimeGapCard(BuildContext context, RaceTimeGap gap) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    final weaker = gap.weaker;
    final weakerLabel = raceTimeDistanceLabel(weaker.distance);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.workoutTempo.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.workoutTempo.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "That's a big gap. Was your $weakerLabel a normal day?",
            style: tt.bodySmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'A ${formatRaceTime(gap.shorter.seconds)} '
            '${raceTimeDistanceLabel(gap.shorter.distance)} usually means about '
            'a ${formatRaceTime(gap.predictedLongerSeconds)} '
            '${raceTimeDistanceLabel(gap.longer.distance)}. You ran '
            '${formatRaceTime(gap.longer.seconds)}, which is ${gap.percent}% '
            '${gap.longerIsSlower ? 'slower' : 'faster'}.',
            style: tt.bodySmall?.copyWith(color: c.textSecondary, height: 1.45),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _smallButton(
                context,
                key: const ValueKey('gap-real'),
                label: 'Yes, it was real',
                primary: true,
                onTap: () => _answerGap(weaker, true),
              ),
              _smallButton(
                context,
                key: const ValueKey('gap-tough'),
                label: 'It was a tough day',
                onTap: () => _answerGap(weaker, false),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _smallButton(
    BuildContext context, {
    required Key key,
    required String label,
    required VoidCallback onTap,
    bool primary = false,
  }) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    return Tappable(
      key: key,
      onTap: onTap,
      semanticLabel: label,
      borderRadius: BorderRadius.circular(10),
      padding: EdgeInsets.zero,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: primary ? c.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: primary ? c.accent : c.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: tt.labelMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: primary ? c.onAccent : c.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _saveButton(BuildContext context) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    return Tappable(
      key: const Key('save-changes'),
      onTap: _isSaving ? null : _saveChanges,
      semanticLabel: _isSaving ? 'Saving' : 'Save Changes',
      minHeight: 52,
      borderRadius: BorderRadius.circular(12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _isSaving ? c.border : c.accent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: _isSaving
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: c.onAccent,
              ),
            )
          : Text(
              'Save Changes',
              style: tt.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: c.onAccent,
              ),
            ),
    );
  }

  Widget _dangerZone(BuildContext context) {
    final c = context.colors;
    final tt = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: c.danger.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.danger.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(PhosphorIconsRegular.warning, size: 16, color: c.danger),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'DANGER ZONE',
                  style: tt.labelSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: c.danger,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Removing your plan archives your current training schedule — '
            'it does not delete your past logged runs or activity history.',
            style: tt.bodySmall?.copyWith(color: c.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              key: const Key('remove-plan'),
              onPressed: _removing ? null : _confirmDeletePlan,
              style: OutlinedButton.styleFrom(
                foregroundColor: c.danger,
                side: BorderSide(color: c.danger),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: _removing
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.danger,
                      ),
                    )
                  : Text(
                      'Remove Plan',
                      style: tt.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: c.danger,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return PopScope(
      canPop: !_removing && (!_dirty || _isSaving),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _removing) return;
        final navigator = Navigator.of(context);
        if (await _confirmDiscard()) navigator.pop();
      },
      child: _scaffold(context, c),
    );
  }

  Widget _scaffold(BuildContext context, AppColors c) {
    return AmbientScaffold(
      // Glow runs behind the transparent header; the default SafeArea still
      // keeps content below it (Scaffold adds the bar height to the inset).
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          'Manage Plan',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            color: c.textPrimary,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
        centerTitle: false,
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: 'Back',
          icon: Icon(PhosphorIconsRegular.arrowLeft, color: c.textPrimary),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      // Save appears once there is something to save, and stays in reach.
      bottomNavigationBar: _dirty
          ? Container(
              color: c.background,
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 10),
              // A fixed height: the bar's slot is only height-limited by the whole
              // screen, and a centred button would grow to fill it.
              child: SafeArea(
                top: false,
                child: SizedBox(height: 52, child: _saveButton(context)),
              ),
            )
          : null,
      body: _loadFailed
          ? _loadErrorView(c)
          : _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_racePlan != null) ...[
                    _overviewCard(context),
                    const SizedBox(height: 28),
                  ],

                  // General fitness has no race distance to switch between;
                  // changing goal type goes through a re-plan instead.
                  if (!_isFitness) ...[
                    _sectionLabel(context, 'GOAL RACE'),
                    const SizedBox(height: 12),
                    _goalGrid(context),
                    const SizedBox(height: 28),
                  ],

                  _sectionLabel(context, _dateSectionLabel),
                  const SizedBox(height: 12),
                  _raceDateCard(context),

                  // An Intro walk/run plan paces from its own program, not
                  // from race times.
                  if (!isIntroGoal(_goalRace)) ...[
                    const SizedBox(height: 28),
                    _raceTimesSection(context),
                  ],

                  if (_trainingDays.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    _sectionLabel(context, 'PREFERRED LONG RUN DAY'),
                    const SizedBox(height: 12),
                    _longRunDaySelector(context),
                  ],

                  const SizedBox(height: 32),
                  _dangerZone(context),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }
}

/// Outline of an empty race-time row: there's a slot here, but nothing in it.
class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;

  const _DashedBorderPainter({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    for (final PathMetric metric in outline.computeMetrics()) {
      for (double d = 0; d < metric.length; d += 9) {
        canvas.drawPath(metric.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) =>
      old.color != color || old.radius != radius;
}

extension _FirstOrNull<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
