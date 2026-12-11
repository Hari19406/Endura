// lib/screens/best_efforts_detail_screen.dart
//
// Full Best Efforts leaderboard: a tab per benchmark distance, each showing
// the top-10 fastest recorded segments for that distance. Tapping a row
// opens the run it came from.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/activity_telemetry.dart';
import '../services/athlete_pace_zones.dart';
import '../services/athlete_physiology.dart';
import '../utils/pace_analytics.dart';
import '../services/best_efforts_service.dart';
import '../services/profile_service.dart';
import '../theme/app_colors.dart';
import '../utils/database_service.dart';
import '../services/cloud_sync_service.dart';
import '../utils/unit_utils.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/best_effort_rank_badge.dart';
import '../widgets/tappable.dart';
import 'activity_detail_screen.dart';

class BestEffortsDetailScreen extends StatefulWidget {
  final DistanceCategory initialCategory;
  final String runnerName;
  final String? avatarUrl;

  /// Overridable data sources — default to the real [DatabaseService].
  /// Injectable so widget tests can exercise this screen's tab/leaderboard
  /// UI without touching sqflite/Firebase (both unavailable under
  /// flutter_test).
  final Future<List<BestEffortRecord>> Function(DistanceCategory category)
  loadEntries;
  final Future<RunRecord?> Function(int runId) loadRun;
  final Future<MaxHrResolution> Function() loadMaxHr;
  final Future<PaceZoneConfig?> Function() loadPaceZones;
  final Future<List<RunBestEffort>> Function(String runId) loadRunBestEfforts;

  BestEffortsDetailScreen({
    super.key,
    this.initialCategory = DistanceCategory.k5,
    this.runnerName = 'You',
    this.avatarUrl,
    Future<List<BestEffortRecord>> Function(DistanceCategory category)?
    loadEntries,
    Future<RunRecord?> Function(int runId)? loadRun,
    Future<MaxHrResolution> Function()? loadMaxHr,
    Future<PaceZoneConfig?> Function()? loadPaceZones,
    Future<List<RunBestEffort>> Function(String runId)? loadRunBestEfforts,
  }) : loadEntries =
           loadEntries ?? DatabaseService.instance.getBestEffortsForCategory,
       loadRun = loadRun ?? DatabaseService.instance.getRunById,
       loadMaxHr = loadMaxHr ?? AthletePhysiology.instance.resolveMaxHr,
       loadPaceZones = loadPaceZones ?? AthletePaceZones.instance.resolve,
       loadRunBestEfforts =
           loadRunBestEfforts ?? DatabaseService.instance.getRunBestEfforts;

  @override
  State<BestEffortsDetailScreen> createState() =>
      _BestEffortsDetailScreenState();
}

class _BestEffortsDetailScreenState extends State<BestEffortsDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late DistanceCategory _selected;
  List<BestEffortRecord> _entries = [];
  bool _isLoading = true;
  bool _loadFailed = false;
  bool _useMiles = false;

  /// Bumped on every load so a slow, older tab's answer never replaces the
  /// tab you're on now.
  int _loadSeq = 0;

  /// A run is being opened (several reads first); further taps are ignored.
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialCategory;
    _useMiles = UnitUtils.useMilesNotifier.value;
    _tabController = TabController(
      length: DistanceCategory.values.length,
      vsync: this,
      initialIndex: DistanceCategory.values.indexOf(_selected),
    );
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) return;
      final category = DistanceCategory.values[_tabController.index];
      if (category == _selected) return;
      setState(() => _selected = category);
      _load();
    });
    _load();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _isLoading = true;
      _loadFailed = false;
    });
    try {
      final entries = await widget.loadEntries(_selected);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _entries = entries;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('[BestEfforts] load failed: $e');
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _entries = [];
        _isLoading = false;
        _loadFailed = true;
      });
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openRun(BestEffortRecord entry) async {
    final id = int.tryParse(entry.runId);
    if (id == null || _opening) return;
    setState(() => _opening = true);
    final RunRecord? run;
    final MaxHrResolution maxHr;
    final PaceZoneConfig? paceZones;
    final List<RunBestEffort> runEfforts;
    try {
      run = await widget.loadRun(id);
      if (run == null) {
        if (mounted) {
          setState(() => _opening = false);
          _snack("That run isn't on this phone any more.");
        }
        return;
      }
      maxHr = await widget.loadMaxHr();
      paceZones = await widget.loadPaceZones();
      runEfforts = await widget.loadRunBestEfforts(entry.runId);
    } catch (e) {
      debugPrint('[BestEfforts] open run failed: $e');
      if (mounted) {
        setState(() => _opening = false);
        _snack("Couldn't open that run. Try again.");
      }
      return;
    }
    if (!mounted) return;
    setState(() => _opening = false);
    final deleted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ActivityDetailScreen(
          activity: ActivityDetail.fromRunRecord(
            run!,
            runnerName: widget.runnerName,
            avatarUrl: widget.avatarUrl,
            maxHr: maxHr,
            paceZoneConfig: paceZones,
            bestEfforts: runEfforts,
          ),
          onDelete: () async {
            await CloudSyncService.instance.deleteRun(id);
            ProfileService.instance.refreshRunAggregates();
          },
          // The screen refreshes itself; nothing here shows the edited fields.
          onEdited: () {},
        ),
      ),
    );
    // Deleting a run can promote the next-fastest effort: re-rank the list.
    if (deleted == true && mounted) _load();
  }

  /// Calendar days, not elapsed hours: last night's run is "Yesterday" this
  /// morning. Older dates use the phone's own format ("Jan 3, 2026").
  String _formatDate(DateTime date) {
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(date.year, date.month, date.day)).inDays;
    if (days <= 0) return 'Today';
    if (days == 1) return 'Yesterday';
    if (days < 7) return '$days days ago';
    return DateFormat.yMMMd().format(date);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return AmbientScaffold(
      safeArea: false,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          'Best Efforts',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
            fontSize: 18,
            letterSpacing: -0.5,
          ),
        ),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        iconTheme: IconThemeData(color: c.textPrimary),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: TabBar(
            controller: _tabController,
            isScrollable: true,
            labelColor: c.accent,
            unselectedLabelColor: c.textTertiary,
            indicatorColor: c.accent,
            dividerColor: c.divider,
            labelStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
            tabs: [
              for (final category in DistanceCategory.values)
                Tab(text: category.label),
            ],
          ),
        ),
      ),
      // extendBodyBehindAppBar lets the ambient glow run behind the
      // transparent header, so clear the status bar, toolbar and tab bar.
      body: Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + kToolbarHeight + 48,
        ),
        child: _isLoading
            ? const _RowPlaceholders()
            : _loadFailed
            ? _message(
                c,
                "Couldn't load your ${_selected.label} efforts.",
                action: 'Try again',
                onAction: _load,
              )
            : _entries.isEmpty
            ? _message(
                c,
                'No efforts recorded yet for ${_selected.label}',
                detail:
                    'Any run that covers ${_selected.label} counts. We find '
                    'your fastest stretch automatically.',
              )
            : ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  24,
                  24,
                  24,
                  24 + MediaQuery.paddingOf(context).bottom,
                ),
                itemCount: _entries.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) => _row(c, index),
              ),
      ),
    );
  }

  Widget _message(
    AppColors c,
    String text, {
    String? detail,
    String? action,
    VoidCallback? onAction,
  }) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: c.textTertiary),
          ),
          if (detail != null) ...[
            const SizedBox(height: 8),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: c.textTertiary,
                height: 1.4,
              ),
            ),
          ],
          if (action != null)
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(96, 48)),
              onPressed: onAction,
              child: Text(action, style: TextStyle(color: c.textPrimary)),
            ),
        ],
      ),
    ),
  );

  Widget _row(AppColors c, int index) {
    final entry = _entries[index];
    final rank = index + 1;
    final paceSecPerKm = entry.elapsedSeconds / (_selected.meters / 1000);
    final displayPaceSeconds = UnitUtils.displayPaceSeconds(
      paceSecPerKm,
      _useMiles,
    ).round();
    final time = BestEffortsService.formatElapsed(entry.elapsedSeconds);
    final pace =
        '${UnitUtils.formatSeconds(displayPaceSeconds)} ${UnitUtils.perUnitLabel(_useMiles)} pace';
    final date = _formatDate(entry.recordedAt);
    return Tappable(
      key: ValueKey('effort-row-${entry.id}'),
      onTap: _opening ? null : () => _openRun(entry),
      semanticLabel: 'Rank $rank, $time, $pace, $date. Open run',
      borderRadius: BorderRadius.circular(10),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            BestEffortRankBadge(rank: rank),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    time,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    pace,
                    style: TextStyle(fontSize: 12, color: c.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                date,
                textAlign: TextAlign.end,
                style: TextStyle(fontSize: 12, color: c.textTertiary),
              ),
            ),
            const SizedBox(width: 6),
            ExcludeSemantics(
              child: Icon(
                PhosphorIconsRegular.caretRight,
                size: 18,
                color: c.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Row-shaped placeholders while a distance loads.
class _RowPlaceholders extends StatelessWidget {
  const _RowPlaceholders();

  @override
  Widget build(BuildContext context) {
    final fill = context.colors.textPrimary.withValues(alpha: 0.07);
    return Semantics(
      label: 'Loading efforts',
      child: ListView(
        key: const Key('efforts-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          for (var i = 0; i < 5; i++) ...[
            Container(
              height: 74,
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}
