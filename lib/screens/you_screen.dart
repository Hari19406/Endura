import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../theme/app_colors.dart';
import '../engines/pr_engine.dart';
import '../engines/achievement_engine.dart' as achieve;
import '../services/best_efforts_service.dart';
import 'best_efforts_detail_screen.dart';
import '../models/activity_telemetry.dart';
import '../models/athlete_profile.dart';
import '../models/shoe.dart';
import '../services/profile_service.dart';
import '../services/shoe_service.dart';
import '../services/social_service.dart';
import 'settings_screen.dart';
import '../utils/database_service.dart';
import '../services/cloud_sync_service.dart';
import 'activity_detail_screen.dart';
import 'feedback_screen.dart';
import '../utils/refreshable.dart';
import '../utils/unit_utils.dart';
import '../widgets/achievement_tile.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/athlete_profile_header.dart';
import '../widgets/glass_surface.dart';
import '../widgets/observed_performance_card.dart';
import '../widgets/shoe_edit_sheet.dart';
import '../widgets/shoe_locker_view.dart';
import '../widgets/trends_card.dart';
import '../widgets/stats/consistency_card.dart';
import '../widgets/stats/records_card.dart';
import '../widgets/stats/stats_card.dart';
import '../widgets/stats/week_hero_card.dart';
import '../widgets/weather_performance_card.dart';
import '../utils/weather_analytics.dart';
import '../utils/trend_analytics.dart';
import '../utils/activity_heatmap.dart';
import '../services/analytics_service.dart';
import '../services/consistency_service.dart';
import '../engines/plan/materialized_plan.dart';
import '../engines/plan/plan_store.dart';
import 'milestones_screen.dart';
import 'history_tab.dart';
import '../services/athlete_pace_zones.dart';
import '../services/athlete_physiology.dart';
import 'athlete_list_screen.dart';
import 'athlete_discovery_screen.dart';
import 'edit_athlete_profile_screen.dart';
import 'invite_friends_screen.dart';
import '../services/referral_service.dart';
import '../widgets/glass_card.dart';
import '../widgets/glass_header_actions.dart';

class YouScreen extends StatefulWidget {
  const YouScreen({super.key});

  @override
  State<YouScreen> createState() => _YouScreenState();
}

class _YouScreenState extends State<YouScreen>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin
    implements Refreshable {
  @override
  bool get wantKeepAlive => true;

  PRResults? _prResults;
  List<Run> _prRuns = const [];
  Map<DistanceCategory, BestEffortRecord> _bestEfforts = {};
  List<achieve.Achievement> _achievements = [];
  List<achieve.UpcomingMilestone> _upNext = const [];
  List<String> _newAchievements = [];
  List<dynamic> _runHistory = [];
  List<dynamic> _runRecords = [];
  ActivityHeatmapData? _heatmap;
  List<TrendRun> _trendRuns = [];
  List<WeatherRun> _weatherRuns = [];

  bool _isLoading = true;

  /// After the first load, refreshes keep the stats on screen (no blanking
  /// spinner); a failed refresh is a snackbar, not the error page.
  bool _hasLoadedOnce = false;
  String _errorMessage = '';
  late TabController _tabController;
  DateTime _selectedWeekStart = DateTime.now();
  bool _useMiles = false;

  // ── Athlete identity header ───────────────────────────────────────────────
  AthleteProfile? _profile;
  SocialCounts _counts = SocialCounts.zero;
  List<Shoe> _shoes = [];
  Map<String, ShoeRunStats> _shoeStats = const {};
  int _activityCount = 0;
  String? get _myId => Supabase.instance.client.auth.currentUser?.id;

  /// Minimal profile built from the auth user, for when the `profiles` row
  /// isn't readable yet (first-time sync / missing row). Keeps the header from
  /// ever collapsing to nothing.
  AthleteProfile _fallbackProfile(User u) {
    final meta = u.userMetadata ?? const {};
    final metaName =
        (meta['name'] ?? meta['full_name'] ?? meta['display_name']) as String?;
    final name = (metaName != null && metaName.trim().isNotEmpty)
        ? metaName.trim()
        : (u.email != null && u.email!.contains('@')
              ? u.email!.split('@').first
              : null);
    return AthleteProfile(id: u.id, displayName: name);
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _selectedWeekStart = _getWeekStart(DateTime.now());
    _useMiles = UnitUtils.useMilesNotifier.value;
    UnitUtils.useMilesNotifier.addListener(_onUnitPrefChanged);
    loadData();
  }

  void _onUnitPrefChanged() {
    if (!mounted) return;
    setState(() {
      _useMiles = UnitUtils.useMilesNotifier.value;
      // PR paces / longest run are formatted in the display unit, so rebuild
      // them from the already-loaded runs — no reload needed.
      if (_prResults != null) _prResults = _calculatePrs(_prRuns, _bestEfforts);
    });
  }

  PRResults _calculatePrs(
    List<Run> runs,
    Map<DistanceCategory, BestEffortRecord> bestEfforts,
  ) =>
      PREngine(runs, bestEfforts: bestEfforts, useMiles: _useMiles).calculate();

  @override
  void dispose() {
    UnitUtils.useMilesNotifier.removeListener(_onUnitPrefChanged);
    _tabController.dispose();
    super.dispose();
  }

  @override
  Future<void> loadData() async {
    setState(() {
      if (!_hasLoadedOnce) _isLoading = true;
      _errorMessage = '';
    });

    try {
      List<dynamic> runs = await loadSavedRuns();
      final records = await DatabaseService.instance.getAllRuns();
      final trendRuns = await DatabaseService.instance.getTrendRuns();
      final weatherRuns = await DatabaseService.instance.getWeatherRuns();
      final bestEfforts = await DatabaseService.instance.getAllCategoryPRs();
      final weeklyTarget = await ConsistencyService.weeklyTarget();
      final plan = await PlanStore.instance.load();
      final earnedDays = await ConsistencyService.earnedDays();

      // ── Athlete identity header ──────────────────────────────────────────
      // Isolated: a Supabase hiccup here must not abort the whole load and
      // leave the header (and the rest of the You tab) blank.
      final myId = _myId;
      AthleteProfile? profile;
      SocialCounts counts = SocialCounts.zero;
      List<Shoe> shoes = const [];
      Map<String, ShoeRunStats> shoeStats = const {};
      try {
        profile = await ProfileService.instance.fetchAthleteProfile();
        if (myId != null) {
          counts = await SocialService.instance.counts(myId);
        }
        shoes = await ShoeService.instance.locker();
        shoeStats = await ShoeService.instance.runStats();
      } catch (e, st) {
        debugPrint('[YouScreen] identity/header load failed: $e\n$st');
      }
      // fetchAthleteProfile() can return null on a first-time sync or a missing
      // row — fall back to the auth user so the header always renders.
      final authUser = Supabase.instance.client.auth.currentUser;
      profile ??= authUser != null ? _fallbackProfile(authUser) : null;

      List<Run> prRuns = runs
          .map(
            (r) => Run(
              distanceKm: r.distance,
              durationSeconds: _paceToSeconds(r.averagePace, r.distance),
              date: r.date,
            ),
          )
          .toList();

      List<achieve.RunData> achieveRunData = runs
          .map(
            (r) => achieve.RunData(
              distance: r.distance,
              pace: r.averagePace,
              date: r.date,
            ),
          )
          .toList();

      PRResults prResults = _calculatePrs(prRuns, bestEfforts);
      achieve.AchievementEngine achieveEngine = achieve.AchievementEngine(
        achieveRunData,
      );
      final List<achieve.Achievement> calculated = achieveEngine
          .checkAchievements();

      // Persist any newly earned achievements (INSERT OR IGNORE keeps dates frozen).
      final List<String> newlyUnlocked = [];
      for (final a in calculated) {
        final isNew = await DatabaseService.instance.saveAchievementIfNew(
          a.type.name,
          a.unlockedAt,
          a.tier,
        );
        if (isNew) newlyUnlocked.add(a.title);
      }

      // Merge calculated achievements with frozen unlock dates from DB.
      final frozenDates = await DatabaseService.instance.getAchievementDates();
      final List<achieve.Achievement> achievements = calculated.map((a) {
        final frozen = frozenDates[a.type.name];
        if (frozen == null) return a;
        return achieve.Achievement(
          type: a.type,
          title: a.title,
          description: a.description,
          unlockedAt: frozen,
          tier: a.tier,
        );
      }).toList();

      if (mounted) {
        setState(() {
          _prResults = prResults;
          _prRuns = prRuns;
          _bestEfforts = bestEfforts;
          _achievements = achievements;
          _upNext = achieveEngine.upcoming();
          _newAchievements = newlyUnlocked;
          _runRecords = records;
          _heatmap = _buildHeatmap(records, weeklyTarget, plan, earnedDays);
          _trendRuns = trendRuns;
          _weatherRuns = weatherRuns;
          _runHistory = runs;
          _profile = profile;
          _counts = counts;
          _shoes = shoes;
          _shoeStats = shoeStats;
          _activityCount = records.length;
          _isLoading = false;
          _hasLoadedOnce = true;
        });
      }
    } catch (e) {
      debugPrint('[YouScreen] load failed: $e');
      if (!mounted) return;
      if (_hasLoadedOnce) {
        // Stats already on screen: keep them, just say the refresh failed.
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text("Couldn't refresh your stats. Try again."),
            ),
          );
        return;
      }
      setState(() {
        _errorMessage = "Couldn't load your stats.";
        _isLoading = false;
      });
    }
  }

  void _openRunDetail(RunRecord record) async {
    final id = record.id;
    final maxHr = await AthletePhysiology.instance.resolveMaxHr();
    final paceZones = await AthletePaceZones.instance.resolve();
    final runEfforts = id == null
        ? const <RunBestEffort>[]
        : await DatabaseService.instance.getRunBestEfforts(id.toString());
    if (!mounted) return;
    var edited = false;
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ActivityDetailScreen(
          activity: ActivityDetail.fromRunRecord(
            record,
            runnerName: _profile?.displayName ?? 'You',
            avatarUrl: _profile?.avatarUrl,
            maxHr: maxHr,
            paceZoneConfig: paceZones,
            bestEfforts: runEfforts,
          ),
          onDelete: id == null
              ? null
              : () async {
                  await CloudSyncService.instance.deleteRun(id);
                  // The next-fastest effort may now be a PR — refresh the
                  // public aggregates so they keep matching.
                  ProfileService.instance.refreshRunAggregates();
                },
          onEdited: id == null ? null : () => edited = true,
        ),
      ),
    );
    if (deleted == true) {
      loadData();
    } else if (edited) {
      _reloadRunRecords();
    }
  }

  /// Re-reads just the History list (e.g. after a rename) — no spinner and
  /// none of the stats/profile work [loadData] does.
  Future<void> _reloadRunRecords() async {
    final records = await DatabaseService.instance.getAllRuns();
    if (mounted) setState(() => _runRecords = records);
  }

  ActivityHeatmapData _buildHeatmap(
    List<RunRecord> records,
    int target,
    MaterializedPlan? plan,
    Map<DateTime, int> earnedDays,
  ) => ActivityHeatmapData.build(
    runs: [
      for (final r in records)
        HeatmapRun(date: r.date, km: r.distanceKm, runId: r.id),
    ],
    now: DateTime.now(),
    weeklyTarget: target,
    completedPlanWeeks: ConsistencyService.completedPlanWeeks(
      plan,
      now: DateTime.now(),
    ),
    earnedDays: earnedDays,
  );

  void _navigateToSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const SettingsScreen()),
    );
  }

  int _paceToSeconds(String pace, double distance) {
    if (pace == '--:--' || pace.isEmpty || distance <= 0) return 0;
    try {
      List<String> parts = pace.split(':');
      if (parts.length != 2) return 0;
      int minutes = int.parse(parts[0]);
      int seconds = int.parse(parts[1]);
      if (minutes < 0 || seconds < 0 || seconds >= 60) return 0;
      int paceSeconds = minutes * 60 + seconds;
      double totalSeconds = paceSeconds * distance;
      if (totalSeconds > 86400 || totalSeconds <= 0) return 0;
      return totalSeconds.round();
    } catch (e) {
      return 0;
    }
  }

  String _formatDate(DateTime date) {
    final now = DateTime.now();
    final difference = now.difference(date);
    if (difference.inDays == 0) return 'Today';
    if (difference.inDays == 1) return 'Yesterday';
    if (difference.inDays < 7) return '${difference.inDays} days ago';
    return '${date.day}/${date.month}/${date.year}';
  }

  Future<void> _addOrEditShoe([Shoe? existing]) async {
    final changed = await showGlassBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ShoeEditSheet(existing: existing),
    );
    if (changed == true) {
      final shoes = await ShoeService.instance.locker();
      final stats = await ShoeService.instance.runStats();
      if (mounted) {
        setState(() {
          _shoes = shoes;
          _shoeStats = stats;
        });
      }
    }
  }

  void _openAthleteList(AthleteListMode mode) {
    final id = _myId;
    if (id == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AthleteListScreen(userId: id, mode: mode),
      ),
    );
  }

  Widget _buildAddNameCard() {
    final c = context.colors;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('add-name-card'),
        onTap: _editProfile,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: glassCardDecoration(c, borderColor: c.chartAccent),
          child: Row(
            children: [
              Icon(
                PhosphorIconsRegular.userCirclePlus,
                size: 26,
                color: c.chartAccent,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Add your name',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'So runners can find and follow you.',
                      style: TextStyle(fontSize: 12.5, color: c.textTertiary),
                    ),
                  ],
                ),
              ),
              Icon(
                PhosphorIconsRegular.caretRight,
                size: 18,
                color: c.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editProfile() async {
    final p = _profile;
    if (p == null) return;
    final updated = await Navigator.push<AthleteProfile>(
      context,
      MaterialPageRoute(builder: (_) => EditAthleteProfileScreen(profile: p)),
    );
    if (updated != null && mounted) setState(() => _profile = updated);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = context.colors;
    return AmbientScaffold(
      safeArea: false,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          'You',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
            fontSize: 22,
            letterSpacing: -0.5,
          ),
        ),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        actions: [
          GlassHeaderActions(
            actions: [
              GlassHeaderAction(
                icon: PhosphorIconsRegular.magnifyingGlass,
                tooltip: 'Find runners',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AthleteDiscoveryScreen(),
                  ),
                ),
              ),
              if (referralsAvailableOnThisPlatform)
                GlassHeaderAction(
                  icon: PhosphorIconsRegular.gift,
                  tooltip: 'Invite friends',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const InviteFriendsScreen(),
                    ),
                  ),
                ),
              GlassHeaderAction(
                icon: PhosphorIconsRegular.gear,
                tooltip: 'Settings',
                onPressed: _navigateToSettings,
              ),
            ],
          ),
        ],
      ),
      // extendBodyBehindAppBar lets the ambient glow run behind the
      // transparent header, so clear the status bar + toolbar manually.
      body: Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + kToolbarHeight,
        ),
        child: _isLoading
            ? const _YouLoadingSkeleton()
            : _errorMessage.isNotEmpty
            ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      PhosphorIconsRegular.warningCircle,
                      size: 48,
                      color: c.textTertiary,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _errorMessage,
                      style: TextStyle(color: c.textSecondary, fontSize: 14),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: loadData,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(88, 48),
                      ),
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              )
            : NestedScrollView(
                headerSliverBuilder: (context, _) => [
                  // Always present — the header must never collapse to 0 height.
                  SliverToBoxAdapter(
                    child: _profile != null
                        ? AthleteProfileHeader(
                            profile: _profile!,
                            counts: _counts,
                            isSelf: true,
                            activityCount: _activityCount,
                            onEditProfile: _editProfile,
                            onTapFollowers: () =>
                                _openAthleteList(AthleteListMode.followers),
                            onTapFollowing: () =>
                                _openAthleteList(AthleteListMode.following),
                          )
                        : const _ProfileHeaderSkeleton(),
                  ),
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _SliverTabBarDelegate(
                      _SegmentedTabBar(controller: _tabController),
                    ),
                  ),
                ],
                // Tap-only: this TabBarView sits inside the root shell's own
                // horizontal PageView (Feed/Coach/Run/You), so letting it also
                // respond to horizontal drags would fight that outer swipe
                // gesture. The segmented pill above is how these sub-tabs are
                // meant to be switched.
                body: TabBarView(
                  controller: _tabController,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    _buildSummaryTab(),
                    HistoryTab(
                      records: _runRecords.cast<RunRecord>(),
                      onRefresh: loadData,
                      onOpenRun: _openRunDetail,
                      onRunRenamed: _reloadRunRecords,
                      athleteName: _profile?.displayName,
                      avatarUrl: _profile?.avatarUrl,
                    ),
                    ShoeLockerView(
                      shoes: _shoes,
                      runStats: _shoeStats,
                      editable: true,
                      onAdd: () => _addOrEditShoe(),
                      onEdit: (s) => _addOrEditShoe(s),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // SUMMARY TAB
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildSummaryTab() {
    return RefreshIndicator(
      color: context.colors.accent,
      onRefresh: loadData,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          // No name anywhere (email sign-up): runners can't find you in
          // search, so ask once, right here.
          if (_profile != null &&
              !(_profile!.displayName?.trim().isNotEmpty ?? false)) ...[
            _buildAddNameCard(),
            const SizedBox(height: 12),
          ],
          // ① THIS WEEK — the hero
          _sectionLabel('OVERVIEW'),
          _buildWeekHero(),
          const SizedBox(height: 12),

          // ② CONSISTENCY — weekly streak + 12-month heatmap
          if (_heatmap != null) ...[
            ConsistencyCard(
              data: _heatmap!,
              useMiles: _useMiles,
              onDayTapped: (hasRun) =>
                  Analytics.statsHeatmapDayTapped(hasRun: hasRun),
              onOpenRun: _openHeatmapRun,
            ),
            const SizedBox(height: 12),
          ],

          // ③ TRENDS
          _sectionLabel('PROGRESS'),
          TrendsCard(
            runs: _trendRuns,
            loadBestEfforts: DatabaseService.instance.getBestEffortSeries,
            useMiles: _useMiles,
          ),
          const SizedBox(height: 12),

          // ④ RECORDS (Personal Records + Best Efforts preview, merged)
          if (_prResults != null &&
              (_runHistory.isNotEmpty || _bestEfforts.isNotEmpty)) ...[
            RecordsCard(
              records: _prResults!,
              bestEfforts: _bestEfforts,
              onCategoryTap: _openBestEffortsDetail,
              onSeeAll: () => _openBestEffortsDetail(DistanceCategory.k5),
              formatDate: _formatDate,
            ),
            const SizedBox(height: 12),
          ],

          // ⑤ CURRENT PERFORMANCE (observed predictions + race history)
          if (_runHistory.isNotEmpty) ...[
            ObservedPerformanceCard(
              key: ValueKey(
                _bestEfforts.values.map((e) => e.elapsedSeconds).join(','),
              ),
              loadEfforts: (since) =>
                  DatabaseService.instance.getObservedEfforts(since: since),
              bests: {
                for (final e in _bestEfforts.entries)
                  e.key: e.value.elapsedSeconds,
              },
            ),
            const SizedBox(height: 12),
          ],

          // ⑥ WEATHER PERFORMANCE (collapsed by default)
          _sectionLabel('MORE'),
          WeatherPerformanceCard(runs: _weatherRuns, useMiles: _useMiles),
          const SizedBox(height: 12),

          // ⑦ MILESTONES
          if (_achievements.isNotEmpty) ...[
            _buildMilestonesCard(),
            const SizedBox(height: 4),
          ],

          // ⑧ FEEDBACK — a quiet link, not a card
          _buildFeedbackLink(),
        ],
      ),
    );
  }

  /// Groups the long Stats tab: OVERVIEW · PROGRESS · MORE.
  Widget _sectionLabel(String text) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: c.textSecondary,
            letterSpacing: 1.4,
          ),
        ),
      ),
    );
  }

  /// Heatmap "Open run": the tapped day's run, in the same Activity detail
  /// the History tab opens.
  void _openHeatmapRun(HeatmapRun run) {
    for (final r in _runRecords.cast<RunRecord>()) {
      if (r.id == run.runId) {
        _openRunDetail(r);
        return;
      }
    }
  }

  Widget _buildFeedbackLink() {
    final c = context.colors;
    return Center(
      child: TextButton(
        key: const Key('stats-feedback-link'),
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const FeedbackScreen()),
        ),
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 48),
          foregroundColor: c.textSecondary,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Feedback & Support',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
            Icon(
              PhosphorIconsRegular.caretRight,
              size: 16,
              color: c.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // WEEK HERO
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildWeekHero() {
    final weekRuns = _getRunsInWeek(_selectedWeekStart);
    final dayKm = List<double>.filled(7, 0);
    for (final run in weekRuns) {
      dayKm[(run.date as DateTime).weekday - 1] += run.distance as double;
    }
    // Real moving time, not pace × distance (which drifts with rounding and
    // drops any run whose pace string is malformed).
    final totalSeconds = weekRuns.fold<int>(
      0,
      (sum, run) => sum + (run.durationSeconds as int),
    );
    final previousStart = _selectedWeekStart.subtract(const Duration(days: 7));
    final previousKm = _getRunsInWeek(
      previousStart,
    ).fold<double>(0, (sum, run) => sum + (run.distance as double));

    final now = DateTime.now();
    final isCurrentWeek = _isSameWeek(_selectedWeekStart, now);
    final canGoBack = !previousStart.isBefore(
      now.subtract(const Duration(days: 365)),
    );

    return WeekHeroCard(
      weekStart: _selectedWeekStart,
      dayKm: dayKm,
      totalSeconds: totalSeconds,
      runCount: weekRuns.length,
      previousWeekKm: previousKm,
      isCurrentWeek: isCurrentWeek,
      todayIndex: now.weekday - 1,
      useMiles: _useMiles,
      onPreviousWeek: canGoBack
          ? () => setState(() => _selectedWeekStart = previousStart)
          : null,
      onNextWeek: isCurrentWeek
          ? null
          : () {
              final nextWeek = _selectedWeekStart.add(const Duration(days: 7));
              if (nextWeek.isAfter(now)) return;
              setState(() => _selectedWeekStart = nextWeek);
            },
      onCurrentWeek: () =>
          setState(() => _selectedWeekStart = _getWeekStart(DateTime.now())),
    );
  }

  void _openBestEffortsDetail(DistanceCategory category) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BestEffortsDetailScreen(
          initialCategory: category,
          runnerName: _profile?.displayName ?? 'You',
          avatarUrl: _profile?.avatarUrl,
        ),
      ),
    );
  }

  static const int _milestonesPreviewCount = 3;

  Widget _buildMilestonesCard() {
    final sortedAchievements = sortAchievements(_achievements);
    final preview = sortedAchievements.take(_milestonesPreviewCount).toList();

    return StatsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatsCardHeader(
            'Milestones',
            trailing: sortedAchievements.length > _milestonesPreviewCount
                ? StatsLink(
                    label: 'See all',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => MilestonesScreen(
                          achievements: _achievements,
                          upNext: _upNext,
                        ),
                      ),
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 6),
          ...preview.asMap().entries.map((entry) {
            final index = entry.key;
            return AchievementTile(
              achievement: entry.value,
              margin: EdgeInsets.only(
                bottom: index < preview.length - 1 ? 8 : 0,
              ),
            );
          }),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // CALENDAR HELPERS — Monday-based (Mon=0 … Sun=6)
  // ─────────────────────────────────────────────────────────────────────────

  DateTime _getWeekStart(DateTime date) {
    int daysFromMonday = date.weekday - 1;
    return DateTime(
      date.year,
      date.month,
      date.day,
    ).subtract(Duration(days: daysFromMonday));
  }

  bool _isSameWeek(DateTime date1, DateTime date2) {
    return _getWeekStart(date1).isAtSameMomentAs(_getWeekStart(date2));
  }

  List<dynamic> _getRunsInWeek(DateTime weekStart) {
    return _runHistory
        .where((run) => _isSameWeek(weekStart, run.date))
        .toList();
  }
}

/// Pins the You-tab sub-tab bar below the (scroll-away) athlete profile header
/// inside the [NestedScrollView].
class _SliverTabBarDelegate extends SliverPersistentHeaderDelegate {
  final PreferredSizeWidget tabBar;
  _SliverTabBarDelegate(this.tabBar);

  @override
  double get minExtent => tabBar.preferredSize.height;
  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(color: Colors.transparent, child: tabBar);
  }

  @override
  bool shouldRebuild(_SliverTabBarDelegate oldDelegate) =>
      oldDelegate.tabBar != tabBar;
}

/// Stats / History / Gear as a liquid-glass segmented pill (pinned, so the
/// glass blurs the list scrolling beneath it) instead of a flat full-width
/// bar with a Material underline indicator.
class _SegmentedTabBar extends StatelessWidget implements PreferredSizeWidget {
  final TabController controller;

  const _SegmentedTabBar({required this.controller});

  @override
  Size get preferredSize => const Size.fromHeight(52);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // The pill is drawn 36px tall exactly as before, but each tab's tap area
    // fills the full 52px header row (≥48dp target).
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Stack(
        children: [
          Positioned.fill(
            top: 8,
            bottom: 8,
            child: GlassSurface(
              borderRadius: BorderRadius.circular(18),
              child: const SizedBox.expand(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: TabBar(
              controller: controller,
              // A Material 3 TabBar draws its own full-width bottom divider and
              // underline indicator by default — both are exactly the "flat
              // black bar" look being replaced, so both are switched off here.
              dividerColor: Colors.transparent,
              indicatorSize: TabBarIndicatorSize.tab,
              // 52px tab, 26px pill: 13px above and below (as before: 36px
              // bar − 1px border − 3px padding − 2px inset on each side).
              indicatorPadding: const EdgeInsets.symmetric(
                horizontal: 2,
                vertical: 13,
              ),
              // Raised glass bubble — same treatment as the floating nav's
              // active tab.
              indicator: BoxDecoration(
                color: isDark
                    ? c.textPrimary.withValues(alpha: 0.12)
                    : c.surface,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: c.glassBorder, width: 1),
              ),
              // No ink: a splash would now spill outside the visible pill.
              overlayColor: WidgetStateProperty.all(Colors.transparent),
              labelColor: c.textPrimary,
              unselectedLabelColor: c.textTertiary,
              labelStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
              unselectedLabelStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
              tabs: const [
                Tab(height: 52, text: 'Stats'),
                Tab(height: 52, text: 'History'),
                Tab(height: 52, text: 'Gear'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// First-load placeholder: profile header, tab pill and card shapes instead
/// of a blank screen with a spinner.
class _YouLoadingSkeleton extends StatelessWidget {
  const _YouLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget block(double h) => Container(
      height: h,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: c.textPrimary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.divider),
      ),
    );
    return Semantics(
      label: 'Loading your stats',
      excludeSemantics: true,
      child: SingleChildScrollView(
        key: const Key('you-loading-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        child: Column(
          children: [
            const _ProfileHeaderSkeleton(),
            Container(
              height: 36,
              margin: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              decoration: BoxDecoration(
                color: c.divider,
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(children: [block(150), block(180), block(120)]),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown in the header slot for the brief window before the profile resolves
/// (or if there's no auth user at all) so the layout never jumps.
class _ProfileHeaderSkeleton extends StatelessWidget {
  const _ProfileHeaderSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: c.divider,
        borderRadius: BorderRadius.circular(6),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(radius: 34, backgroundColor: c.divider),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  bar(140, 18),
                  const SizedBox(height: 8),
                  bar(90, 12),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          bar(double.infinity, 40),
          const SizedBox(height: 14),
          bar(double.infinity, 40),
        ],
      ),
    );
  }
}
