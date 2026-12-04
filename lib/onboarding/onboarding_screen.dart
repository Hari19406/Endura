import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/training_days_service.dart';
import '../../engines/planner/race_plan_builder.dart';
import '../../engines/config/archetype_envelope.dart';
import '../../engines/memory/engine_memory_service.dart';
import '../../engines/plan/plan_materialization_coordinator.dart';
import '../../engines/plan/plan_store.dart' show PlanSyncOutcome;
import '../../engines/plan/run_faster_targets.dart';
import '../../engines/plan/walk_run_program.dart';
import '../../models/race_plan.dart';
import '../../models/plan_config_state.dart';
import '../../engines/core/race_times.dart';
import '../../engines/core/vdot_calculator.dart';
import '../../services/profile_service.dart';
import '../../services/user_name_service.dart';
import '../../utils/unit_utils.dart';
import '../../services/analytics_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/ambient_scaffold.dart';
import 'onboarding_pages.dart';
import 'plan_reveal_data.dart';
import '../services/referral_service.dart';
import '../widgets/redeem_referral_code_sheet.dart';
import 'build_plan_steps.dart';
import 'free_trial_page.dart';
import 'plan_reveal_page.dart';
import 'general_fitness.dart';
import 'next_goal.dart';
import 'open_goals.dart';
import 'other_race_times.dart';
import 'plan_length_warning.dart';
import 'plan_runway.dart';
import 'race_details.dart';
import 'race_time_defaults.dart';
import 'recent_volume.dart';
import '../utils/database_service.dart';
import 'replan_vdot.dart';
import 'run_capability.dart';
import 'volume_guidance.dart';
import '../../models/training_phase.dart';

class EC {
  static const bg = Color(0xFF0D0D0D);
  static const surface = Color(0xFF1A1A1A);
  static const surface2 = Color(0xFF242424);
  static const border = Color(0xFF2E2E2E);
  static const textPrimary = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFF9A9A9A);
  static const muted = Color(0xFF555555);
  // Primary accent — named "teal" historically; now Night Ultra Hyper Violet
  // (matches AppColors.workoutTempo / dark heroGradientEnd family).
  static const teal = Color(0xFF8C52FF);
  static const tealDim = Color(0xFF5A34A6);
  static const red = Color(0xFFE84040);
  static const amber = Color(0xFFF0A800);
  static const violet = Color(0xFF7C6EF0);
  static const orange = Color(0xFFFF7A3D);
  static const white = Color(0xFFFFFFFF);
  static const black = Color(0xFF000000);

  /// Dimmed icon-background swatches paired with the accent foregrounds
  /// above (e.g. [tealBg] behind a [teal] icon). Named here instead of
  /// repeating the same literals across onboarding_pages.dart.
  static const tealBg = Color(0x268C52FF); // ~15% violet wash
  static const tealBgAlt = Color(0x408C52FF); // ~25% violet wash
  static const blueBg = Color(0xFF10202E);
  static const violetBg = Color(0xFF1E1040);
  static const redBg = Color(0xFF3D0000);
  static const orangeBg = Color(0xFF3D1A00);
  static const amberBg = Color(0xFF1A1400);
}

class ET {
  static const radius = 14.0;
  static const cardRadius = 16.0;
  static const borderWidth = 0.75;
  static const pagePad = EdgeInsets.symmetric(horizontal: 24);
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE ENUM — race-first onboarding
// ─────────────────────────────────────────────────────────────────────────────

enum OPage {
  goal, // "What are you training for?" — only Upcoming race is live
  raceDetails, // distance + race date + optional name (athlete-entered)
  experience, // race-type experience (this flow's own 5-level vocab)
  raceGoal, // what's the goal for this race (this flow's own vocab)
  targetTime, // shown only for pr / target_time goals
  weeklyVolume, // typical km/week → baseline weekly volume (every funnel)
  runsPerWeek, // slider + live plan preview
  dayPicker, // which days are free
  longRunDay, // long run day
  currentTime, // current race time -> vDOT
  planStart, // start today vs start next week
  review, // final plan overview
  buildPlan, // building animation
  welcome,
}

// ─────────────────────────────────────────────────────────────────────────────
// ENGINE BRIDGE
// The onboarding flow speaks its own vocabulary. The plan engine still speaks
// the legacy one (beginner/intermediate/advanced, structured/steady). These two
// helpers are the ONLY place the two vocabularies meet. Remove them when the
// engine is rebuilt to speak the new vocab natively.
// ─────────────────────────────────────────────────────────────────────────────

String _bridgeExperience(String? raceExperience) => switch (raceExperience) {
  'just_starting' => 'beginner',
  'early' => 'beginner',
  'regular' => 'intermediate',
  'seasoned' => 'advanced',
  'competitive' => 'advanced',
  _ => 'intermediate',
};

String _bridgeGoalIntent(String? raceGoal) => switch (raceGoal) {
  'pr' => 'structured',
  'target_time' => 'structured',
  'undecided' => 'structured',
  'finish' => 'steady',
  'enjoy' => 'steady',
  _ => 'structured',
};

// ─────────────────────────────────────────────────────────────────────────────
// SHELL
// ─────────────────────────────────────────────────────────────────────────────

class OnboardingScreen extends StatefulWidget {
  final VoidCallback onComplete;

  /// Post-plan re-onboarding (Home → "Start your next plan"): pre-fills the
  /// goal, experience, volume, days and fitness from the finished plan, keeps
  /// an earned VDOT, and tags a "Suggested next" goal. Still opens on the goal
  /// page, so any goal type can be picked.
  final bool shortenedMode;

  const OnboardingScreen({
    super.key,
    required this.onComplete,
    this.shortenedMode = false,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with TickerProviderStateMixin {
  final _ctrl = PageController();
  int _current = 0;
  bool _prefilledFromMemory = false;

  // ── Collected data ───────────────────────────────────────────────────────

  // Race (from raceDetails). The athlete enters it; there is no race id or
  // city any more (the race list and its presets were removed).
  DateTime? _raceDate;

  /// What the athlete typed in the optional name field.
  String? _raceNameTyped;

  /// Shown on the race-details page after a distance change cleared a date
  /// that is now too close for the new distance.
  String? _raceDateNotice;

  /// The race's display name: the typed one, or "March Half Marathon" from
  /// month + distance. Null outside the race funnel (first-timers and open
  /// goals have no race, only a synthetic plan end date).
  String? get _raceName {
    final goal = _goal;
    final date = _raceDate;
    if (goal == null || date == null || _isOpenGoal || _isFirstTimeRunner) {
      return null;
    }
    return resolvedRaceName(_raceNameTyped, goal, date);
  }

  // Goal distance key: '5k' | '10k' | 'half_marathon' | 'marathon'
  String? _goal;

  // Race-type experience — this flow's own vocab
  String? _experience;

  // Weekly-volume intake (clean km/week tiers → baseline weekly km directly)
  String? _weeklyVolumeTier;
  double _weeklyBaselineKm = 0;

  // Race goal — this flow's own vocab
  String? _raceGoal;
  int? _timeToBeatSec; // for 'pr'
  int? _targetFinishSec; // for 'target_time'

  /// Set when the athlete picks a "Train for your first …" goal. Forces the
  /// completion-focused path: experience → beginner, race goal → finish, no
  /// target-time step, baseline anchored to the distance's safe minimum, and
  /// the race-details / experience / race-goal pages skipped.
  bool _isFirstTimeRunner = false;

  /// Re-plan only: the goal-page row tagged "Suggested next".
  GoalOption? _suggestedNext;

  /// First-timer fitness intake. A first-timer has no race time at their goal
  /// distance, so the current-time page asks how long they can run nonstop
  /// ([_runCapability]) unless they opt into entering a recent shorter-race
  /// time ([_firstTimerHasTime]).
  RunCapability? _runCapability;
  bool _firstTimerHasTime = false;

  /// First-timer answering the run-time question rather than a time wheel.
  bool get _firstTimerCapabilityMode =>
      _isFirstTimeRunner && !_firstTimerHasTime;

  /// General fitness goal: no race, no race date — the athlete picks a block
  /// length instead. Race picker, race goal and target time are skipped.
  bool get _isFitness => isGeneralFitnessGoal(_goal);

  /// Run faster: no race, a mandatory baseline time, Q1 tempo + Q2 intervals.
  bool get _isRunFaster => isRunFasterGoal(_goal);

  /// Intro to running: a fixed 3-day walk/run program. Experience, weekly
  /// volume, runs per week, long-run day and current time are all skipped.
  bool get _isIntro => isIntroGoal(_goal);

  /// Any open-ended goal (no race, no race date, a chosen block length).
  bool get _isOpenGoal => isOpenGoal(_goal);

  /// Re-plan only: engine memory holds a VDOT earned from real evidence and the
  /// athlete has not typed a new time on this pass, so that VDOT wins over any
  /// capability estimate or restored/placeholder time. See [keepsEarnedVdot].
  bool get _keepEarnedVdot => keepsEarnedVdot(
    replanning: widget.shortenedMode,
    storedVdotProvisional: _vdotProvisional,
    newTimeEntered: _newTimeEntered,
  );

  /// The first-timer run-time answer actually seeds the VDOT (it never does
  /// when an earned VDOT is being kept).
  bool get _capabilityDrivesVdot =>
      _firstTimerCapabilityMode && !_keepEarnedVdot;

  // Training days
  int _runsPerWeek = 4;
  List<int> _selectedDays = TrainingDaysService.defaultsFor(4);
  int? _longRunDayIndex;

  // Current race time (vDOT inputs) — OPageBestTime uses 'half' not 'half_marathon'
  String _paceDistance = '5k';
  int _paceHours = 0;
  int _paceMinutes = 30;
  int _paceSeconds = 0;

  /// True once the athlete changes the time on the current-time page. Until
  /// then the distance's placeholder time is not evidence of fitness.
  bool _paceTouched = false;

  /// True once the athlete moves a time wheel on THIS pass. Unlike
  /// [_paceTouched] it is not set by a time restored from the last onboarding,
  /// which is older than the VDOT the engine has earned since.
  bool _newTimeEntered = false;

  /// Times the athlete really entered (or that came from a real stored
  /// result), per pace-distance key. A race time only means something at the
  /// distance it was run, so it is never carried across a distance change.
  final Map<String, ({int h, int m, int s})> _enteredTimes = {};

  /// Times at distances other than the wheel's (never the wheel's own).
  final Map<String, RaceTimeEntry> _otherTimes = {};

  /// The athlete's answers about the wheel's time, from the big-gap question.
  bool _mainExcluded = false;
  bool _mainConfirmed = false;
  DateTime? _mainRecordedAt;

  /// Offsets from the VDOT in engine memory, kept when an earned VDOT is.
  int _storedTempoOffset = 0;
  int _storedSpeedOffset = 0;

  /// What the last save decided, for the plan build that follows it.
  int _tempoOffset = 0;
  int _speedOffset = 0;

  /// Distances the current-time page offers this athlete.
  List<String> get _timeDistances => _isFirstTimeRunner
      ? firstTimerTimeDistances(_goal ?? '5k')
      : kRaceTimeDistances;

  RaceTimeEntry? get _mainTime {
    final seconds = _effectiveCurrentTimeSec;
    if (seconds <= 0) return null;
    return RaceTimeEntry(
      distance: _paceDistance,
      seconds: seconds,
      recordedAt: _mainRecordedAt,
      excluded: _mainExcluded,
      confirmed: _mainConfirmed,
    );
  }

  /// Times at other distances still on offer, shortest first.
  List<RaceTimeEntry> get _otherRaceTimes => [
    for (final d in _timeDistances)
      if (d != _paceDistance && _otherTimes[d] != null) _otherTimes[d]!,
  ];

  /// Every real time the athlete gave on the current-time page. Someone who
  /// isn't answering with a time (Intro, the first-timer run-time question)
  /// has none, whatever the page held before they switched.
  List<RaceTimeEntry> get _raceTimes {
    if (_isIntro || _firstTimerCapabilityMode) return const [];
    final times = [?_mainTime, ..._otherRaceTimes];
    // Paces need at least one time: removing the time they were kept against
    // brings a ruled-out one back.
    if (times.every((t) => t.excluded)) {
      return [for (final t in times) t.copyWith(excluded: false)];
    }
    return times;
  }

  /// The numbers the plan's paces come from.
  PaceSplit get _paceSplit {
    final (vdot, _) = _computeVdot();
    if (_keepEarnedVdot) {
      return PaceSplit.fromOffsets(
        vdot,
        tempoOffset: _storedTempoOffset,
        speedOffset: _storedSpeedOffset,
      );
    }
    return paceSplitFrom(_raceTimes) ?? PaceSplit.uniform(vdot);
  }

  /// Where the add-a-time sheet's wheel starts: what the athlete's fittest
  /// time predicts at that distance, or the distance's placeholder.
  int _suggestedSecondsFor(String distance) {
    final counted = countedRaceTimes(_raceTimes);
    if (counted.isEmpty) {
      final t = defaultRaceTimeFor(distance);
      return t.hours * 3600 + t.minutes * 60 + t.seconds;
    }
    final nearest = vdotNearestDistance(counted, distance)!;
    return secondsForVdot(nearest.toDouble(), raceTimeDistanceKm(distance));
  }

  void _saveOtherTime(String distance, int seconds) {
    setState(() {
      _otherTimes[distance] = RaceTimeEntry(
        distance: distance,
        seconds: seconds,
        recordedAt: DateTime.now(),
      );
      _newTimeEntered = true;
    });
  }

  void _removeOtherTime(String distance) {
    setState(() {
      _otherTimes.remove(distance);
      _newTimeEntered = true;
    });
  }

  /// The big-gap question: [real] keeps the weaker time and stops asking;
  /// otherwise it sets no paces.
  void _answerGap(bool real) {
    final gap = widestRaceTimeGap(_raceTimes);
    if (gap == null) return;
    final weaker = gap.weaker;
    setState(() {
      _newTimeEntered = true;
      if (weaker.distance == _paceDistance) {
        _mainConfirmed = real;
        _mainExcluded = !real;
      } else {
        _otherTimes[weaker.distance] = weaker.copyWith(
          confirmed: real,
          excluded: !real,
        );
      }
    });
  }

  /// Points the current-time page at [distanceKey]: the athlete's own time for
  /// that distance if they gave one, otherwise the distance's placeholder
  /// (provisional). Without this, a time typed or restored for one distance
  /// (say a 43:00 10K) stayed on screen after switching to Marathon.
  void _setPaceDistance(String distanceKey) {
    _paceDistance = distanceKey;
    _mainExcluded = false;
    _mainConfirmed = false;
    _mainRecordedAt = null;
    final entered = _enteredTimes[distanceKey];
    if (entered != null) {
      _paceHours = entered.h;
      _paceMinutes = entered.m;
      _paceSeconds = entered.s;
      _paceTouched = true;
    } else {
      final t = defaultRaceTimeFor(distanceKey);
      _paceHours = t.hours;
      _paceMinutes = t.minutes;
      _paceSeconds = t.seconds;
      _paceTouched = false;
    }
  }

  /// Records a wheel edit as a real time for the current distance.
  void _paceEdited() {
    _paceTouched = true;
    _newTimeEntered = true;
    _mainExcluded = false;
    _mainConfirmed = false;
    _mainRecordedAt = DateTime.now();
    _enteredTimes[_paceDistance] = (
      h: _paceHours,
      m: _paceMinutes,
      s: _paceSeconds,
    );
  }

  // Plan start
  DateTime _startDate = DateTime.now();
  int? _planWeeks;

  /// Ease weeks 1–4 in from ~75% volume. The plan-reveal fine-tune switch
  /// feeds this via [_tunedConfig]; this field is the pre-tune default.
  final bool _gradualStart = false;

  /// Set by the plan-reveal fine-tune sliders (weekly range, long-run range,
  /// runs/week, gradual start). Null until the athlete touches a control;
  /// `_saveAll` then builds the plan from these instead of the raw answers.
  PlanConfigState? _tunedConfig;

  /// The race-plan skeleton built in [_saveAll]. Held so the build screen's
  /// [_persistMaterializedPlan] can materialise + persist the full plan and
  /// await the result, rather than firing it off unawaited.
  RacePlan? _builtSkeleton;

  /// Weekly km of the plan [_persistMaterializedPlan] saved, for the free-trial
  /// graph. Null if nothing was materialised.
  List<double>? _savedPlanWeeklyKm;

  // Computed
  int _vdot = 40;
  bool _vdotProvisional = true;

  // ── Plan reveal ──────────────────────────────────────────────────────────
  // The projection is expensive enough that it must never be computed in
  // build(): WeekResolver logs a multi-line block per resolve() under assert,
  // and _buildPages() rebuilds every page every frame.
  PlanProjection? _projection;
  String? _projectionKey;
  bool _revealTracked = false;

  // Edit-and-return: set while the athlete is editing one answer from the
  // reveal and must bounce back to it. A flag, not a stack — the only return
  // target is the reveal, and there is no nested-edit case.
  bool _editReturn = false;
  PlanEditTarget? _editingTarget;
  String? _fingerprintAtEditStart;

  /// Set when runs-per-week actually changed during an edit, which is what
  /// wipes the selected days and long-run day. Without it, opening the row and
  /// changing nothing would still drag the athlete through two more pages.
  bool _daysResetDuringEdit = false;

  late AnimationController _loopCtrl;

  // ── Lifecycle ────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _loopCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2500),
    )..repeat();

    final now = DateTime.now();
    _startDate = DateTime(now.year, now.month, now.day);
    _longRunDayIndex = _defaultLongRunDay(_selectedDays);

    if (widget.shortenedMode) {
      _prefillFromExistingProfile();
    }

    // Welcome page greets by the athlete's current name.
    UserNameService.refresh().then((_) {
      if (mounted) setState(() {});
    });

    Analytics.onboardingStepViewed(_sequence.first.name, 0);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _loopCtrl.dispose();
    super.dispose();
  }

  /// Re-plan: replace the weekly volume typed in at first onboarding with
  /// what the athlete has actually run lately. Any failure (or too little
  /// data) leaves the saved tier untouched.
  Future<void> _prefillRecentVolume() async {
    try {
      final runs = await DatabaseService.instance.getAllRuns().timeout(
        const Duration(seconds: 5),
      );
      final km = recentWeeklyKm([
        for (final r in runs) (r.date, r.distanceKm),
      ], today: DateTime.now());
      if (km == null) return;
      final (tier, baselineKm) = OPageWeeklyVolume.tierForKm(
        km,
        minBaselineKm: OPageWeeklyVolume.minBaselineFor(_goal),
        maxBaselineKm: _isFirstTimeRunner
            ? OPageWeeklyVolume.firstTimerMaxBaselineKm
            : null,
      );
      _recentWeeklyKm = km;
      _weeklyVolumeTier = tier;
      _weeklyBaselineKm = baselineKm;
    } catch (e) {
      debugPrint('[Onboarding] recent volume unavailable: $e');
    }
  }

  Future<void> _prefillFromExistingProfile() async {
    if (_prefilledFromMemory) return;
    _prefilledFromMemory = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final memory = await EngineMemoryService().load();

      _experience = prefs.getString('race_experience');
      _raceGoal = prefs.getString('race_goal');

      final paceMin = prefs.getInt('pace_minutes');
      final paceSec = prefs.getInt('pace_seconds') ?? 0;
      _vdot = memory.vdotScore;
      _vdotProvisional = memory.vdotIsProvisional;
      // A stored time only counts as evidence if it produced a real VDOT; a
      // stored placeholder is not restored (the distance default replaces it).
      // `vdot_is_provisional` is written only by onboarding, so it says whether
      // the time saved with it was real. Engine memory alone is not enough: a
      // first-timer's memory turns non-provisional from their runs while the
      // saved pace fields still hold the wheel's placeholder.
      final storedTimeWasReal = prefs.getBool('vdot_is_provisional') != true;
      if (paceMin != null && !memory.vdotIsProvisional && storedTimeWasReal) {
        final dist = prefs.getString('pace_distance') ?? '5k';
        _enteredTimes[dist] = (
          h: prefs.getInt('pace_hours') ?? 0,
          m: paceMin,
          s: paceSec,
        );
        _setPaceDistance(dist);
      }

      // Times at other distances, and any answers about them. A time for the
      // wheel's distance is the wheel's, and is the newest record of it.
      _storedTempoOffset = memory.tempoVdotOffset;
      _storedSpeedOffset = memory.speedVdotOffset;
      for (final t in memory.raceTimes) {
        if (t.distance != _paceDistance) {
          _otherTimes[t.distance] = t;
          continue;
        }
        _enteredTimes[t.distance] = (
          h: t.seconds ~/ 3600,
          m: (t.seconds % 3600) ~/ 60,
          s: t.seconds % 60,
        );
        _setPaceDistance(t.distance);
        _mainExcluded = t.excluded;
        _mainConfirmed = t.confirmed;
        _mainRecordedAt = t.recordedAt;
      }

      final storedDays = await TrainingDaysService.load();
      if (storedDays != null && storedDays.isNotEmpty) {
        _selectedDays = storedDays;
        _runsPerWeek = storedDays.length;
        // Not marked as touched: a re-plan recommends again from today's
        // base, capped relative to this.
        _previousRunsPerWeek = storedDays.length;
      }
      _longRunDayIndex =
          prefs.getInt('long_run_day_index') ?? memory.longRunDayIndex;

      final savedTier = prefs.getString('weekly_volume_tier');
      final savedBaseline = prefs.getDouble('weekly_baseline_km');
      if (savedTier != null && savedTier.isNotEmpty) {
        _weeklyVolumeTier = savedTier;
        _weeklyBaselineKm = savedBaseline ?? _weeklyBaselineKm;
      }

      _isFirstTimeRunner = prefs.getBool('is_first_time_runner') ?? false;
      await _prefillRecentVolume();
      // Re-plan opens on the goal page: highlight the goal just finished and
      // tag the natural next one. Race distances also pre-select the race
      // details distance (the date stays blank: it is a new race).
      final lastGoal = prefs.getString('goal_race');
      if (lastGoal != null &&
          (kRaceDistances.contains(lastGoal) || isOpenGoal(lastGoal))) {
        _goal = lastGoal;
      }
      _suggestedNext = suggestedNextGoal(lastGoal);
      _runCapability = RunCapability.fromKey(prefs.getString('run_capability'));
      // A first-timer who last gave a real time (no run-time answer) lands
      // back on the time wheel showing it. So does one whose VDOT has since
      // been earned from real runs: asking "how long can you run?" from
      // scratch would pretend Max knows nothing, and the answer could no
      // longer change the VDOT anyway (see _keepEarnedVdot).
      _firstTimerHasTime =
          _isFirstTimeRunner &&
          (!memory.vdotIsProvisional ||
              (_runCapability == null && _enteredTimes.isNotEmpty));

      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('[Onboarding] Prefill error: $e');
    }
  }

  // ── Navigation ───────────────────────────────────────────────────────────

  /// Every run, first-time or re-plan, starts on the goal page. A re-plan
  /// used to open on race details, which forced Intro graduates, General
  /// fitness and Run faster athletes into a race; it now keeps every answer
  /// pre-filled and lets the athlete pick any goal (see [_suggestedNext]).
  static const _sequence = OPage.values;

  int get _total => _sequence.length;
  OPage get _currentPage => _sequence[_current];

  bool get _needsTargetTime => _raceGoal == 'pr' || _raceGoal == 'target_time';

  /// Pages the wizard walks past without stopping. `targetTime` is skipped
  /// unless the race goal needs it; a first-time runner has already answered
  /// (implicitly) the race-details, experience, weekly-volume and race-goal
  /// questions, so those are skipped too.
  bool _isSkipped(OPage p) {
    if (p == OPage.targetTime && !_needsTargetTime) return true;
    // Open-ended goals (General fitness, Run faster, Intro) have no race: no
    // race to pick, no race goal, no target.
    if (_isOpenGoal &&
        (p == OPage.raceDetails ||
            p == OPage.raceGoal ||
            p == OPage.targetTime)) {
      return true;
    }
    // Intro to running is a fixed walk/run program for absolute beginners:
    // no experience or volume to ask about, a set 3 sessions a week, no long
    // run and no time to enter.
    if (_isIntro &&
        (p == OPage.experience ||
            p == OPage.weeklyVolume ||
            p == OPage.runsPerWeek ||
            p == OPage.longRunDay ||
            p == OPage.currentTime)) {
      return true;
    }
    if (_isFirstTimeRunner &&
        (p == OPage.raceDetails ||
            p == OPage.experience ||
            p == OPage.raceGoal)) {
      return true;
    }
    return false;
  }

  bool get _showTopBar =>
      _currentPage != OPage.buildPlan && _currentPage != OPage.welcome;

  bool get _showBottom => _pageHasBottomBar(_currentPage);

  // Hold the bar full while editing — otherwise tapping "Edit" on the reveal
  // visibly rewinds progress, which reads as losing your place.
  double get _progress =>
      _editReturn ? 1.0 : 0.05 + (_current / max(1, _total - 1)) * 0.95;

  int _indexOf(OPage page) => _sequence.indexOf(page);

  // Update _current (and everything gated on it — chrome, haptics, analytics)
  // only AFTER the page-turn animation has fully settled, never mid-flight.
  // Belt-and-suspenders alongside the fixed-shape Column below (see the
  // comment on the Column's `children` in build()): that fix is what actually
  // keeps the PageView's Element — and therefore _ctrl's ScrollPosition —
  // alive across every navigation; this just avoids also flipping
  // _showTopBar/_showBottom while animateToPage's scroll activity is still
  // active, in case that timing ever matters on some future layout.
  /// True once the athlete picked a frequency themselves (or it was restored
  /// from a saved plan) — from then on the coach recommendation never
  /// overwrites it.
  bool _runsPerWeekTouched = false;

  /// Re-plan only: the finished plan's runs per week. The recommendation is
  /// re-applied on a re-plan (not locked to this) but climbs at most
  /// [kReplanMaxStepUpDays] above it.
  int? _previousRunsPerWeek;

  /// Re-plan only: weekly km measured from the last few weeks of runs, when
  /// there is enough of it. Pre-selects the weekly-volume tier.
  double? _recentWeeklyKm;

  /// Landing on the frequency page pre-selects the coach's recommendation for
  /// this goal + base, unless the athlete already chose a number.
  void _applyRecommendedRunsIfUntouched(int index) {
    if (_sequence[index] != OPage.runsPerWeek || _runsPerWeekTouched) return;
    final rec = VolumeGuidance.resolve(
      goal: _goal ?? '5k',
      experienceBridged: _bridgeExperience(_experience),
      baselineWeeklyKm: _baselineWeeklyKm,
      selectedRuns: _runsPerWeek,
      isFirstTimer: _isFirstTimeRunner,
      previousRuns: _previousRunsPerWeek,
    ).recommendedRuns;
    // Same count as the restored plan → its weekdays stay as they were.
    if (rec == _runsPerWeek) return;
    setState(() {
      _runsPerWeek = rec;
      _selectedDays = TrainingDaysService.defaultsFor(rec);
      _longRunDayIndex = _defaultLongRunDay(_selectedDays);
    });
  }

  Future<void> _animateTo(int index) async {
    if (index < 0 || index >= _total || _navigating) return;
    _applyRecommendedRunsIfUntouched(index);
    _navigating = true;
    try {
      await _slideTo(index);
    } finally {
      _navigating = false;
    }
    if (!mounted) return;
    _finishNavigation(index);
  }

  bool _navigating = false;

  /// Always a single-page slide in the direction of travel. Skipped pages are
  /// jumped over first (invisibly), so a multi-page hop never sweeps through
  /// the pages in between.
  Future<void> _slideTo(int index) async {
    if (_ctrl.hasClients && (index - _current).abs() > 1) {
      _ctrl.jumpToPage(index > _current ? index - 1 : index + 1);
    }
    await _ctrl.animateToPage(
      index,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeInOut,
    );
  }

  void _finishNavigation(int index) {
    setState(() => _current = index);
    HapticFeedback.selectionClick();
    Analytics.onboardingStepViewed(_sequence[index].name, index);
    // Kept here too (on top of _next()'s pre-fetch) — fingerprint-memoized so
    // a second call is a no-op. The edit round-trip's return to OPage.review
    // goes through _jumpTo(), which pre-fetches there itself; this just keeps
    // the normal forward path covered.
    if (_sequence[index] == OPage.review) _ensureProjection();
  }

  /// Instant page swap — no scroll through the pages in between.
  ///
  /// Used for the edit round-trip from the plan reveal: the target intake
  /// screen can be a dozen pages back, and `animateToPage` would whip
  /// backward across every one of them (dizzying). `jumpToPage` cuts
  /// straight there. The PageView already uses NeverScrollableScrollPhysics,
  /// so there is no in-between state to preserve. Runs the same post-jump
  /// bookkeeping as [_animateTo].
  void _jumpTo(int index) {
    if (index < 0 || index >= _total) return;
    // Only ever invoked from a user tap on the mounted reveal, so the PageView
    // is on screen and `_ctrl` has a position — but guard anyway: jumpToPage
    // throws synchronously if the controller has no clients, and swallowing a
    // stray call is better than taking down the frame.
    if (_ctrl.hasClients) {
      _ctrl.jumpToPage(index);
    }
    if (!mounted) return;
    setState(() => _current = index);
    HapticFeedback.selectionClick();
    Analytics.onboardingStepViewed(_sequence[index].name, index);
    if (_sequence[index] == OPage.review) _ensureProjection();
  }

  void _goToInstant(OPage page) => _jumpTo(_indexOf(page));

  /// Jump to the question that owns a receipt row, remembering to come back.
  void _startEdit(PlanEditTarget target) {
    final page = _pageForEditTarget(target);
    if (_indexOf(page) < 0) return;
    setState(() {
      _editReturn = true;
      _editingTarget = target;
      _fingerprintAtEditStart = _projectionKey;
    });
    _goToInstant(page);
  }

  OPage _pageForEditTarget(PlanEditTarget target) => switch (target) {
    // Distance, date and name are all edited on the race-details page.
    PlanEditTarget.race => OPage.raceDetails,
    PlanEditTarget.goal => OPage.raceGoal,
    PlanEditTarget.runsPerWeek => OPage.runsPerWeek,
    PlanEditTarget.trainingDays => OPage.dayPicker,
    PlanEditTarget.longRunDay => OPage.longRunDay,
    PlanEditTarget.currentTime => OPage.currentTime,
    PlanEditTarget.planStart => OPage.planStart,
  };

  OPage _pageForFollowUp(PlanEditFollowUp followUp) => switch (followUp) {
    PlanEditFollowUp.targetTime => OPage.targetTime,
    PlanEditFollowUp.trainingDays => OPage.dayPicker,
    PlanEditFollowUp.longRunDay => OPage.longRunDay,
    PlanEditFollowUp.planStart => OPage.planStart,
  };

  /// Returns to the reveal, unless the edit invalidated a downstream answer
  /// that has to be re-confirmed first.
  void _resumeFromEdit() {
    // Evaluate against the page just finished, not where the edit began — a
    // chained edit passes through several pages before returning.
    final edited =
        _editTargetForPage(_currentPage) ??
        _editingTarget ??
        PlanEditTarget.runsPerWeek;

    final followUp = planEditFollowUp(
      edited: edited,
      raceGoal: _raceGoal,
      timeToBeatSec: _timeToBeatSec,
      targetFinishSec: _targetFinishSec,
      needsTargetTime: _needsTargetTime,
      longRunDayIndex: _longRunDayIndex,
      daysNeedConfirming: _daysResetDuringEdit,
      planStartNeedsConfirming: _planWeeks == null,
    );

    if (followUp != null) {
      _goToInstant(_pageForFollowUp(followUp));
      return;
    }

    _ensureProjection();
    final row = _editingTarget?.name ?? 'unknown';
    Analytics.planRevealEditReturned(
      row: row,
      changed: _projectionKey != _fingerprintAtEditStart,
    );
    _clearEditState();
    _goToInstant(OPage.review);
  }

  void _clearEditState() {
    setState(() {
      _editReturn = false;
      _editingTarget = null;
      _fingerprintAtEditStart = null;
      _daysResetDuringEdit = false;
    });
  }

  /// Which edit a given page represents, so the chain can be evaluated against
  /// the page the athlete actually just finished rather than where they began.
  PlanEditTarget? _editTargetForPage(OPage page) => switch (page) {
    OPage.raceDetails => PlanEditTarget.race,
    OPage.raceGoal => PlanEditTarget.goal,
    OPage.runsPerWeek => PlanEditTarget.runsPerWeek,
    OPage.dayPicker => PlanEditTarget.trainingDays,
    OPage.longRunDay => PlanEditTarget.longRunDay,
    OPage.currentTime => PlanEditTarget.currentTime,
    OPage.planStart => PlanEditTarget.planStart,
    _ => null,
  };

  /// A half marathon or marathon needs an existing base. If the athlete had
  /// picked a lower weekly-volume tier (e.g. 0 km for a 10K) and then changed
  /// distance, lift the selection to the distance's lowest allowed tier.
  void _clampBaselineToGoal() {
    if (_weeklyVolumeTier == null) return;
    final min = OPageWeeklyVolume.minBaselineFor(_goal);
    if (_weeklyBaselineKm >= min) return;
    final (key, km) = OPageWeeklyVolume.lowestTierFor(_goal);
    _weeklyVolumeTier = key;
    _weeklyBaselineKm = km;
  }

  /// The athlete tapped a "Train for your first …" option on the goal page.
  /// Lock in the completion-focused path and advance — `_isSkipped` then walks
  /// the wizard past race-details / experience / race-goal.
  void _selectFirstTimer(String distanceKey) {
    setState(() {
      // An open-goal block length (8/12/16 …) is not a first-timer runway.
      if (_isOpenGoal) _planWeeks = null;
      _goal = distanceKey;
      _isFirstTimeRunner = true;
      // First timer ⇒ new to the distance. Force the beginner archetype (the
      // engine already routes beginners to threshold-only quality — no VO2 max
      // or hard intervals) and a "just finish" race goal (no target-time step).
      _experience = 'just_starting';
      // A first-timer can't have run 40+ km weeks — drop a stale higher tier.
      if (_weeklyBaselineKm > OPageWeeklyVolume.firstTimerMaxBaselineKm) {
        _weeklyVolumeTier = null;
        _weeklyBaselineKm = 0;
      }
      _raceGoal = 'finish';
      _timeToBeatSec = null;
      _targetFinishSec = null;
      // No specific race — the plan builder falls back to a synthetic race
      // date from the chosen start + plan length.
      _raceNameTyped = null;
      _raceDateNotice = null;
      _raceDate = null;
      // A first-timer can only give a time for a distance shorter than the
      // goal, so point the wheel at the longest of those.
      final allowed = firstTimerTimeDistances(distanceKey);
      final paceDist = _paceDistFor(distanceKey);
      _setPaceDistance(allowed.contains(paceDist) ? paceDist : allowed.last);
      _clampBaselineToGoal();
    });
    Analytics.onboardingStepViewed('goal_first_timer_$distanceKey', _current);
    _next();
  }

  /// The athlete tapped "General fitness" on the goal page. No race and no race
  /// date: `_isSkipped` walks past race details, race goal and target time,
  /// and the plan-start page offers block lengths instead of a race runway.
  void _selectGeneralFitness() {
    setState(() {
      _goal = kGeneralFitnessGoal;
      _isFirstTimeRunner = false;
      _firstTimerHasTime = false;
      _raceGoal = null;
      _timeToBeatSec = null;
      _targetFinishSec = null;
      _raceNameTyped = null;
      _raceDateNotice = null;
      _raceDate = null;
      // A length picked for another goal (e.g. an 18-week first marathon) is
      // not one of the fitness options — make the athlete choose again.
      _planWeeks = null;
      _clampBaselineToGoal();
    });
    Analytics.onboardingStepViewed('goal_general_fitness', _current);
    _next();
  }

  /// The athlete tapped "Run faster". Same no-race path as General fitness,
  /// but the current-time page is mandatory (every session pace scales from
  /// it) and the plan books Q1 tempo + Q2 intervals.
  void _selectRunFaster() {
    setState(() {
      _goal = kRunFasterGoalKey;
      _isFirstTimeRunner = false;
      _firstTimerHasTime = false;
      _raceGoal = null;
      _timeToBeatSec = null;
      _targetFinishSec = null;
      _raceNameTyped = null;
      _raceDateNotice = null;
      _raceDate = null;
      _planWeeks = null;
      _clampBaselineToGoal();
    });
    Analytics.onboardingStepViewed('goal_run_faster', _current);
    _next();
  }

  /// The athlete tapped "Intro to running": an absolute beginner on a fixed
  /// walk/run program, three sessions a week.
  void _selectIntro() {
    setState(() {
      _goal = kIntroGoalKey;
      _isFirstTimeRunner = false;
      _firstTimerHasTime = false;
      _experience = 'just_starting';
      _weeklyVolumeTier = null;
      _weeklyBaselineKm = 0;
      _raceGoal = null;
      _timeToBeatSec = null;
      _targetFinishSec = null;
      _raceNameTyped = null;
      _raceDateNotice = null;
      _raceDate = null;
      _planWeeks = null;
      _runsPerWeek = kIntroRunsPerWeek;
      _selectedDays = TrainingDaysService.defaultsFor(kIntroRunsPerWeek);
      _longRunDayIndex = _defaultLongRunDay(_selectedDays);
    });
    Analytics.onboardingStepViewed('goal_intro', _current);
    _next();
  }

  void _next() {
    final race = _raceDate;
    if (_currentPage == OPage.raceDetails && race != null && _goal != null) {
      Analytics.onboardingRaceDetails(
        distance: _goal!,
        weeksOut: weeksAway(race, _today),
        hasName: (_raceNameTyped?.trim() ?? '').isNotEmpty,
      );
    }
    if (_currentPage == OPage.currentTime && _isFirstTimeRunner) {
      Analytics.onboardingFirstTimerFitness(
        goal: _goal ?? '5k',
        answer: _firstTimerCapabilityMode
            ? (_runCapability?.key ?? 'none')
            : 'time_$_paceDistance',
      );
    }
    if (_editReturn) {
      _resumeFromEdit();
      return;
    }
    int next = _current + 1;
    while (next < _total && _isSkipped(_sequence[next])) {
      next++;
    }
    // Have the projection ready before the slide finishes, so the reveal never
    // flashes its skeleton.
    if (next < _total && _sequence[next] == OPage.review) _ensureProjection();
    _animateTo(next);
  }

  void _prev() {
    // Backing out of an edit abandons it and returns to the reveal rather than
    // walking backwards through the questionnaire.
    if (_editReturn) {
      _clearEditState();
      _goToInstant(OPage.review);
      return;
    }
    int prev = _current - 1;
    while (prev >= 0 && _isSkipped(_sequence[prev])) {
      prev--;
    }
    if (prev < 0) {
      // First page: leave the flow if it was pushed as a route (e.g. from
      // Home). During first-run onboarding it is the root, so there's nowhere
      // to go back to.
      if (Navigator.of(context).canPop()) _leave();
      return;
    }
    _animateTo(prev);
  }

  /// True when the flow was pushed on top of the app (re-plan from Home),
  /// not shown as the first-run root.
  bool get _isPushed => Navigator.of(context).canPop();

  /// Close / back-from-first-page. After a couple of answers, asks before
  /// throwing them away.
  Future<void> _leave() async {
    if (_current >= 2) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: EC.surface,
          title: const Text(
            'Discard your answers?',
            style: TextStyle(color: EC.textPrimary),
          ),
          content: const Text(
            "Your current plan stays as it is. You'll start these questions "
            'again next time.',
            style: TextStyle(color: EC.textSecondary),
          ),
          actions: [
            TextButton(
              key: const Key('onboarding-keep-going'),
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text(
                'Keep going',
                style: TextStyle(color: EC.textPrimary),
              ),
            ),
            TextButton(
              key: const Key('onboarding-discard'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Discard', style: TextStyle(color: EC.red)),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  /// System back (Android button / iOS swipe): previous question, never
  /// "close everything". Ignored while the plan is being built and saved.
  void _onSystemBack(bool didPop, Object? _) {
    if (didPop) return;
    if (_currentPage == OPage.buildPlan) return;
    _prev();
  }

  // ── Plan projection ──────────────────────────────────────────────────────

  /// Weekly baseline the plan is seeded from — the chosen weekly-volume tier's
  /// km, straight through (VolumeModel floors a 0 up to min-viable). Shared by
  /// the reveal and by _saveAll so the curve the athlete approves is the plan
  /// they get. Falls back to a rough estimate only if the tier is unanswered.
  ///
  /// First-time runners skip the weekly-volume question, so their baseline is
  /// anchored to the safe minimum of the distance's [RaceArchetypeEnvelope] —
  /// the gentlest honest starting point for the ramp.
  double get _baselineWeeklyKm {
    // Intro to running starts from zero; the walk/run program sets the load.
    if (_isIntro) return 0;
    if (_isFirstTimeRunner && _weeklyVolumeTier == null) {
      final dist = PlanMaterializationCoordinator.raceDistanceFrom(
        _goal ?? '5k',
      );
      return RaceArchetypeEnvelope.of(dist).baselineKm.min;
    }
    return _weeklyVolumeTier != null ? _weeklyBaselineKm : _runsPerWeek * 8.0;
  }

  OnboardingAnswers _buildAnswers() {
    final goalRace = _goal ?? '5k';
    final (vdot, provisional) = _computeVdot();
    final split = _paceSplit;
    return OnboardingAnswers(
      goal: goalRace,
      raceName: _raceName,
      raceDate:
          _raceDate ?? _startDate.add(Duration(days: _effectivePlanWeeks * 7)),
      experienceRaw: _experience ?? 'regular',
      experienceBridged: _bridgeExperience(_experience),
      raceGoalRaw: _isOpenGoal ? null : _raceGoal,
      timeToBeatSec: _timeToBeatSec,
      targetFinishSec: _targetFinishSec,
      baselineWeeklyKm: _baselineWeeklyKm,
      runsPerWeek: _runsPerWeek,
      selectedDays: _selectedDays,
      longRunDayIndex: _longRunDayIndex,
      paceDistance: _paceDistance,
      paceDistanceKm: _paceDistanceKm,
      currentTimeSec: _effectiveCurrentTimeSec,
      startDate: _startDate,
      planWeeks: _planDurationWeeks,
      vdot: vdot,
      vdotProvisional: provisional,
      tempoVdotOffset: split.tempoOffset,
      speedVdotOffset: split.speedOffset,
      raceTimes: _raceTimes,
      isFirstTimer: _isFirstTimeRunner,
      runCapability: _capabilityDrivesVdot ? _runCapability?.key : null,
    );
  }

  /// The build screen's checklist, from the same answers + projection the
  /// reveal showed, with any fine-tune slider values applied on top.
  List<String> _buildPlanSteps() {
    final tuned = _isIntro ? null : _tunedConfig;
    return buildPlanSteps(
      _buildAnswers(),
      _projection,
      useMiles: UnitUtils.useMilesNotifier.value,
      tunedRunsPerWeek: tuned?.runsPerWeek,
      tunedMinWeeklyKm: tuned?.weeklyVolumeRange.start,
      tunedPeakWeeklyKm: tuned?.weeklyVolumeRange.end,
      gradualStart: tuned?.gradualStart ?? _gradualStart,
    );
  }

  /// Recomputes the projection only when an answer actually changed.
  void _ensureProjection() {
    final answers = _buildAnswers();
    if (_projectionKey == answers.fingerprint && _projection != null) return;

    PlanProjection? projection;
    try {
      projection = PlanProjection.build(answers);
    } catch (e) {
      // Degrade to a receipt-only reveal rather than crashing the last screen
      // of onboarding. _saveAll guards the same builder call the same way.
      debugPrint('[PlanReveal] projection failed: $e');
      projection = null;
    }

    setState(() {
      _projection = projection;
      _projectionKey = answers.fingerprint;
    });

    if (projection != null && !_revealTracked) {
      _revealTracked = true;
      Analytics.planRevealViewed(
        goal: answers.goal,
        planWeeks: projection.weeks.length,
        peakWeeklyKm: projection.peakWeeklyKm,
        runsPerWeek: answers.runsPerWeek,
      );
    }
  }

  // ── Validation ───────────────────────────────────────────────────────────

  bool get _canContinue {
    switch (_currentPage) {
      case OPage.goal:
        return false; // auto-advances on tap; no Continue button
      case OPage.raceDetails:
        final goal = _goal;
        final date = _raceDate;
        return goal != null &&
            kRaceDistances.contains(goal) &&
            date != null &&
            raceDateInWindow(goal, date, _today);
      case OPage.experience:
        return _experience != null;
      case OPage.weeklyVolume:
        return _weeklyVolumeTier != null;
      case OPage.raceGoal:
        return _raceGoal != null;
      case OPage.targetTime:
        return _raceGoal == 'pr'
            ? _timeToBeatSec != null
            : _targetFinishSec != null;
      case OPage.runsPerWeek:
        return true;
      case OPage.dayPicker:
        return _selectedDays.length == _runsPerWeek;
      case OPage.longRunDay:
        return _longRunDayIndex != null;
      case OPage.currentTime:
        if (_firstTimerCapabilityMode) return _runCapability != null;
        // Run faster: the wheel's placeholder is not a time. Continue stays
        // off until the athlete has moved a wheel for the current distance
        // (switching distance resets this, see _setPaceDistance).
        if (_isRunFaster && !_paceTouched) return false;
        return _paceMinutes > 0 || _paceHours > 0;
      case OPage.planStart:
        return _planWeeks != null;
      case OPage.review:
      case OPage.buildPlan:
      case OPage.welcome:
        return false;
    }
  }

  // ── Distance helpers ─────────────────────────────────────────────────────

  /// Goal key -> OPageBestTime's distance key ('half' vs 'half_marathon').
  static String _paceDistFor(String? goal) => switch (goal) {
    '10k' => '10k',
    'half_marathon' => 'half',
    'marathon' => 'marathon',
    _ => '5k',
  };

  double get _paceDistanceKm => switch (_paceDistance) {
    '10k' => 10.0,
    'half' => 21.0975,
    'marathon' => 42.195,
    _ => 5.0,
  };

  int get _currentTimeSec =>
      _paceHours * 3600 + _paceMinutes * 60 + _paceSeconds;

  /// Welcome-summary line for a first-timer: their run-time answer, or the
  /// shorter-race time they entered ("From your 28:30 5K").
  String? get _firstTimerFitnessSummary {
    if (!_isFirstTimeRunner) return null;
    if (_keepEarnedVdot) return 'vDOT $_vdot from your training';
    if (_firstTimerCapabilityMode) return _runCapability?.summary;
    if (!_paceTouched) return null;
    final h = _paceHours, m = _paceMinutes.toString().padLeft(2, '0');
    final s = _paceSeconds.toString().padLeft(2, '0');
    final time = h > 0 ? '$h:$m:$s' : '$_paceMinutes:$s';
    final dist = switch (_paceDistance) {
      '10k' => '10K',
      'half' => 'half',
      'marathon' => 'marathon',
      _ => '5K',
    };
    return 'From your $time $dist';
  }

  // ── Plan-start options ───────────────────────────────────────────────────

  /// Sensible long-run-day default: keep the current pick if it's still
  /// available, otherwise prefer the weekend, otherwise the latest day in the
  /// week. Pre-answering this (rather than leaving it null) means the athlete
  /// arrives at the page with a real choice already made, matching the
  /// pre-checked-everything pattern the rest of onboarding follows.
  int? _defaultLongRunDay(List<int> days, {int? current}) {
    if (days.isEmpty) return null;
    if (current != null && days.contains(current)) return current;
    if (days.contains(5)) return 5; // Saturday
    if (days.contains(6)) return 6; // Sunday
    final sorted = [...days]..sort();
    return sorted.last;
  }

  // ── Runway ───────────────────────────────────────────────────────────────

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  int get _weeksToRace {
    final race = _raceDate;
    if (race == null) return _effectivePlanWeeks;
    return max(0, race.difference(_today).inDays ~/ 7);
  }

  PlanRunway get _runway =>
      PlanRunway.resolve(goal: _goal ?? '5k', weeksAvailable: _weeksToRace);

  /// Race-details page: the athlete picked a distance. A date that is now too
  /// close for the new distance (a marathon needs 8 weeks, a 5K 4) is cleared
  /// with a note rather than kept as an impossible plan.
  void _setRaceDistance(String distance) {
    setState(() {
      final changed = _goal != distance;
      // Entering a race makes this a race plan. Matters on a re-plan, where
      // this is the first page and a former first-timer's saved flag would
      // otherwise skip the experience / race-goal questions and re-apply
      // their old run-time estimate.
      _isFirstTimeRunner = false;
      _firstTimerHasTime = false;
      _goal = distance;
      _raceDateNotice = dateClearedNotice(distance, _raceDate, _today);
      if (_raceDateNotice != null) {
        _raceDate = null;
        _planWeeks = null;
      }
      if (changed) {
        // A target time belongs to one distance.
        _timeToBeatSec = null;
        _targetFinishSec = null;
      }
      _clampBaselineToGoal();
      // Point the current-time wheel at the race distance, unless the athlete
      // typed a time on this pass (an edit from the reveal must not throw
      // away their 10K time because the race became a half). A time merely
      // restored on a re-plan does not count; the wheel still moves, and
      // the restored time stays on its own distance's pill.
      if (!_newTimeEntered) _setPaceDistance(_paceDistFor(distance));
    });
  }

  /// Race-details page: the athlete picked a date (always inside the window;
  /// the date picker offers nothing else). A new date changes the plan-start
  /// options, so any earlier start pick is dropped.
  void _setRaceDate(DateTime date) {
    setState(() {
      _isFirstTimeRunner = false;
      _firstTimerHasTime = false;
      final day = DateTime(date.year, date.month, date.day);
      if (_raceDate != day) _planWeeks = null;
      _raceDate = day;
      _raceDateNotice = null;
    });
  }

  List<PlanStartOption> _planStartOptions() {
    final today = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    // Open-ended goals (no race at all): the block length is the choice.
    final openGoal = openGoalFor(_goal);
    if (openGoal != null) {
      return [
        for (final w in openGoal.planWeeks)
          PlanStartOption(startDate: today, weeks: w, isToday: true),
      ];
    }
    // First marathon (no race date): the runway itself is the choice — 16, 18
    // or 20 weeks from today.
    if (_raceDate == null && _goal == 'marathon') {
      return [
        for (final w in const [16, 18, 20])
          PlanStartOption(startDate: today, weeks: w, isToday: true),
      ];
    }
    final race = _raceDate ?? today.add(Duration(days: _defaultPlanWeeks * 7));

    // Real week counts. The old `max(4, …)` floor showed "4 wk" for a closer
    // race; the race-details date window now keeps today's option at or above
    // the distance minimum.
    int weeksBetween(DateTime from) =>
        max(1, race.difference(from).inDays ~/ 7);

    // Next Monday strictly after today.
    final daysToMon = (8 - today.weekday) % 7 == 0
        ? 7
        : (8 - today.weekday) % 7;
    final nextMon = today.add(Duration(days: daysToMon));

    final wToday = weeksBetween(today);
    var wMon = weeksBetween(nextMon);
    if (wMon >= wToday) wMon = wToday - 1;

    return [
      PlanStartOption(startDate: today, weeks: wToday, isToday: true),
      // Starting next Monday must still leave the distance's minimum build.
      if (wMon >= PlanRunway.minimumFor(_goal ?? '5k'))
        PlanStartOption(startDate: nextMon, weeks: wMon, isToday: false),
    ];
  }

  // ── vDOT computation ─────────────────────────────────────────────────────

  /// Current-time input that counts as evidence. Anyone who never touched the
  /// page is still on the placeholder, so it counts as 0 — in every funnel.
  /// A first-timer on the run-time question has no time at all, even if they
  /// touched the wheel before switching back.
  int get _effectiveCurrentTimeSec =>
      _paceTouched && !_firstTimerCapabilityMode ? _currentTimeSec : 0;

  /// The VDOT the reveal/plan will use right now, and whether it is only a
  /// placeholder estimate. Exposed so tests can assert the provisional flag.
  @visibleForTesting
  ({int vdot, bool provisional}) get debugVdot {
    final (v, p) = _computeVdot();
    return (vdot: v, provisional: p);
  }

  (int, bool) _computeVdot() {
    // Re-plan with an earned VDOT and no new time typed: keep it. Checked
    // FIRST — the capability branch below used to run before it and reset a
    // first-timer who had climbed to vDOT 36 back to their old 30–34 estimate.
    if (_keepEarnedVdot) return (_vdot, false);
    // Intro to running: no time to derive one from. Engine memory keeps the
    // global floor (30, provisional); the walk/run program paces from its own
    // sub-30 beginner VDOT (IntroPacing), so the floor is untouched.
    if (_isIntro) return (IntroPacing.globalFloor, true);
    // First-timer without a time: a conservative estimate from how long they
    // can run nonstop, always provisional so their first runs correct it.
    if (_firstTimerCapabilityMode) {
      return (_runCapability?.vdot ?? RunCapability.under10.vdot, true);
    }
    // One time gives the same number as always; with more, this is the one
    // easy and long runs come from (see race_times.dart).
    final split = paceSplitFrom(_raceTimes);
    if (split != null) return (split.endurance, false);
    if (_effectiveCurrentTimeSec == 0 && !_paceTouched) {
      return (fallbackVdotFor(_paceDistance), true);
    }
    return (_vdot, _vdotProvisional);
  }

  /// Default synthetic build length when there's no race date: a first
  /// marathon needs 16 weeks, everything else 12.
  int get _defaultPlanWeeks => _goal == 'marathon' ? 16 : 12;

  int get _effectivePlanWeeks => _planWeeks ?? _defaultPlanWeeks;

  /// The macrocycle length handed to the generator + reveal + saved profile.
  /// Race goals derive it from the race date; fitness goals (no `_raceDate`)
  /// use the chosen plan-duration weeks. Always clamped to the 3–20 window.
  int get _planDurationWeeks => PlanConfigState.deriveDurationWeeks(
    raceDate: _raceDate,
    startDate: _startDate,
    sliderWeeks: _effectivePlanWeeks,
  );

  /// A racer's PR / target time that needs far more fitness gain than this
  /// plan length typically delivers. Shown on the plan-start page, before the
  /// reveal and build. Null for open goals, "finish" goals and placeholder
  /// fitness (nothing real to compare against).
  PlanLengthWarning? get _targetGapWarning {
    if (_isOpenGoal) return null;
    final targetSec = switch (_raceGoal) {
      'pr' => _timeToBeatSec,
      'target_time' => _targetFinishSec,
      _ => null,
    };
    final (vdot, provisional) = _computeVdot();
    return targetGapWarning(
      goal: _goal ?? '5k',
      targetSec: targetSec,
      // A goal is judged against the time nearest its own distance: a 5K
      // target isn't less realistic because the athlete's marathon is slow.
      currentVdot: vdotNearestDistance(_raceTimes, _goal ?? '5k') ?? vdot,
      currentVdotProvisional: provisional,
      experienceBridged: _bridgeExperience(_experience),
      weeks: _planDurationWeeks,
    );
  }

  // ── Save & complete ──────────────────────────────────────────────────────

  Future<void> _saveAll() async {
    final (vdot, provisional) = _computeVdot();
    final split = _paceSplit;
    _vdot = vdot;
    _vdotProvisional = provisional;
    _tempoOffset = split.tempoOffset;
    _speedOffset = split.speedOffset;

    // Apply the plan-reveal fine-tune sliders, if the athlete touched them.
    // runsPerWeek can move off the day set they picked — regenerate an evenly
    // spread set so the schedule still lines up.
    // Intro plans have no tunable volume (the reveal hides the controls).
    final tuned = _isIntro ? null : _tunedConfig;
    if (tuned != null && tuned.runsPerWeek != _runsPerWeek) {
      _runsPerWeek = tuned.runsPerWeek;
      _selectedDays = spreadTrainingDays(tuned.runsPerWeek, _longRunDayIndex);
    }

    // Same getter the reveal uses, so the curve the athlete approved is the
    // plan that actually gets saved. The tuned floor wins when present.
    final double effectiveBaselineKm =
        tuned?.weeklyVolumeRange.start ?? _baselineWeeklyKm;

    final goalRace = _goal ?? '5k';
    final exp = _bridgeExperience(_experience);
    // General fitness and Intro are the "light" intent; Run faster is
    // structured (tempo + intervals).
    final intent = _isFitness || _isIntro
        ? 'steady'
        : _isRunFaster
        ? 'structured'
        : _bridgeGoalIntent(_raceGoal);
    final raceDate =
        _raceDate ?? _startDate.add(Duration(days: _effectivePlanWeeks * 7));

    try {
      final prefs = await SharedPreferences.getInstance();

      // ── Race + goal ────────────────────────────────────────────────────
      await prefs.setString('goal_race', goalRace);
      await prefs.setString('experience_level', exp);
      await prefs.setString('goal_intent', intent);

      // New-vocab values (source of truth going forward)
      if (_experience != null) {
        await prefs.setString('race_experience', _experience!);
      }
      // Every race answer is written OR cleared, so a re-plan never inherits
      // the previous plan's race, race goal or target (ManagePlan still reads
      // target_finish_seconds / time_to_beat_seconds for its fingerprint).
      final raceGoal = _isOpenGoal ? null : _raceGoal;
      if (raceGoal != null) {
        await prefs.setString('race_goal', raceGoal);
      } else {
        await prefs.remove('race_goal');
      }
      if (_raceName != null) {
        await prefs.setString('race_name', _raceName!);
      } else {
        await prefs.remove('race_name');
      }
      // Races are athlete-entered now: there is no listed-race id or city.
      // Clear any left over from a plan built on the old race list. Racer vs
      // first-timer copy keys off `is_first_time_runner` (false here).
      await prefs.remove('race_id');
      await prefs.remove('race_city');
      if (_timeToBeatSec != null) {
        await prefs.setInt('time_to_beat_seconds', _timeToBeatSec!);
      } else {
        await prefs.remove('time_to_beat_seconds');
      }
      if (_targetFinishSec != null) {
        await prefs.setInt('target_finish_seconds', _targetFinishSec!);
      } else {
        await prefs.remove('target_finish_seconds');
      }
      await prefs.setString('weekly_volume_tier', _weeklyVolumeTier ?? '');
      await prefs.setDouble('weekly_baseline_km', _weeklyBaselineKm);
      await prefs.setBool('is_first_time_runner', _isFirstTimeRunner);
      // Only an answer that actually seeded this plan's VDOT is kept; an
      // estimate overridden by an earned VDOT must not resurface next re-plan.
      if (_capabilityDrivesVdot && _runCapability != null) {
        await prefs.setString('run_capability', _runCapability!.key);
      } else {
        await prefs.remove('run_capability');
      }

      // ── Schedule ───────────────────────────────────────────────────────
      await prefs.setInt('runs_per_week', _runsPerWeek);
      await TrainingDaysService.save(_selectedDays);
      if (_longRunDayIndex != null) {
        await prefs.setInt('long_run_day_index', _longRunDayIndex!);
      }

      // ── Timeline ───────────────────────────────────────────────────────
      await prefs.setString('race_date', raceDate.toIso8601String());
      if (_planWeeks != null) await prefs.setInt('plan_weeks', _planWeeks!);
      await prefs.setString('plan_start_date', _startDate.toIso8601String());

      // ── vDOT inputs ────────────────────────────────────────────────────
      await prefs.setString('pace_distance', _paceDistance);
      await prefs.setInt('pace_hours', _paceHours);
      await prefs.setInt('pace_minutes', _paceMinutes);
      await prefs.setInt('pace_seconds', _paceSeconds);

      await prefs.setDouble('weekly_mileage_km', effectiveBaselineKm);
      await prefs.setInt('vdot_score', _vdot);
      await prefs.setBool('vdot_is_provisional', _vdotProvisional);

      // ── Engine memory ──────────────────────────────────────────────────
      final memService = EngineMemoryService();
      final mem = await memService.load();
      await memService.save(
        mem.copyWith(
          vdotScore: _vdot,
          vdotIsProvisional: _vdotProvisional,
          tempoVdotOffset: _tempoOffset,
          speedVdotOffset: _speedOffset,
          raceTimes: _keepEarnedVdot
              ? mem.raceTimes
              : [
                  for (final t in _raceTimes)
                    t.copyWith(recordedAt: t.recordedAt ?? DateTime.now()),
                ],
          longRunDayIndex: _longRunDayIndex,
          baselineWeeklyKm: effectiveBaselineKm,
          previousWeekTargetKm: effectiveBaselineKm,
          firstRunDate: _startDate,
          clearPlanCompletedAt: true,
          isInMaintenance: false,
          currentPhase: TrainingPhase.base,
        ),
      );

      // ── Race plan ──────────────────────────────────────────────────────
      try {
        final plan = RacePlanBuilder.build(
          currentWeeklyKm: effectiveBaselineKm,
          goalRace: goalRace,
          raceDate: raceDate,
          experienceLevel: exp,
          // Goal-branch length: race goals derive weeks from the race date,
          // fitness goals use the chosen plan-duration slider — both clamped
          // to 3–20 by PlanConfigState.deriveDurationWeeks.
          durationWeeks: _planDurationWeeks,
          gradualStart: tuned?.gradualStart ?? _gradualStart,
          peakWeeklyKmOverride: tuned?.weeklyVolumeRange.end,
          peakLongRunKmOverride: tuned?.longRunRange.end,
          runsPerWeek: _runsPerWeek,
        );
        await EngineMemoryService().saveRacePlan(plan);
        Analytics.planCreated(goal: goalRace, level: exp);

        // Hand the skeleton to the build screen, which materialises + persists
        // the full plan (local cache + Supabase) and awaits the write so it can
        // show a retry if only the on-device copy landed. See
        // [_persistMaterializedPlan].
        _builtSkeleton = plan;
      } catch (e) {
        _builtSkeleton = null;
        debugPrint('[Onboarding] Race plan error: $e');
      }

      // ── Supabase profile — name/gender/dob dropped from this flow ───────
      await ProfileService.instance.saveProfile(
        UserProfile(
          firstName: null,
          gender: null,
          dob: null,
          goal: goalRace,
          runsPerWeek: _runsPerWeek,
          trainingDays: _selectedDays,
          paceDistance: _paceDistance,
          paceHours: _paceHours,
          paceMinutes: _paceMinutes,
          paceSeconds: _paceSeconds,
          raceDate: raceDate,
          useMetric: true,
          baselineWeeklyKm: effectiveBaselineKm,
          planStartDate: _startDate,
          planWeeks: _planWeeks,
          vdotScore: _vdot,
          vdotIsProvisional: _vdotProvisional,
          experienceLevel: exp,
          goalIntent: intent,
          longRunDayIndex: _longRunDayIndex,
        ),
      );

      await Analytics.onboardingCompleted(
        goal: goalRace,
        level: exp,
        runsPerWeek: _runsPerWeek,
        planWeeks: _planDurationWeeks,
      );
    } catch (e) {
      debugPrint('[Onboarding] Save error: $e');
    }
  }

  /// Materialise the full plan from the skeleton [_saveAll] built and persist it
  /// (local cache + Supabase), awaiting the cloud write so the build screen can
  /// offer a retry when only the on-device copy landed.
  ///
  /// Returns:
  ///   * [PlanSyncOutcome.syncedRemote]  — local + Supabase both written
  ///   * [PlanSyncOutcome.savedNoRemote] — local written, no signed-in user to
  ///     sync to (or the skeleton was never built); not retry-worthy
  ///   * [PlanSyncOutcome.savedLocalOnly] — local written, cloud push failed or
  ///     timed out; the build screen surfaces a retry
  Future<PlanSyncOutcome> _persistMaterializedPlan() async {
    _savedPlanWeeklyKm = null;
    final skeleton = _builtSkeleton;
    if (skeleton == null) return PlanSyncOutcome.savedNoRemote;

    final goalRace = _goal ?? '5k';
    final exp = _bridgeExperience(_experience);
    try {
      final result = await PlanMaterializationCoordinator.instance
          .buildAndPersist(
            skeleton: skeleton,
            trainingDayIndices: _selectedDays,
            longRunDayIndex: _longRunDayIndex,
            goalRace: goalRace,
            experienceLevel: exp,
            vdot: _vdot,
            tempoVdotOffset: _tempoOffset,
            speedVdotOffset: _speedOffset,
            goalTimeSeconds: _targetFinishSec ?? _timeToBeatSec,
          )
          .timeout(const Duration(seconds: 20));
      _savedPlanWeeklyKm = [for (final w in result.plan.weeks) w.targetKm];
      final mem = await EngineMemoryService().load();
      // Local only — the engine memory was already cloud-synced by _saveAll;
      // these three fields ride the next natural save.
      await EngineMemoryService().save(
        mem.copyWith(
          materializedPlanId: result.plan.planId,
          sessionProgress: result.plan.sessionProgress,
          ladderPositions: result.plan.ladderState,
        ),
        syncToCloud: false,
      );
      debugPrint(
        '[Onboarding] Plan materialised: ${result.plan.planId} '
        '(${result.sync.name})',
      );
      return result.sync;
    } on TimeoutException {
      debugPrint('[Onboarding] Materialisation timed out — local copy only');
      return PlanSyncOutcome.savedLocalOnly;
    } catch (e) {
      // An engine failure here won't clear on retry and the runtime still
      // materialises on demand later, so don't trap the user behind a retry.
      debugPrint('[Onboarding] Materialisation error (non-fatal): $e');
      return PlanSyncOutcome.savedNoRemote;
    }
  }

  // ── Build ────────────────────────────────────────────────────────────────

  // Onboarding is a deliberately fixed-dark surface (EC.* tokens, white text),
  // so its subtree is pinned to the dark theme — otherwise AmbientScaffold
  // would paint a light base under white text when the app is in light mode.
  static final ThemeData _darkTheme = AppTheme.dark;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _darkTheme,
      child: PopScope(
        canPop: !_isPushed && _current == 0 && !_editReturn,
        onPopInvokedWithResult: _onSystemBack,
        child: AmbientScaffold(
          body: Column(
            // IMPORTANT: the top-bar and bottom-bar slots below are ALWAYS
            // present as Column children — never `if (...) Widget(...)` in this
            // list. Column/Flex reconciles children positionally: when an item
            // is conditionally added or removed, every sibling after it shifts
            // index, so Flutter compares the WRONG old/new widgets at each
            // position and — since PageView sits at a different index whenever
            // the bars toggle — tears down and recreates its Element instead of
            // updating it in place. That destroys the PageView's ScrollPosition
            // along with it, silently resetting it to page 0 on the very
            // transition that's supposed to land on the next question. Keeping
            // a fixed 3-slot shape (top bar, PageView, bottom bar) and toggling
            // only each slot's INTERNAL content preserves the PageView's
            // Element — and therefore _ctrl's scroll position — across every
            // navigation.
            children: [
              _TopBarSlot(
                visible: _showTopBar,
                progress: _progress,
                onBack: () {
                  HapticFeedback.lightImpact();
                  _prev();
                },
                // ✕ only when re-planning from the app; first-run has nowhere
                // to close to.
                onClose: _isPushed
                    ? () {
                        HapticFeedback.lightImpact();
                        _leave();
                      }
                    : null,
              ),

              // The bottom bar floats over the pages. Each page reserves its
              // height so nothing sits behind it, except the ones that scroll
              // under it (see [_scrollsUnderBottomBar]).
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: PageView(
                        controller: _ctrl,
                        physics: const NeverScrollableScrollPhysics(),
                        children: _buildPages(),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _BottomBarSlot(
                        visible: _showBottom,
                        enabled: _canContinue,
                        label: _editReturn ? 'Back to plan' : 'Continue',
                        onPressed: _next,
                        fadeBehind: _scrollsUnderBottomBar(_currentPage),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Page builder ─────────────────────────────────────────────────────────

  List<Widget> _buildPages() {
    final previewVdot = _computeVdot();
    return _sequence.map((page) {
      final inset = _pageHasBottomBar(page) && !_scrollsUnderBottomBar(page)
          ? kOnboardingBottomBarHeight
          : 0.0;
      return Padding(
        padding: EdgeInsets.only(bottom: inset),
        child: _buildPage(page, previewVdot),
      );
    }).toList();
  }

  bool _pageHasBottomBar(OPage page) =>
      page != OPage.goal &&
      page != OPage.review &&
      page != OPage.buildPlan &&
      page != OPage.welcome;

  /// The time-entry page grows with the times added to it, so it scrolls with
  /// Continue floating over it instead of squeezing into the space above.
  bool _scrollsUnderBottomBar(OPage page) =>
      page == OPage.currentTime && !_firstTimerCapabilityMode;

  bool _referralApplied = false;

  /// Null hides the link: re-plans, once a code is applied, and off Android.
  VoidCallback? get _referralLinkAction =>
      widget.shortenedMode ||
          _referralApplied ||
          !referralsAvailableOnThisPlatform
      ? null
      : _openReferralCode;

  Future<void> _openReferralCode() async {
    final redeemed = await showRedeemReferralCodeSheet(context);
    if (!redeemed || !mounted) return;
    setState(() => _referralApplied = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Code applied. Your free Endura Pro is on the way."),
      ),
    );
  }

  Widget _buildPage(OPage page, (int, bool) previewVdot) {
    return switch (page) {
      OPage.goal => OPageGoal(
        selected: _goal,
        isFirstTimer: _isFirstTimeRunner,
        suggested: _suggestedNext,
        onOpenRaceFunnel: () {
          // Re-entering the race funnel abandons a prior first-timer or
          // General-fitness pick (race details sets the distance).
          if (_isFirstTimeRunner) setState(() => _isFirstTimeRunner = false);
          if (_isOpenGoal) {
            setState(() {
              _goal = null;
              _planWeeks = null;
            });
          }
          _next();
        },
        onSelectFirstTimer: _selectFirstTimer,
        onSelectGeneralFitness: _selectGeneralFitness,
        onSelectRunFaster: _selectRunFaster,
        onSelectIntro: _selectIntro,
        onHaveReferralCode: _referralLinkAction,
      ),

      OPage.raceDetails => OPageRaceDetails(
        // A first-timer's or open goal's distance is not a race pick.
        distance: kRaceDistances.contains(_goal) && !_isFirstTimeRunner
            ? _goal
            : null,
        raceDate: _raceDate,
        raceName: _raceNameTyped,
        dateNotice: _raceDateNotice,
        onDistance: _setRaceDistance,
        onDate: _setRaceDate,
        onName: (v) => setState(() => _raceNameTyped = v),
      ),

      OPage.experience => OPageExperience(
        selected: _experience,
        goal: _goal ?? '5k',
        onSelect: (v) => setState(() => _experience = v),
      ),

      OPage.weeklyVolume => OPageWeeklyVolume(
        selectedKey: _weeklyVolumeTier,
        goal: _goal,
        recentWeeklyKm: _recentWeeklyKm,
        minBaselineKm: OPageWeeklyVolume.minBaselineFor(_goal),
        maxBaselineKm: _isFirstTimeRunner
            ? OPageWeeklyVolume.firstTimerMaxBaselineKm
            : null,
        onSelect: (tierKey, baselineKm) => setState(() {
          _weeklyVolumeTier = tierKey;
          _weeklyBaselineKm = baselineKm;
        }),
      ),

      OPage.raceGoal => OPageRaceGoal(
        selected: _raceGoal,
        goal: _goal ?? '5k',
        onSelect: (v) => setState(() {
          _raceGoal = v;
          if (v != 'pr') _timeToBeatSec = null;
          if (v != 'target_time') _targetFinishSec = null;
        }),
      ),

      OPage.targetTime => OPageTargetTime(
        mode: _raceGoal == 'pr' ? TargetTimeMode.beat : TargetTimeMode.finish,
        goal: _goal ?? '5k',
        seconds: _raceGoal == 'pr' ? _timeToBeatSec : _targetFinishSec,
        onChanged: (s) => setState(() {
          if (_raceGoal == 'pr') {
            _timeToBeatSec = s;
          } else {
            _targetFinishSec = s;
          }
        }),
      ),

      OPage.runsPerWeek => OPageRunsPerWeek(
        runsPerWeek: _runsPerWeek,
        baselineWeeklyKm: _baselineWeeklyKm,
        goal: _goal ?? '5k',
        experienceBridged: _bridgeExperience(_experience),
        isFirstTimer: _isFirstTimeRunner,
        previousRunsPerWeek: _previousRunsPerWeek,
        onChanged: (n) => setState(() {
          _runsPerWeekTouched = true;
          _runsPerWeek = n;
          _selectedDays = TrainingDaysService.defaultsFor(n);
          _longRunDayIndex = _defaultLongRunDay(_selectedDays);
          if (_editReturn) _daysResetDuringEdit = true;
        }),
      ),

      OPage.dayPicker => OPageDayPicker(
        runsPerWeek: _runsPerWeek,
        selectedDays: _selectedDays,
        onChanged: (days) => setState(() {
          _selectedDays = days;
          _longRunDayIndex = _defaultLongRunDay(
            days,
            current: _longRunDayIndex,
          );
        }),
      ),

      OPage.longRunDay => OPageLongRunDay(
        availableDays: _selectedDays,
        selectedDayIndex: _longRunDayIndex,
        onSelect: (i) => setState(() => _longRunDayIndex = i),
      ),

      OPage.currentTime when _firstTimerCapabilityMode => OPageRunCapability(
        selected: _runCapability,
        timeDistances: firstTimerTimeDistances(_goal ?? '5k'),
        onSelect: (c) => setState(() => _runCapability = c),
        onHaveTime: () => setState(() {
          _firstTimerHasTime = true;
          final allowed = firstTimerTimeDistances(_goal ?? '5k');
          if (!allowed.contains(_paceDistance)) _setPaceDistance(allowed.last);
        }),
      ),

      OPage.currentTime => OPageBestTime(
        distances: _timeDistances,
        takenDistances: {for (final t in _otherRaceTimes) t.distance},
        bottomInset: kOnboardingBottomBarHeight + 16,
        otherTimes: OtherRaceTimes(
          mainTime: _mainTime,
          distances: _timeDistances,
          others: _otherRaceTimes,
          gap: widestRaceTimeGap(_raceTimes),
          suggestSeconds: _suggestedSecondsFor,
          onSaved: _saveOtherTime,
          onRemoved: _removeOtherTime,
          onGapAnswered: _answerGap,
        ),
        onNoTime: _isFirstTimeRunner
            ? () => setState(() => _firstTimerHasTime = false)
            : null,
        generalFitness: _isFitness,
        requireTime: _isRunFaster,
        timeEntered: _paceTouched,
        // Re-plan with an earned VDOT: say so, rather than pretend the wheel
        // is the only thing we know about the athlete.
        note: _keepEarnedVdot
            ? 'We already have your current fitness from your training '
                  '(vDOT $_vdot). Only change this if you have raced since.'
            : null,
        distance: _paceDistance,
        hours: _paceHours,
        minutes: _paceMinutes,
        seconds: _paceSeconds,
        onDistChanged: (v) => setState(() => _setPaceDistance(v)),
        onHoursChanged: (v) => setState(() {
          _paceHours = v;
          _paceEdited();
        }),
        onMinsChanged: (v) => setState(() {
          _paceMinutes = v;
          _paceEdited();
        }),
        onSecsChanged: (v) => setState(() {
          _paceSeconds = v;
          _paceEdited();
        }),
      ),

      OPage.planStart => OPagePlanStart(
        options: _planStartOptions(),
        selectedStart: _planWeeks == null ? null : _startDate,
        selectedWeeks: _planWeeks,
        runway: _runway,
        goal: _goal ?? '5k',
        raceName: _raceName,
        raceDate: _raceDate,
        extraWarnings: [?_targetGapWarning],
        onSelect: (opt) => setState(() {
          _startDate = opt.startDate;
          _planWeeks = opt.weeks;
        }),
      ),

      OPage.review => OPagePlanReveal(
        answers: _buildAnswers(),
        projection: _projection,
        onEdit: _startEdit,
        onGenerate: _next,
        initialConfig: _tunedConfig,
        onConfigChanged: (c) => _tunedConfig = c,
      ),

      OPage.buildPlan => OPageBuildPlan(
        headline: buildPlanHeadline(_buildAnswers()),
        steps: _buildPlanSteps(),
        onComplete: () async {
          await _saveAll();
          final outcome = await _persistMaterializedPlan();
          // Only a failed cloud sync is retry-worthy — a local-only save with
          // no signed-in user (savedNoRemote) is expected and proceeds.
          final ok = outcome != PlanSyncOutcome.savedLocalOnly;
          if (ok && mounted) _next();
          return ok;
        },
        onContinueAnyway: () {
          // The plan is already in the local cache; the cloud copy rides the
          // next natural sync. Let the user into the app.
          if (mounted) _next();
        },
      ),

      OPage.welcome => OPageWelcome(
        firstName: UserNameService.displayOrFallback,
        goal: _goal ?? '5k',
        // The summary projects from the time on the wheel, so with several
        // times it names that time's fitness, not the easy-run number.
        vdot: countedRaceTimes(_raceTimes).length > 1
            ? _mainTime?.vdot ?? previewVdot.$1
            : previewVdot.$1,
        planWeeks: _planDurationWeeks,
        experienceLevel: _bridgeExperience(_experience),
        // The time on the page — the athlete's own, or the distance's
        // placeholder. Not `_effectiveCurrentTimeSec`, which is 0 for a
        // placeholder and left the summary at "--:--" and "+0s".
        currentTimeSec: _currentTimeSec,
        timeIsEstimate: !_paceTouched,
        paceDistanceKm: _paceDistanceKm,
        runsPerWeek: _runsPerWeek,
        baselineWeeklyKm: _baselineWeeklyKm,
        raceDate: _raceDate,
        isFirstTimer: _isFirstTimeRunner,
        fitnessSummary: _firstTimerFitnessSummary,
        isGeneralFitness: _isFitness,
        openGoal: openGoalFor(_goal),
        onContinue: kFreeTrialPageEnabled ? _openFreeTrial : widget.onComplete,
        onHaveReferralCode: _referralLinkAction,
      ),
    };
  }

  /// Welcome → free-trial page (pick a plan + buy, or dismiss) → into the
  /// app. Only reachable while [kFreeTrialPageEnabled] is on.
  Future<void> _openFreeTrial() async {
    final weeks = _planDurationWeeks;
    final raceName = _raceName;
    // The plan that was actually saved, fine-tune sliders included. The reveal's
    // projection is only the fallback for a failed materialise.
    final weeklyKm =
        _savedPlanWeeklyKm ??
        [for (final w in _projection?.weeks ?? const []) w.effectiveKm];
    final useMiles = UnitUtils.useMilesNotifier.value;
    final summary = [
      '$_runsPerWeek runs a week',
      if (weeklyKm.isNotEmpty)
        'peaks at ${UnitUtils.displayDistance(weeklyKm.reduce(max), useMiles).round()} '
            '${UnitUtils.unitLabel(useMiles)}',
      if (_longRunDayIndex != null)
        'long runs ${fullDayName(_longRunDayIndex!)}s',
    ].join(' · ');
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FreeTrialScreen(
          title: raceName == null
              ? 'Your $weeks-week plan'
              : '$weeks weeks to the $raceName',
          summary: summary,
          weeklyKm: weeklyKm,
        ),
      ),
    );
    widget.onComplete();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CHROME SLOTS
//
// Always present as Column children (see build()'s comment on why) — each
// renders SizedBox.shrink() when hidden, so the visual result is identical to
// the old `if (...) Widget(...)` approach (zero height, nothing drawn) while
// keeping the Column's children list a constant length and order.
// ─────────────────────────────────────────────────────────────────────────────

class _TopBarSlot extends StatelessWidget {
  final bool visible;
  final double progress;
  final VoidCallback onBack;
  final VoidCallback? onClose;

  const _TopBarSlot({
    required this.visible,
    required this.progress,
    required this.onBack,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Row(
        children: [
          IconButton(
            key: const Key('onboarding-back'),
            tooltip: 'Back',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onBack,
            icon: const Icon(
              PhosphorIconsRegular.caretLeft,
              size: 20,
              color: EC.textSecondary,
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 3,
                  backgroundColor: EC.surface2,
                  valueColor: const AlwaysStoppedAnimation(EC.teal),
                ),
              ),
            ),
          ),
          onClose == null
              ? const SizedBox(width: 48)
              : IconButton(
                  key: const Key('onboarding-close'),
                  tooltip: 'Close',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: onClose,
                  icon: const Icon(
                    PhosphorIconsRegular.x,
                    size: 20,
                    color: EC.textSecondary,
                  ),
                ),
        ],
      ),
    );
  }
}

/// Height of [_BottomBarSlot]: pages reserve it, or scroll under it.
const double kOnboardingBottomBarHeight = 96;

class _BottomBarSlot extends StatelessWidget {
  final bool visible;
  final bool enabled;
  final String label;
  final VoidCallback onPressed;

  /// Content scrolls under this page's button, so fade it out behind it.
  final bool fadeBehind;

  const _BottomBarSlot({
    required this.visible,
    required this.enabled,
    required this.label,
    required this.onPressed,
    this.fadeBehind = false,
  });

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final button = Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
      child: SizedBox(
        width: double.infinity,
        height: 56,
        child: ElevatedButton(
          onPressed: enabled ? onPressed : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: EC.teal,
            foregroundColor: EC.black,
            disabledBackgroundColor: EC.surface2,
            disabledForegroundColor: EC.muted,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(ET.radius),
            ),
          ),
          child: Text(
            label,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
    if (!fadeBehind) return button;
    // The fade ignores touches: a drag starting on it still scrolls the page.
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [EC.bg.withValues(alpha: 0), EC.bg],
                  stops: const [0, 0.35],
                ),
              ),
            ),
          ),
        ),
        button,
      ],
    );
  }
}
