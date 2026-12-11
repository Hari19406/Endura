import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:latlong2/latlong.dart';
import '../services/profile_service.dart';
import '../utils/database_service.dart';
import '../engines/runtime/engine_runtime.dart';
import '../engines/runtime/work_pace_calculator.dart';
import '../engines/pace_trend_calculator.dart';
import '../services/coach_message_builder.dart' as message;
import '../services/cloud_sync_service.dart';
import '../engines/config/workout_template_library.dart';
import '../engines/config/archetype_table.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../engines/memory/engine_memory_service.dart';
import '../engines/plan/plan_store.dart';
import '../engines/plan/week_projection_service.dart';
import '../engines/plan/workout_rules.dart';
import '../models/scheduled_workout_context.dart';
import '../engines/plan/workout_resolver.dart';
import '../engines/core/pace_table.dart';
import '../engines/core/vdot_calculator.dart';
import '../services/training_days_service.dart';
import '../utils/stats.dart' show RunHistory;
import '../engines/daily/dynamic_scaler.dart';
import '../models/race_plan.dart';
import '../models/training_phase.dart';
import '../theme/app_colors.dart';
import '../config/map_config.dart';
import '../utils/run_title.dart';
import '../utils/unit_utils.dart';
import '../utils/workout_type_style.dart';
import '../widgets/run_share_card.dart';
import '../widgets/run_title_field.dart';
import '../widgets/run_photos_section.dart';
import '../utils/map_tile_support.dart';
import '../utils/plan_goal_copy.dart';
import '../engines/plan/walk_run_program.dart' show isIntroGoal;
import '../widgets/map_attribution.dart';
import '../widgets/route_endpoint_markers.dart';
import 'route_map_fullscreen_screen.dart';
import '../widgets/stats/stats_card.dart' show StatsPalette;
import '../widgets/glass_card.dart';
import '../widgets/ambient_scaffold.dart';
import '../utils/calorie_estimate.dart';

class RunSummaryScreen extends StatefulWidget {
  final double distanceKm;
  final int durationSeconds;
  final String averagePace;
  final List<LatLng> routePoints;
  final DateTime runDate;
  final int warmupDurationSeconds;
  final int cooldownDurationSeconds;
  final VoidCallback onDone;
  final VoidCallback onDiscard;
  final message.CoachMessage? activeCoachMessage;
  final bool isFreeRun;

  /// True when this run was started from a scheduled plan workout and has just
  /// been linked onto that plan day (MaterializedDay.completion written).
  final bool scheduledWorkoutLinked;

  /// Plan week the linked workout belonged to, for the confirmation chip.
  final int? scheduledWeekNumber;

  /// The plan slot this run fulfilled, when started from a scheduled workout.
  /// Used to attach RPE to the plan day and to derive the expected pace fed to
  /// the engine's vDOT calibration.
  final ScheduledWorkoutContext? scheduledContext;

  /// The title the run was saved with, pre-filled into the editable title
  /// field. Falls back to a computed default (planned workout name, or time of
  /// day for a free run) when the caller doesn't have one.
  final String? initialTitle;

  /// Local row id of this run when its save succeeded. Discard, title, effort
  /// and photos act on this id only — never on "the newest run".
  final int? savedRunId;

  /// Set when the run should have been saved but the save failed: the
  /// summary shows a "Not saved" banner whose Retry calls this (same run
  /// data). Returns the new row id, or null if it failed again.
  final Future<int?> Function()? onRetrySave;

  const RunSummaryScreen({
    super.key,
    required this.distanceKm,
    required this.durationSeconds,
    required this.averagePace,
    required this.routePoints,
    required this.runDate,
    this.warmupDurationSeconds = 0,
    this.cooldownDurationSeconds = 0,
    required this.onDone,
    required this.onDiscard,
    this.activeCoachMessage,
    this.isFreeRun = false,
    this.scheduledWorkoutLinked = false,
    this.scheduledWeekNumber,
    this.scheduledContext,
    this.initialTitle,
    this.savedRunId,
    this.onRetrySave,
  });

  @override
  State<RunSummaryScreen> createState() => _RunSummaryScreenState();
}

class _RunSummaryScreenState extends State<RunSummaryScreen> {
  int? _rpe;
  bool _engineProcessed = false;
  late final String _defaultTitle;
  late final TextEditingController _titleController;

  /// SQLite id of this run once its save is confirmed — enables the photos
  /// card. Null for runs too short to be saved, or whose save failed.
  int? _savedRunId;

  /// A Retry of a failed save is in flight.
  bool _retrying = false;

  /// Done is finishing (title / effort / plan engine) — blocks a second tap.
  bool _finishing = false;

  /// The runner chose to finish without rating effort.
  bool _rpeSkipped = false;

  /// The run should have been saved but isn't (yet).
  bool get _saveFailed => widget.onRetrySave != null && _savedRunId == null;
  late Future<_SummaryData> _summaryFuture;
  bool _useMiles = UnitUtils.useMilesNotifier.value;

  /// One tile provider for this screen (not one per rebuild). Its images
  /// swallow late load errors so a failed tile can never reach
  /// FlutterError.onError (reported to Crashlytics as fatal).
  final OwnedNetworkTileProvider _tileProvider = OwnedNetworkTileProvider();

  /// A failed tile is reported once per session, as non-fatal.
  final TileErrorReporter _tileErrors = TileErrorReporter((error, stack) {
    try {
      FirebaseCrashlytics.instance.recordError(
        error,
        stack,
        reason: 'maptiler_tile_load_failed',
        fatal: false,
      );
    } catch (_) {}
  });

  message.PaceRange? get _targetPaceRange {
    final workout = widget.activeCoachMessage?.resolvedWorkout;
    if (workout == null) return null;
    final workBlocks = workout.blocks.where((b) => b.type == BlockType.main);
    if (workBlocks.isEmpty) return null;
    final nonRpe = workBlocks.where((b) => !b.isRpeOnly);
    if (nonRpe.isEmpty) return null;
    final fastest = nonRpe
        .map((b) => b.paceMinSecondsPerKm)
        .reduce((a, b) => a < b ? a : b);
    final slowest = nonRpe
        .map((b) => b.paceMaxSecondsPerKm)
        .reduce((a, b) => a > b ? a : b);
    return message.PaceRange(
      minSecondsPerKm: fastest,
      maxSecondsPerKm: slowest,
    );
  }

  int get _totalWorkoutSeconds =>
      widget.warmupDurationSeconds +
      widget.durationSeconds +
      widget.cooldownDurationSeconds;

  @override
  void initState() {
    super.initState();
    _defaultTitle =
        RunTitle.normalize(widget.initialTitle) ??
        RunTitle.resolve(
          // runDate is when the run ended; time of day is when it began.
          startedAt: widget.runDate.subtract(
            Duration(seconds: widget.durationSeconds),
          ),
          isFreeRun: widget.isFreeRun,
          workoutName: widget.activeCoachMessage?.workoutTitle,
          weekNumber:
              widget.scheduledContext?.weekNumber ?? widget.scheduledWeekNumber,
        );
    _titleController = TextEditingController(text: _defaultTitle);
    _savedRunId = widget.savedRunId;
    _summaryFuture = _buildSummaryData();
    UnitUtils.useMilesNotifier.addListener(_onUnitPrefChanged);
  }

  void _onUnitPrefChanged() {
    if (mounted) setState(() => _useMiles = UnitUtils.useMilesNotifier.value);
  }

  @override
  void dispose() {
    UnitUtils.useMilesNotifier.removeListener(_onUnitPrefChanged);
    _titleController.dispose();
    _tileProvider.close();
    super.dispose();
  }

  Future<void> _discardRun() async {
    HapticFeedback.lightImpact();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Discard activity?',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'This run will be deleted and won\'t count toward your training.',
          style: TextStyle(fontSize: 14, color: context.colors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () {
              HapticFeedback.lightImpact();
              Navigator.pop(ctx, false);
            },
            child: Text(
              'Keep',
              style: TextStyle(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: () {
              HapticFeedback.heavyImpact();
              Navigator.pop(ctx, true);
            },
            child: Text(
              'Discard',
              style: TextStyle(
                color: context.colors.danger,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    // Only this run is deleted — and only if it was actually saved. A run
    // that never saved (too short, or its save failed) has nothing to delete.
    final id = _savedRunId;
    if (id != null) {
      try {
        await CloudSyncService.instance.deleteRun(id);
        // This run was already counted in the public aggregates when it was
        // saved; refresh so a PR it set doesn't linger.
        ProfileService.instance.refreshRunAggregates();
      } catch (e) {
        debugPrint('Error discarding run: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Couldn't discard this run. Please try again."),
            ),
          );
        }
        return;
      }
    }

    widget.onDiscard();
  }

  /// Save the (possibly edited) title onto the run this summary belongs to —
  /// local SQLite first, then the cloud row. A blank field falls back to the
  /// default title rather than saving an empty name. Skips the writes when the
  /// stored title is already right (the common, unedited case).
  Future<void> _persistTitle() async {
    final title = RunTitle.normalize(_titleController.text) ?? _defaultTitle;
    try {
      final run = await _savedRunRecord();
      if (run == null || run.id == null) return;
      if (run.title == title) return;
      await DatabaseService.instance.updateRunTitle(run.id!, title);
      await CloudSyncService.instance.updateRunTitle(run.id!, title);
    } catch (e) {
      debugPrint('Error saving run title: $e');
    }
  }

  /// The saved record of the run this summary belongs to (looked up by its
  /// own row id), or null when it wasn't saved.
  Future<RunRecord?> _savedRunRecord() async {
    final id = _savedRunId;
    if (id == null) return null;
    try {
      return await DatabaseService.instance.getRunById(id);
    } catch (e) {
      debugPrint('[RunSummaryScreen] saved run lookup failed: $e');
      return null;
    }
  }

  /// The track samples of the run this summary belongs to, or empty when it
  /// wasn't saved — another run's samples must never leak into this run's
  /// calibration.
  Future<List<Map<String, dynamic>>> _savedRunTrackSamples() async {
    final run = await _savedRunRecord();
    return run?.trackSamples ?? const [];
  }

  /// Retry a failed save with the same run data.
  Future<void> _retrySave() async {
    final retry = widget.onRetrySave;
    if (retry == null || _retrying) return;
    HapticFeedback.lightImpact();
    setState(() => _retrying = true);
    int? id;
    try {
      id = await retry();
    } catch (e) {
      debugPrint('[RunSummaryScreen] retry save failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _retrying = false;
      _savedRunId = id;
      // "This week" etc. now include the run.
      if (id != null) _summaryFuture = _buildSummaryData();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          id != null
              ? 'Run saved.'
              : "Still couldn't save. Check your storage and try again.",
        ),
      ),
    );
  }

  /// Done while the run is unsaved: offer one more retry before leaving,
  /// since leaving loses the run. True = go ahead and leave.
  Future<bool> _confirmLeaveUnsaved() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'This run isn\'t saved',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'If you leave now, this run will be lost.',
          style: TextStyle(fontSize: 14, color: context.colors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'leave'),
            child: Text(
              'Leave without saving',
              style: TextStyle(
                color: context.colors.danger,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'retry'),
            child: Text(
              'Try again',
              style: TextStyle(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (choice == 'retry') {
      await _retrySave();
      return false;
    }
    return choice == 'leave';
  }

  /// Done is allowed once effort is rated or skipped (free runs never ask).
  bool get _canFinish => widget.isFreeRun || _rpe != null || _rpeSkipped;

  Future<void> _onDoneTapped() async {
    if (_finishing) return;
    HapticFeedback.mediumImpact();
    if (_saveFailed && !await _confirmLeaveUnsaved()) return;
    if (!mounted) return;
    setState(() => _finishing = true);
    try {
      await _finaliseRun(widget.isFreeRun ? null : _rpe);
    } catch (e) {
      debugPrint('[RunSummaryScreen] finalise failed: $e');
    }
    await Future.delayed(const Duration(milliseconds: 200));
    widget.onDone();
  }

  /// System back / swipe acts like Done, so effort, title and the plan update
  /// are never skipped by accident. Unrated effort asks first.
  Future<void> _onBackPressed() async {
    if (_finishing) return;
    if (!_canFinish) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text(
            'Leave without rating?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          content: Text(
            'Your run is kept. We just won\'t have an effort score for it.',
            style: TextStyle(fontSize: 14, color: context.colors.textSecondary),
          ),
          actions: [
            TextButton(
              key: const Key('summary-back-leave'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                'Leave',
                style: TextStyle(
                  color: context.colors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              key: const Key('summary-back-rate'),
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                'Rate effort',
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
      if (leave != true || !mounted) return;
      setState(() => _rpeSkipped = true);
    }
    await _onDoneTapped();
  }

  Widget _buildNotSavedBanner(BuildContext context) {
    final c = context.colors;
    return Container(
      key: const Key('summary-not-saved-banner'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: c.danger.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(PhosphorIconsRegular.warningCircle, size: 18, color: c.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Not saved',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'We couldn\'t save this run. Your data is still here.',
                  style: TextStyle(fontSize: 12, color: c.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 40,
            child: TextButton(
              key: const Key('summary-retry-save'),
              onPressed: _retrying ? null : _retrySave,
              child: _retrying
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      'Retry',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// [rpe] is null for free runs and when the runner skipped the rating.
  Future<void> _finaliseRun(int? rpe) async {
    if (_engineProcessed) return;
    _engineProcessed = true;

    // The athlete chose to leave an unsaved run: nothing was stored and the
    // plan day wasn't marked, so the plan engine mustn't count it either.
    if (_saveFailed) return;

    await _persistTitle();

    // Free runs never show the RPE picker, and a skipped rating has no value —
    // writing 0 here would falsely show as "RPE 0/10" in history and drag down
    // the Training Status average, which both treat 0 as a valid low rating.
    final id = _savedRunId;
    if (rpe != null && id != null) {
      try {
        await DatabaseService.instance.updateRunRpe(id, rpe);
        await CloudSyncService.instance.updateRunRpe(id, rpe);
      } catch (e) {
        debugPrint('Error saving RPE: $e');
      }
    }

    if (widget.isFreeRun) return;

    // markDayCompleted stamped the plan day before RPE existed — attach it now.
    final sched = widget.scheduledContext;
    if (sched != null && rpe != null) {
      try {
        await PlanStore.instance.recordDayRpe(
          weekNumber: sched.weekNumber,
          weekday: sched.weekday,
          rpe: rpe.toDouble(),
        );
      } catch (e) {
        debugPrint('Error saving RPE to plan day: $e');
      }
    }

    // Actual vs expected pace drive EngineRuntime's vDOT calibration. Expected
    // is the plan's work-pace midpoint, so actual must be work pace too: for an
    // interval session the whole-run average is diluted by recovery jogs. The
    // summary UI keeps showing the whole-run average; this is calibration only.
    // Both stay null (no calibration) when the session is RPE-only or has no
    // distance.
    final actualPace = WorkPaceCalculator.actualPaceSecPerKm(
      blocks:
          sched?.blocks ?? widget.activeCoachMessage?.resolvedWorkout.blocks,
      trackSamples: await _savedRunTrackSamples(),
      distanceKm: widget.distanceKm,
      durationSeconds: widget.durationSeconds,
    );
    final range = _targetPaceRange;
    final expectedPace =
        sched?.expectedPaceSecPerKm?.toDouble() ??
        (range == null
            ? null
            : (range.minSecondsPerKm + range.maxSecondsPerKm) / 2);

    final completedTemplateId =
        widget.activeCoachMessage?.resolvedWorkout.templateId;
    final completedIntent = widget.activeCoachMessage?.workoutIntent;
    final workoutType = _resolveWorkoutType(completedIntent);
    final speed = widget.durationSeconds > 0
        ? (widget.distanceKm * 1000 / widget.durationSeconds)
        : 0.0;

    final memory = await EngineMemoryService().load();

    await EngineRuntime.processRun(
      durationMinutes: widget.durationSeconds / 60.0,
      speed: speed,
      runDate: widget.runDate,
      workoutType: workoutType,
      distanceKm: widget.distanceKm,
      rpe: rpe,
      templateId: completedTemplateId,
      completedIntent: completedIntent,
      actualPaceSecondsPerKm: actualPace,
      expectedPaceSecondsPerKm: expectedPace,
      weeklyProgressionDecision: memory.weeklyProgressionDecision,
    );
  }

  /// Same MET estimate the run's detail screens show; null when it can't
  /// be worked out.
  int? get _shareCalories {
    final c = estimateRunCalories(widget.distanceKm, widget.durationSeconds);
    return c > 0 ? c : null;
  }

  Future<void> _shareRun() async {
    HapticFeedback.lightImpact();
    final workoutType = widget.isFreeRun
        ? 'free'
        : _resolveWorkoutType(widget.activeCoachMessage?.workoutIntent);
    // Splits / altitude live on the saved record, not on this screen.
    final record = await _savedRunRecord();
    if (!mounted) return;
    showRunShareSheet(
      context,
      ShareRunData(
        distanceKm: widget.distanceKm,
        averagePace: widget.averagePace,
        durationSeconds: widget.durationSeconds,
        date: widget.runDate,
        workoutType: workoutType,
        gpsPoints: widget.routePoints
            .map((p) => {'lat': p.latitude, 'lng': p.longitude})
            .toList(),
        useMiles: _useMiles,
        elevationGainM: (record?.elevationGain ?? 0) > 0
            ? record!.elevationGain
            : null,
        splits: record == null
            ? const []
            : ShareSplit.fromRecordSplits(
                record.splits,
                totalKm: widget.distanceKm,
                totalSeconds: widget.durationSeconds,
              ),
        elevationProfileM: record == null
            ? const []
            : ShareSplit.elevationFromTrackSamples(record.trackSamples),
        rpe: _rpe,
        calories: _shareCalories,
        avgHeartRate: record?.avgHeartRate,
      ),
      source: 'run_summary',
      loadRunPhotos: record?.id == null
          ? null
          : () => loadRunPhotoImages(localRunId: record!.id),
    );
  }

  String _resolveWorkoutType(WorkoutIntent? intent) {
    if (intent == null) return 'easy';
    return switch (intent) {
      WorkoutIntent.threshold => 'tempo',
      WorkoutIntent.vo2max => 'interval',
      WorkoutIntent.speed => 'interval',
      WorkoutIntent.raceSpecific => 'tempo',
      WorkoutIntent.endurance => 'long',
      WorkoutIntent.aerobicBase => 'easy',
    };
  }

  Widget _buildScheduledLinkChip(BuildContext context) {
    final c = context.colors;
    final wk = widget.scheduledWeekNumber;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.success.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.success.withValues(alpha: 0.30)),
      ),
      child: Row(
        children: [
          Icon(PhosphorIconsRegular.calendarCheck, size: 16, color: c.success),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              wk != null
                  ? 'Logged against your plan — Week $wk workout complete'
                  : 'Logged against your plan — workout complete',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_SummaryData>(
      future: _summaryFuture,
      builder: (context, snapshot) {
        // While the summary data loads, the map, title and this run's own
        // stats show straight away; only the data-driven cards wait, as
        // placeholder boxes.
        final loading = snapshot.connectionState == ConnectionState.waiting;
        final data = snapshot.data ?? _SummaryData.empty();

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _onBackPressed();
          },
          child: AmbientScaffold(
            body: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildMap(),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 18,
                                  bottom: 14,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            widget.isFreeRun
                                                ? 'Run complete'
                                                : 'Workout complete',
                                            style: TextStyle(
                                              fontSize: 24,
                                              fontWeight: FontWeight.w800,
                                              color: context.colors.textPrimary,
                                              letterSpacing: -0.5,
                                            ),
                                          ),
                                          RunTitleField(
                                            controller: _titleController,
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            _formatDate(widget.runDate),
                                            style: TextStyle(
                                              fontSize: 13,
                                              color:
                                                  context.colors.textTertiary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      onPressed: _shareRun,
                                      tooltip: 'Share run',
                                      icon: Icon(
                                        PhosphorIconsRegular.export,
                                        size: 22,
                                        color: context.colors.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (_saveFailed) ...[
                                _buildNotSavedBanner(context),
                                const SizedBox(height: 12),
                              ],
                              if (widget.scheduledWorkoutLinked &&
                                  !_saveFailed) ...[
                                _buildScheduledLinkChip(context),
                                const SizedBox(height: 12),
                              ],
                              _buildStatsCard(),
                              const SizedBox(height: 12),
                              if (_savedRunId != null) ...[
                                RunPhotosSection(
                                  localRunId: _savedRunId,
                                  source: 'summary',
                                ),
                                const SizedBox(height: 12),
                              ],
                              _buildPaceCard(),
                              const SizedBox(height: 12),
                              if (!widget.isFreeRun) ...[
                                _buildRpeCard(),
                                if (_rpe != null) ...[
                                  const SizedBox(height: 12),
                                  loading
                                      ? _buildSkeletonCard(height: 96)
                                      : _buildCoachFeedbackCard(data),
                                ],
                              ],
                              const SizedBox(height: 12),
                              loading
                                  ? _buildSkeletonCard(height: 120)
                                  : _buildNextWorkoutCard(data),
                              const SizedBox(height: 12),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: _buildDoneButton(),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                  child: SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed: _discardRun,
                      child: Text(
                        'Discard activity',
                        style: TextStyle(
                          fontSize: 14,
                          color: context.colors.danger,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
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

  /// Primary CTA: the app's 28px gradient pill. Greyed until effort is rated
  /// or skipped; shows a spinner while finishing.
  Widget _buildDoneButton() {
    final c = context.colors;
    final enabled = _canFinish && !_finishing;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: _canFinish ? c.heroGradient : null,
        color: _canFinish ? null : c.divider,
        borderRadius: BorderRadius.circular(28),
      ),
      child: SizedBox(
        width: double.infinity,
        height: 56,
        child: ElevatedButton(
          key: const Key('summary-done'),
          onPressed: enabled ? _onDoneTapped : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            foregroundColor: c.onAccent,
            disabledForegroundColor: _canFinish ? c.onAccent : c.textFaint,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
            ),
          ),
          child: _finishing
              ? SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    color: c.onAccent,
                  ),
                )
              : Text(
                  _canFinish ? 'Done' : 'Rate your effort to continue',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      ),
    );
  }

  /// Grey placeholder for a card whose data is still loading.
  Widget _buildSkeletonCard({required double height}) {
    final c = context.colors;
    return Semantics(
      label: 'Loading',
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: c.surface.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.divider),
        ),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _skeletonBar(width: 90, height: 12),
            const SizedBox(height: 12),
            _skeletonBar(width: double.infinity, height: 14),
            const SizedBox(height: 8),
            _skeletonBar(width: 180, height: 14),
          ],
        ),
      ),
    );
  }

  Widget _skeletonBar({required double width, required double height}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: context.colors.divider,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }

  // ── Stats card ────────────────────────────────────────────────────────────

  Widget _buildStatsCard() {
    return _Card(
      child: Column(
        children: [
          IntrinsicHeight(
            child: Row(
              children: [
                _buildStatCell(
                  _formatDistance(
                    UnitUtils.displayDistance(widget.distanceKm, _useMiles),
                  ),
                  UnitUtils.unitLabel(_useMiles),
                  'Distance',
                ),
                _buildCellDivider(),
                _buildStatCell(
                  _formatDuration(widget.durationSeconds),
                  '',
                  'Duration',
                ),
                _buildCellDivider(),
                _buildStatCell(
                  UnitUtils.formatPaceString(widget.averagePace, _useMiles),
                  UnitUtils.perUnitLabel(_useMiles),
                  'Avg pace',
                ),
              ],
            ),
          ),
          Divider(color: context.colors.divider, height: 1, thickness: 1),
          IntrinsicHeight(
            child: Row(
              children: [
                _buildStatCell(
                  _formatDuration(_totalWorkoutSeconds),
                  '',
                  'Total time',
                ),
                _buildCellDivider(),
                _buildStatCell(
                  _summaryFutureWeeklyKm == '—'
                      ? _summaryFutureWeeklyKm
                      : _formatDistance(
                          UnitUtils.displayDistance(
                            double.parse(_summaryFutureWeeklyKm),
                            _useMiles,
                          ),
                        ),
                  UnitUtils.unitLabel(_useMiles),
                  'This week',
                ),
                _buildCellDivider(),
                _buildStatCellRaw(_buildPaceTrendWidget(), 'Pace trend'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _summaryFutureWeeklyKm = '—';

  Widget _buildStatCell(String value, String unit, String label) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: context.colors.textTertiary,
              ),
            ),
            const SizedBox(height: 4),
            RichText(
              text: TextSpan(
                children: [
                  TextSpan(
                    text: value,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: context.colors.textPrimary,
                    ),
                  ),
                  if (unit.isNotEmpty)
                    TextSpan(
                      text: ' $unit',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        color: context.colors.textTertiary,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatCellRaw(Widget valueWidget, String label) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: context.colors.textTertiary,
              ),
            ),
            const SizedBox(height: 4),
            valueWidget,
          ],
        ),
      ),
    );
  }

  Widget _buildPaceTrendWidget() {
    final trend = _latestData?.paceTrend ?? 'neutral';
    final label = _paceTrendLabel(trend);
    final color = trend == 'improving'
        ? context.colors.success
        : trend == 'declining'
        ? context.colors.danger
        : context.colors.textTertiary;
    return Text(
      label,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color),
    );
  }

  Widget _buildCellDivider() =>
      Container(width: 0.5, color: context.colors.divider);

  // ── Pace & performance card ───────────────────────────────────────────────

  Widget _buildPaceCard() {
    final target = _targetPaceRange;
    final avgSec = _paceToSeconds(widget.averagePace);

    String badgeLabel;
    Color badgeBg;
    Color badgeText;
    if (target == null) {
      badgeLabel = 'Free run';
      badgeBg = context.colors.divider;
      badgeText = context.colors.textTertiary;
    } else {
      final inRange =
          avgSec >= target.minSecondsPerKm && avgSec <= target.maxSecondsPerKm;
      final faster = avgSec < target.minSecondsPerKm;
      if (inRange) {
        badgeLabel = 'On target ✓';
        badgeBg = context.colors.success.withValues(alpha: 0.12);
        badgeText = context.colors.success;
      } else if (faster) {
        badgeLabel = 'Too fast';
        badgeBg = context.colors.workoutTempo.withValues(alpha: 0.12);
        badgeText = context.colors.workoutTempo;
      } else {
        badgeLabel = 'Too slow';
        badgeBg = context.colors.danger.withValues(alpha: 0.12);
        badgeText = context.colors.danger;
      }
    }

    return _Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: context.colors.success.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(
                    PhosphorIconsRegular.trendUp,
                    color: context.colors.success,
                    size: 15,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Pace & performance',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: context.colors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Average pace',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.colors.textTertiary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Builder(
                        builder: (context) {
                          return RichText(
                            text: TextSpan(
                              children: [
                                TextSpan(
                                  text: UnitUtils.formatPaceString(
                                    widget.averagePace,
                                    _useMiles,
                                  ),
                                  style: TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.w800,
                                    color: context.colors.success,
                                  ),
                                ),
                                TextSpan(
                                  text: ' ${UnitUtils.perUnitLabel(_useMiles)}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w400,
                                    color: context.colors.success,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          badgeLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: badgeText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                if (target != null)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Target range',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.colors.textTertiary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_formatDisplayPaceSecs(target.minSecondsPerKm)} – ${_formatDisplayPaceSecs(target.maxSecondsPerKm)} ${UnitUtils.perUnitLabel(_useMiles)}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: context.colors.success,
                          ),
                        ),
                        const SizedBox(height: 8),
                        _buildRangeTrack(avgSec, target),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRangeTrack(int avgSec, message.PaceRange target) {
    final rangeSec = target.maxSecondsPerKm - target.minSecondsPerKm;
    final raw = rangeSec > 0
        ? (avgSec - target.minSecondsPerKm) / rangeSec
        : 0.5;
    final frac = raw.clamp(0.0, 1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final trackW = constraints.maxWidth;
        const dotR = 7.0;
        final dotLeft = (frac * (trackW - dotR * 2)).clamp(
          0.0,
          trackW - dotR * 2,
        );

        return SizedBox(
          height: 14,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: 6,
                decoration: BoxDecoration(
                  color: context.colors.success.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Container(
                height: 6,
                decoration: BoxDecoration(
                  color: context.colors.success,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Positioned(
                left: dotLeft,
                child: Container(
                  width: dotR * 2,
                  height: dotR * 2,
                  decoration: BoxDecoration(
                    color: context.colors.accent,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: context.colors.onAccent,
                      width: 2,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ── RPE card ──────────────────────────────────────────────────────────────

  // Effort data-viz ramp (green -> red); no matching AppColors tokens.
  static const List<_RpeLevel> _rpeLevels = [
    _RpeLevel(
      value: 1,
      name: 'Very easy',
      desc: 'Almost no effort, barely moving',
      color: Color(0xFF2DB87A),
    ),
    _RpeLevel(
      value: 2,
      name: 'Easy',
      desc: 'Light and comfortable, breathing barely changes',
      color: Color(0xFF3DC882),
    ),
    _RpeLevel(
      value: 3,
      name: 'Light',
      desc: 'Comfortable pace, easy conversation',
      color: Color(0xFF72C226),
    ),
    _RpeLevel(
      value: 4,
      name: 'Somewhat easy',
      desc: 'Slightly elevated breathing, relaxed',
      color: Color(0xFF9DC91A),
    ),
    _RpeLevel(
      value: 5,
      name: 'Moderate',
      desc: 'Steady effort, short sentences possible',
      color: Color(0xFFD4960E),
    ),
    _RpeLevel(
      value: 6,
      name: 'Somewhat hard',
      desc: 'Noticeably harder, breathing heavier',
      color: Color(0xFFD4730E),
    ),
    _RpeLevel(
      value: 7,
      name: 'Hard',
      desc: 'Pushing it, few words possible',
      color: Color(0xFFCC5410),
    ),
    _RpeLevel(
      value: 8,
      name: 'Very hard',
      desc: 'Very tough, focused on form and breathing',
      color: Color(0xFFC43612),
    ),
    _RpeLevel(
      value: 9,
      name: 'Extremely hard',
      desc: 'Near limit, barely holding pace',
      color: Color(0xFFB82014),
    ),
    _RpeLevel(
      value: 10,
      name: 'Max effort',
      desc: 'All out — could not go harder',
      color: Color(0xFF9E1016),
    ),
  ];

  Widget _buildRpeCard() {
    final selected = _rpe;
    final level = selected != null ? _rpeLevels[selected - 1] : null;

    return _Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    'HOW DID IT FEEL?',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: context.colors.textTertiary,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
                const Spacer(),
                // Tired runners can finish without rating; the plan just
                // doesn't use an effort score for this run.
                if (selected == null && !_rpeSkipped)
                  TextButton(
                    key: const Key('summary-rpe-skip'),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      setState(() => _rpeSkipped = true);
                    },
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: Text(
                      'Skip',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: context.colors.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              'We use this to decide your next workout.',
              style: TextStyle(
                fontSize: 12,
                color: context.colors.textTertiary,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: Text(
                    level?.name ??
                        (_rpeSkipped
                            ? 'Skipped. Tap a number to rate after all.'
                            : 'Tap to rate your effort'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: level != null
                          ? level.color
                          : context.colors.textTertiary,
                    ),
                  ),
                ),
                if (level != null)
                  Text(
                    '${level.value}',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: level.color,
                    ),
                  ),
              ],
            ),
            if (level != null) ...[
              const SizedBox(height: 3),
              Text(
                level.desc,
                style: TextStyle(
                  fontSize: 12,
                  color: context.colors.textTertiary,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 11),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: Container(
                height: 9,
                color: context.colors.divider,
                child: AnimatedFractionallySizedBox(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  widthFactor: selected != null ? selected / 10.0 : 0.0,
                  child: Container(
                    decoration: BoxDecoration(
                      color: level?.color ?? Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // Two rows of five 44px targets — ten in one row won't fit a phone.
            for (final row in [
              _rpeLevels.sublist(0, 5),
              _rpeLevels.sublist(5),
            ]) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [for (final lvl in row) _buildRpeOption(lvl)],
              ),
              if (row.first.value == 1) const SizedBox(height: 8),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRpeOption(_RpeLevel lvl) {
    final selected = _rpe;
    final isSelected = selected == lvl.value;
    final isPast = selected != null && lvl.value <= selected;
    return Semantics(
      button: true,
      selected: isSelected,
      label: 'Effort ${lvl.value}, ${lvl.name}',
      excludeSemantics: true,
      child: InkResponse(
        key: Key('summary-rpe-${lvl.value}'),
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() {
            _rpe = lvl.value;
            _rpeSkipped = false;
          });
        },
        radius: 26,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isPast
                    ? lvl.color.withValues(alpha: 0.15)
                    : context.colors.divider,
                border: Border.all(
                  color: isSelected ? lvl.color : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Center(
                child: Text(
                  '${lvl.value}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: isPast ? lvl.color : context.colors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Coach feedback card — reacts to your run ─────────────────────────

  Widget _buildCoachFeedbackCard(_SummaryData data) {
    final intent = widget.activeCoachMessage?.workoutIntent;
    final rpe = _rpe!;
    final target = _targetPaceRange;
    final avgSec = _paceToSeconds(widget.averagePace);

    bool? isOnTarget;
    bool ranTooFast = false;
    if (target != null) {
      isOnTarget =
          avgSec >= target.minSecondsPerKm && avgSec <= target.maxSecondsPerKm;
      ranTooFast = avgSec < target.minSecondsPerKm;
    }

    final msg = message.CoachMessageBuilder().buildPostRunMessage(
      intent: intent ?? WorkoutIntent.aerobicBase,
      rpe: rpe,
      distanceKm: widget.distanceKm,
      totalRunsCompleted: data.totalRunCount,
      isOnTargetPace: isOnTarget,
      ranTooFast: ranTooFast,
      phase: data.phase,
      weekNumber: data.weekNumber,
      isLongestRun: data.isLongestRun,
      runsThisWeek: data.runsThisWeek,
      daysUntilRace: data.daysUntilRace,
      isCutbackWeek: data.isCutbackWeek,
      goalKind: data.goalKind,
      goalLabel: data.goalLabel,
    );

    return AnimatedOpacity(
      opacity: 1.0,
      duration: const Duration(milliseconds: 400),
      child: Container(
        width: double.infinity,
        decoration: glassCardDecoration(
          context.colors,
          borderRadius: BorderRadius.circular(16),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 3,
                decoration: BoxDecoration(
                  color: context.colors.chartAccent,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(16),
                    bottomLeft: Radius.circular(16),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: context.colors.chartAccent.withValues(
                            alpha: 0.12,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'MAX',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: context.colors.chartAccent,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        msg,
                        style: TextStyle(
                          fontSize: 14,
                          color: context.colors.textPrimary,
                          height: 1.55,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Next up card ──────────────────────────────────────────────────────────

  Widget _buildNextWorkoutCard(_SummaryData data) {
    final accentColor = _intentAccentColor(data.nextIntent);
    final icon = _intentIcon(data.nextIntent);

    return _Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: context.colors.paceAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(
                    PhosphorIconsRegular.calendar,
                    color: context.colors.paceAccent,
                    size: 14,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Next up',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: context.colors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, color: context.colors.onAccent, size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.nextWorkoutLabel,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: context.colors.textPrimary,
                          height: 1.4,
                        ),
                      ),
                      if (data.nextWorkoutSubtext.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          data.nextWorkoutSubtext,
                          style: TextStyle(
                            fontSize: 12,
                            color: context.colors.textTertiary,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ── Data builder ──────────────────────────────────────────────────────────

  _SummaryData? _latestData;

  Future<_SummaryData> _buildSummaryData() async {
    final recentRuns = await DatabaseService.instance.getRecentRuns(limit: 10);
    final paceTrend = PaceTrendCalculator.calculate(
      recentRuns.map((r) => _paceToSeconds(r.averagePace)).toList(),
    );
    final weeklyDistance = _calcWeeklyDistance(recentRuns);
    _summaryFutureWeeklyKm = weeklyDistance.toStringAsFixed(1);

    try {
      final prefs = await SharedPreferences.getInstance();
      final memory = await EngineMemoryService().load();
      final trainingDayIndices = await TrainingDaysService.loadOrDefault(4);

      final goalRace = prefs.getString('goal_race') ?? '5k';
      final goalKind = planGoalKindFor(
        goalRace: goalRace,
        isFirstTimeRunner: prefs.getBool('is_first_time_runner') ?? false,
        hasRaceId: prefs.getString('race_id') != null,
      );
      final experienceLevelStr =
          prefs.getString('experience_level') ?? 'beginner';

      final runsPerWeek = trainingDayIndices.isNotEmpty
          ? trainingDayIndices.length
          : (prefs.getInt('runs_per_week') ?? 4);

      final paceTable = PaceTable(
        memory.vdotScore.clamp(30, 85),
        tempoOffset: memory.tempoVdotOffset,
        speedOffset: memory.speedVdotOffset,
      );
      final raceDistance = _goalRaceToDistance(goalRace);

      final resolverContext = ResolverContext(
        paceTable: paceTable,
        goalRaceDistance: _raceDistanceToPR(raceDistance),
        goalRaceTimeSeconds: null,
      );

      final runHistory = await loadSavedRuns();
      final runHistoryTyped = runHistory
          .map(
            (r) => RunHistory(
              distance: r.distance,
              averagePace: r.averagePace,
              date: r.date,
              gpsPoints: r.gpsPoints,
              rpe: r.rpe,
              workoutType: r.workoutType,
            ),
          )
          .toList();

      final weekNum = memory.hasRacePlan
          ? memory.racePlan!.currentWeekNumber(DateTime.now())
          : memory.currentWeek;

      final phase = memory.hasRacePlan
          ? (memory.racePlan!.currentWeek(DateTime.now())?.phase ??
                memory.currentPhase)
          : memory.currentPhase;

      final recentAvg = runHistory.isEmpty
          ? 5.0
          : runHistory.take(5).fold(0.0, (s, r) => s + r.distance) /
                runHistory.take(5).length;
      final weeklyTargetKm = recentAvg * runsPerWeek;

      final weekTarget = WeekTarget(
        week: weekNum,
        phase: phase,
        targetKm: weeklyTargetKm,
        longRunKm: weeklyTargetKm * 0.30,
        qualityCount: 1,
        hasLongRun: true,
        keySession: 'easy',
      );

      final experienceLevel = _toExperienceLevel(experienceLevelStr);
      final is3to1Cutback = weekNum % 4 == 0;

      final phasePos = memory.hasRacePlan && memory.racePlan != null
          ? WorkoutRules.phasePosition(
              weeks: memory.racePlan!.weeks,
              weekNumber: weekNum,
            )
          : null;

      final service = WeekProjectionService();
      final projection = service.projectWeek(
        weekNumber: weekNum,
        phase: phase,
        trainingDayIndices: trainingDayIndices,
        resolverContext: resolverContext,
        scalingSignals: const ScalingSignals(),
        raceDistance: raceDistance,
        weeklyTargetKm: weeklyTargetKm,
        completedRuns: runHistoryTyped,
        experienceLevel: experienceLevel,
        weekTarget: weekTarget,
        isCutbackWeek: is3to1Cutback,
        lastCompletedIntent: memory.lastCompletedWorkoutIntent,
        lastCompletedTemplateId: memory.lastCompletedTemplateId,
        avgRpe: memory.averageRecentRpe(3),
        ladderPositions: memory.ladderPositions,
        phaseWeekIndex: phasePos?.index,
        phaseWeekCount: phasePos?.count,
      );

      final maxPreviousDist = runHistoryTyped.isEmpty
          ? 0.0
          : runHistoryTyped
                .map((r) => r.distance)
                .reduce((a, b) => a > b ? a : b);
      final isLongestRun = widget.distanceKm > maxPreviousDist;

      final now = DateTime.now();
      final monday = now.subtract(Duration(days: now.weekday - 1));
      final mondayMidnight = DateTime(monday.year, monday.month, monday.day);
      final runsThisWeek =
          runHistoryTyped.where((r) => r.date.isAfter(mondayMidnight)).length +
          1;

      int? daysUntilRace;
      if (memory.hasRacePlan && memory.racePlan != null) {
        final diff = memory.racePlan!.raceDate.difference(now).inDays;
        if (diff >= 0) daysUntilRace = diff;
      }

      final todayMidnight = DateTime(now.year, now.month, now.day);

      ProjectedDay? nextDay;
      for (final day in projection.days) {
        final dayMidnight = DateTime(
          day.date.year,
          day.date.month,
          day.date.day,
        );
        if (dayMidnight.isAfter(todayMidnight) &&
            day.status == DayStatus.projected &&
            day.intent != null) {
          nextDay = day;
          break;
        }
      }

      // This ad-hoc projection resolves race-style weeks (tempo, long run),
      // which an Intro walk/run plan never has: fall back to the generic line.
      if (nextDay != null && !isIntroGoal(goalRace)) {
        final intent = nextDay.intent!;
        final daysAhead = nextDay.date.difference(todayMidnight).inDays;
        final dayLabel = daysAhead == 1
            ? 'Tomorrow'
            : _weekdayName(nextDay.weekday);
        final distStr = nextDay.distanceKm > 0
            ? ' · ${UnitUtils.displayDistance(nextDay.distanceKm, _useMiles).toStringAsFixed(1)} ${UnitUtils.unitLabel(_useMiles)}'
            : '';
        final label = '$dayLabel · ${_intentName(intent)}$distStr';
        final subtext = _intentSubtext(intent);
        final result = _SummaryData(
          paceTrend: paceTrend,
          weeklyDistance: weeklyDistance,
          nextIntent: intent,
          nextWorkoutLabel: label,
          nextWorkoutSubtext: subtext,
          totalRunCount: runHistoryTyped.length,
          phase: phase,
          weekNumber: weekNum,
          isLongestRun: isLongestRun,
          runsThisWeek: runsThisWeek,
          daysUntilRace: daysUntilRace,
          isCutbackWeek: is3to1Cutback,
          goalKind: goalKind,
          goalLabel: goalDisplayLabel(goalRace),
        );
        _latestData = result;
        return result;
      }
    } catch (e) {
      debugPrint('[RunSummaryScreen] next session projection failed: $e');
    }

    final result = _SummaryData(
      paceTrend: paceTrend,
      weeklyDistance: weeklyDistance,
      nextIntent: null,
      nextWorkoutLabel: 'Easy run — keep building your base.',
      nextWorkoutSubtext: '',
    );
    _latestData = result;
    return result;
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  ExperienceLevel _toExperienceLevel(String level) => switch (level) {
    'intermediate' => ExperienceLevel.intermediate,
    'advanced' => ExperienceLevel.advanced,
    _ => ExperienceLevel.beginner,
  };

  double _calcWeeklyDistance(List<RunRecord> runs) {
    final sevenDaysAgo = DateTime.now().subtract(const Duration(days: 7));
    return runs
        .where((r) => r.date.isAfter(sevenDaysAgo))
        .fold(0.0, (sum, r) => sum + r.distanceKm);
  }

  int _paceToSeconds(String pace) {
    try {
      final parts = pace.split(':');
      if (parts.length == 2) {
        return int.parse(parts[0]) * 60 + int.parse(parts[1]);
      }
    } catch (_) {}
    return 0;
  }

  String _formatDisplayPaceSecs(int secondsPerKm) {
    final displaySeconds = UnitUtils.displayPaceSeconds(
      secondsPerKm.toDouble(),
      _useMiles,
    );
    return UnitUtils.formatSeconds(displaySeconds.round());
  }

  Widget _buildMap() {
    if (widget.routePoints.isEmpty) {
      return Container(
        height: 220,
        color: context.colors.divider,
        child: Center(
          child: Icon(
            PhosphorIconsRegular.mapTrifold,
            size: 48,
            color: context.colors.textFaint,
          ),
        ),
      );
    }
    final lats = widget.routePoints.map((p) => p.latitude).toList();
    final lngs = widget.routePoints.map((p) => p.longitude).toList();
    final bounds = LatLngBounds(
      LatLng(
        lats.reduce((a, b) => a < b ? a : b),
        lngs.reduce((a, b) => a < b ? a : b),
      ),
      LatLng(
        lats.reduce((a, b) => a > b ? a : b),
        lngs.reduce((a, b) => a > b ? a : b),
      ),
    );
    // Static inline map (the page scrolls); tap → full-screen, zoomable map.
    return Semantics(
      button: true,
      label: 'Open full-screen map',
      child: GestureDetector(
        key: const Key('summary-route-map-tap'),
        behavior: HitTestBehavior.opaque,
        onTap: () => RouteMapFullscreenScreen.open(context, widget.routePoints),
        child: SizedBox(
          height: 240,
          child: Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(child: _staticMap(bounds)),
              const Positioned(top: 10, right: 10, child: MapExpandHint()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _staticMap(LatLngBounds bounds) {
    return FlutterMap(
      options: MapOptions(
        initialCameraFit: CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.all(40),
        ),
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.none,
        ),
      ),
      children: [
        TileLayer(
          // Dark / light streets to match the app theme.
          urlTemplate: mapTilerStreetsUrl(
            isDark: Theme.of(context).brightness == Brightness.dark,
          ),
          userAgentPackageName: mapUserAgentPackageName,
          maxZoom: 19,
          subdomains: const ['a', 'b', 'c'],
          tileProvider: _tileProvider,
          errorTileCallback: (tile, error, stack) =>
              _tileErrors.report(error, stack),
        ),
        PolylineLayer(
          polylines: [
            // Theme route colour (a black line vanishes on the dark map).
            Polyline(
              points: widget.routePoints,
              strokeWidth: 4,
              color: StatsPalette.of(context).chart,
              borderStrokeWidth: 2,
              borderColor: context.colors.surface,
            ),
          ],
        ),
        MarkerLayer(markers: routeEndpointMarkers(widget.routePoints)),
        const MapAttribution(),
      ],
    );
  }

  String _formatDistance(double km) =>
      km >= 10 ? km.toStringAsFixed(1) : km.toStringAsFixed(2);

  String _formatDuration(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  String _formatDate(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return '${weekdays[date.weekday - 1]}, ${months[date.month - 1]} ${date.day}';
  }

  String _paceTrendLabel(String trend) => switch (trend) {
    'improving' => '↑ Better',
    'declining' => '↓ Declining',
    'insufficient_data' => '— No data',
    _ => '→ Stable',
  };

  String _intentName(WorkoutIntent intent) => switch (intent) {
    WorkoutIntent.aerobicBase => 'Easy Run',
    WorkoutIntent.endurance => 'Long Run',
    WorkoutIntent.threshold => 'Threshold Run',
    WorkoutIntent.vo2max => 'Interval Session',
    WorkoutIntent.speed => 'Speed Session',
    WorkoutIntent.raceSpecific => 'Race Pace Run',
  };

  String _intentSubtext(WorkoutIntent intent) => switch (intent) {
    WorkoutIntent.aerobicBase =>
      'Easy effort — conversational pace, keep it comfortable.',
    WorkoutIntent.endurance => 'Long run — building your endurance base.',
    WorkoutIntent.threshold =>
      'Comfortably hard — raises your lactate threshold.',
    WorkoutIntent.vo2max =>
      'High-intensity intervals — develops raw speed and VO₂ max.',
    WorkoutIntent.speed =>
      'Short, fast reps — improves running economy and turnover.',
    WorkoutIntent.raceSpecific =>
      'Race pace work — confidence and rhythm at goal pace.',
  };

  Color _intentAccentColor(WorkoutIntent? intent) =>
      dayColorForIntent(context, intent);

  IconData _intentIcon(WorkoutIntent? intent) => switch (intent) {
    WorkoutIntent.threshold => PhosphorIconsRegular.lightning,
    WorkoutIntent.vo2max => PhosphorIconsRegular.repeat,
    WorkoutIntent.speed => PhosphorIconsRegular.lightning,
    WorkoutIntent.endurance => PhosphorIconsRegular.mountains,
    WorkoutIntent.raceSpecific => PhosphorIconsRegular.flag,
    _ => PhosphorIconsRegular.personSimpleRun,
  };

  String _weekdayName(int dayIndex) {
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return names[dayIndex.clamp(0, 6)];
  }

  RaceDistance _goalRaceToDistance(String goalRace) => switch (goalRace) {
    '5k' => RaceDistance.fiveK,
    '10k' => RaceDistance.tenK,
    'half_marathon' => RaceDistance.halfMarathon,
    'marathon' => RaceDistance.marathon,
    // General fitness / Run faster plans are materialised as a 10K-sized
    // block.
    'fitness' || 'run_faster' || 'intro' => RaceDistance.tenK,
    _ => RaceDistance.fiveK,
  };

  PRDistance? _raceDistanceToPR(RaceDistance race) => switch (race) {
    RaceDistance.fiveK => PRDistance.fiveK,
    RaceDistance.tenK => PRDistance.tenK,
    RaceDistance.halfMarathon => PRDistance.halfMarathon,
    RaceDistance.marathon => PRDistance.marathon,
  };
}

// ── Shared card wrapper ───────────────────────────────────────────────────────

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: glassCardDecoration(
        context.colors,
        borderRadius: BorderRadius.circular(16),
      ),
      child: child,
    );
  }
}

// ── Data model ────────────────────────────────────────────────────────────────

class _SummaryData {
  final String paceTrend;
  final double weeklyDistance;
  final WorkoutIntent? nextIntent;
  final String nextWorkoutLabel;
  final String nextWorkoutSubtext;
  final int totalRunCount;
  final TrainingPhase phase;
  final int weekNumber;
  final bool isLongestRun;
  final int runsThisWeek;
  final int? daysUntilRace;
  final bool isCutbackWeek;
  final PlanGoalKind goalKind;
  final String goalLabel;

  const _SummaryData({
    required this.paceTrend,
    required this.weeklyDistance,
    this.nextIntent,
    required this.nextWorkoutLabel,
    required this.nextWorkoutSubtext,
    this.totalRunCount = 0,
    this.phase = TrainingPhase.base,
    this.weekNumber = 1,
    this.isLongestRun = false,
    this.runsThisWeek = 1,
    this.daysUntilRace,
    this.isCutbackWeek = false,
    this.goalKind = PlanGoalKind.race,
    this.goalLabel = '5K',
  });

  factory _SummaryData.empty() => const _SummaryData(
    paceTrend: 'neutral',
    weeklyDistance: 0.0,
    nextIntent: null,
    nextWorkoutLabel: 'Easy run — keep building your base.',
    nextWorkoutSubtext: '',
  );
}

// ── RPE level model ───────────────────────────────────────────────────────────

class _RpeLevel {
  final int value;
  final String name;
  final String desc;
  final Color color;

  const _RpeLevel({
    required this.value,
    required this.name,
    required this.desc,
    required this.color,
  });
}
