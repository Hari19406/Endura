// lib/screens/athlete_profile_screen.dart
//
// Strava-style athlete profile. `athleteId == null` (or == the signed-in user)
// renders the own-profile variant with an Edit button and a live Stats tab
// computed from local run history. Another athlete renders Follow / Follow
// back / Requested / Following, whether they follow you, who you follow that
// follows them, and an Activities tab; the menu reports or blocks them. A
// private athlete you don't follow shows only the header and a locked panel.
//
// A failed load is never shown as a fact: it's an error with Try again (or
// "–" / a retry line for the one part that failed).

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../engines/pr_engine.dart';
import '../models/athlete_profile.dart';
import '../models/feed_run.dart';
import '../models/shoe.dart';
import '../services/best_efforts_service.dart';
import '../services/profile_service.dart';
import '../services/run_photo_service.dart' show ReportResult;
import '../services/shoe_service.dart';
import '../services/social_service.dart';
import '../theme/app_colors.dart';
import '../utils/database_service.dart';
import '../utils/unit_utils.dart';
import '../widgets/athlete_profile_header.dart';
import '../widgets/glass_surface.dart';
import '../widgets/report_run_sheet.dart';
import '../widgets/shoe_edit_sheet.dart';
import '../widgets/shoe_locker_view.dart';
import 'athlete_list_screen.dart';
import 'edit_athlete_profile_screen.dart';
import 'feed_screen.dart' show RunFeedCard;
import '../widgets/ambient_scaffold.dart';
import '../widgets/glass_card.dart';

class AthleteProfileScreen extends StatefulWidget {
  /// Null → the signed-in user's own profile.
  final String? athleteId;

  /// Test seams for another athlete's profile.
  @visibleForTesting
  final SocialService? service;
  @visibleForTesting
  final Future<List<Shoe>> Function(String userId)? shoeLoader;

  const AthleteProfileScreen({
    super.key,
    this.athleteId,
    this.service,
    this.shoeLoader,
  });

  @override
  State<AthleteProfileScreen> createState() => _AthleteProfileScreenState();
}

class _AthleteProfileScreenState extends State<AthleteProfileScreen> {
  static const _pageSize = 10;

  final _scroll = ScrollController();

  /// The app bar shows the name only once the header has scrolled away.
  final _titleVisible = ValueNotifier<bool>(false);

  SocialService get _svc => widget.service ?? SocialService.instance;

  bool _loading = true;
  bool _failed = false;
  bool _isSelf = false;
  AthleteProfile? _profile;
  SocialCounts? _counts; // null = couldn't be read
  FollowState _followState = FollowState.none;
  bool _followsYou = false;
  String? _followedBy;
  bool _blocked = false;
  bool _followBusy = false;
  bool _blockBusy = false;

  List<Shoe>? _shoes; // null = couldn't be read
  Map<String, ShoeRunStats> _shoeStats = const {};
  _AthleteStats? _stats; // self only
  int _activityCount = 0;

  List<FeedRun> _runs = const [];
  bool _runsFailed = false;
  bool _runsMore = false;
  bool _runsBusy = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(
      () => _titleVisible.value = _scroll.hasClients && _scroll.offset > 72,
    );
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _titleVisible.dispose();
    super.dispose();
  }

  String? get _myId {
    if (widget.service != null) return widget.service!.currentUserId;
    return Supabase.instance.client.auth.currentUser?.id;
  }

  Future<void> _retry() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    await _load();
  }

  Future<void> _load() async {
    try {
      final myId = _myId;
      final targetId = widget.athleteId ?? myId;
      if (targetId == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      if (targetId == myId) {
        await _loadSelf(targetId);
      } else {
        await _loadOther(targetId, signedIn: myId != null);
      }
    } catch (e) {
      debugPrint('[AthleteProfile] load failed: $e');
      if (!mounted) return;
      // A failed refresh keeps what's already on screen.
      if (_profile != null) {
        _snack("Couldn't refresh. Try again.");
        setState(() => _loading = false);
      } else {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<SocialCounts?> _readCounts(String id) async {
    try {
      return await _svc.loadCounts(id);
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadSelf(String id) async {
    final profile = await ProfileService.instance.fetchAthleteProfile();
    if (profile == null) throw StateError('own profile unavailable');
    final counts = await _readCounts(id);
    final shoes = await ShoeService.instance.locker();
    final shoeStats = await ShoeService.instance.runStats();
    final runs = await DatabaseService.instance.getAllRuns();
    final bestEfforts = await DatabaseService.instance.getAllCategoryPRs();
    if (!mounted) return;
    setState(() {
      _isSelf = true;
      _profile = profile;
      _counts = counts;
      _shoes = shoes;
      _shoeStats = shoeStats;
      _stats = _AthleteStats.fromRuns(runs, bestEfforts);
      _activityCount = runs.length;
      _loading = false;
      _failed = false;
    });
  }

  Future<void> _loadOther(String id, {required bool signedIn}) async {
    final profile = await _svc.loadAthlete(id);
    if (profile == null) {
      if (mounted) {
        setState(() {
          _profile = null;
          _loading = false;
        });
      }
      return;
    }
    final blocked = await _svc.isBlocked(id);
    // The follow state must be right: failing here fails the load rather than
    // offering "Follow" to someone you already follow.
    var followState = FollowState.none;
    var followsYou = false;
    if (signedIn && !blocked) {
      followState = await _svc.followState(id);
      try {
        followsYou = (await _svc.relationshipsAmong([
          id,
        ])).followsYou.contains(id);
      } catch (_) {
        // Only the pill is missing.
      }
    }
    final followedBy = blocked || !signedIn
        ? null
        : await _svc.followedByLine(id);
    final counts = await _readCounts(id);
    final canView = !blocked && _svc.canView(profile, followState);

    List<Shoe>? shoes = const [];
    var runs = const <FeedRun>[];
    var runsFailed = false;
    if (canView) {
      try {
        shoes = await (widget.shoeLoader != null
            ? widget.shoeLoader!(id)
            : ShoeService.instance.locker(userId: id, throwOnError: true));
      } catch (_) {
        shoes = null;
      }
      try {
        runs = await _svc.fetchAthleteRuns(id, limit: _pageSize);
      } catch (_) {
        runsFailed = true;
      }
    }

    if (!mounted) return;
    setState(() {
      _isSelf = false;
      _profile = profile;
      _counts = counts;
      _followState = followState;
      _followsYou = followsYou;
      _followedBy = followedBy;
      _blocked = blocked;
      _shoes = shoes;
      _runs = runs;
      _runsFailed = runsFailed;
      _runsMore = runs.length >= _pageSize;
      _loading = false;
      _failed = false;
    });
  }

  Future<void> _loadMoreRuns() async {
    final p = _profile;
    if (p == null || _runsBusy) return;
    setState(() {
      _runsBusy = true;
      _runsFailed = false;
    });
    try {
      final next = await _svc.fetchAthleteRuns(
        p.id,
        before: _runs.isEmpty ? null : _runs.last.date,
        limit: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        _runs = [..._runs, ...next];
        _runsMore = next.length >= _pageSize;
        _runsBusy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _runsBusy = false;
        _runsFailed = true;
      });
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  // ── Block / report ───────────────────────────────────────────────────────

  Future<void> _block() async {
    final p = _profile;
    if (p == null || _blockBusy) return;
    final c = context.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: c.surface,
        title: Text(
          'Block ${p.name}?',
          style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
        ),
        content: Text(
          "They won't be able to find your profile or see your runs, and you "
          "won't see theirs. You'll stop following each other. We don't tell "
          'them.',
          style: TextStyle(color: c.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancel', style: TextStyle(color: c.textSecondary)),
          ),
          TextButton(
            key: const Key('profile-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Block',
              style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _blockBusy = true;
    final done = await _svc.blockAthlete(p.id);
    _blockBusy = false;
    if (!mounted) return;
    if (!done) {
      _snack("Couldn't block ${p.name}. Try again.");
      return;
    }
    _snack('${p.name} is blocked.');
    await _load();
  }

  Future<void> _unblock() async {
    final p = _profile;
    if (p == null || _blockBusy) return;
    _blockBusy = true;
    final done = await _svc.unblockAthlete(p.id);
    _blockBusy = false;
    if (!mounted) return;
    if (!done) {
      _snack("Couldn't unblock ${p.name}. Try again.");
      return;
    }
    _snack('${p.name} is unblocked.');
    await _load();
  }

  Future<void> _report() async {
    final p = _profile;
    if (p == null) return;
    final reason = await showReportRunSheet(
      context,
      keyPrefix: 'profile-report-reason',
      title: 'Report ${p.name}',
    );
    if (reason == null || !mounted) return;
    final result = await _svc.reportAthlete(p.id, reason);
    if (!mounted) return;
    _snack(switch (result) {
      ReportResult.reported => "Thanks. We'll review this profile.",
      ReportResult.alreadyReported => "You've already reported this profile.",
      ReportResult.failed => "Couldn't send the report. Try again.",
    });
  }

  /// Whether the header's details below it (stats, gear, lists) are
  /// visible: yourself, a public athlete, or an accepted follow.
  bool get _canView =>
      _isSelf ||
      (!_blocked && _profile != null && _svc.canView(_profile!, _followState));

  Future<void> _toggleFollow() async {
    final p = _profile;
    if (p == null || _followBusy) return;
    final from = _followState;

    // Unfollowing a private athlete loses access — confirm first.
    if (from == FollowState.following && !p.isPublic) {
      final c = context.colors;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: c.surface,
          title: Text(
            'Unfollow ${p.name}?',
            style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
          ),
          content: Text(
            "Their account is private. You'll need to send a new request "
            'to see their runs again.',
            style: TextStyle(color: c.textSecondary, height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('Cancel', style: TextStyle(color: c.textSecondary)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                'Unfollow',
                style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    // Optimistic: flip the button (and the follower count, which only an
    // accepted follow changes) immediately.
    final prevCounts = _counts;
    SocialCounts? shifted(int by) => prevCounts == null
        ? null
        : SocialCounts(
            followers: (prevCounts.followers + by).clamp(0, 1 << 30),
            following: prevCounts.following,
          );
    final guess = from == FollowState.none
        ? (p.isPublic ? FollowState.following : FollowState.requested)
        : FollowState.none;
    int delta(FollowState a, FollowState b) =>
        (b == FollowState.following ? 1 : 0) -
        (a == FollowState.following ? 1 : 0);
    setState(() {
      _followBusy = true;
      _followState = guess;
      _counts = shifted(delta(from, guess));
    });

    final result = await _svc.toggleFollow(p.id, from: from, source: 'profile');
    if (!mounted) return;
    setState(() {
      _followBusy = false;
      if (result == null) {
        // Write failed — roll back to the pre-tap state.
        _followState = from;
        _counts = prevCounts;
      } else {
        _counts = shifted(delta(from, result));
        _followState = result;
      }
    });
    if (result == null) {
      _snack("Couldn't update. Try again.");
    } else if (!p.isPublic) {
      // Access changed with the follow: reload what's visible.
      await _load();
    }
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

  Future<void> _openList(AthleteListMode mode) async {
    final id = _profile!.id;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AthleteListScreen(userId: id, mode: mode),
      ),
    );
    // Counts may have changed in there.
    final counts = await _readCounts(id);
    if (mounted && counts != null) setState(() => _counts = counts);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = _profile;
    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: ValueListenableBuilder<bool>(
          valueListenable: _titleVisible,
          builder: (_, visible, _) => AnimatedOpacity(
            key: const Key('profile-title'),
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 150),
            child: Text(
              p?.name ?? '',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: c.textPrimary,
                fontSize: 18,
              ),
            ),
          ),
        ),
        actions: [
          if (p != null && !_isSelf && _myId != null)
            PopupMenuButton<String>(
              key: const Key('profile-menu'),
              tooltip: 'More options',
              color: c.surface,
              icon: Icon(
                PhosphorIconsRegular.dotsThree,
                color: c.textPrimary,
                size: 24,
              ),
              onSelected: (v) => switch (v) {
                'report' => _report(),
                'unblock' => _unblock(),
                _ => _block(),
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'report',
                  child: Text('Report', style: TextStyle(color: c.textPrimary)),
                ),
                PopupMenuItem(
                  value: _blocked ? 'unblock' : 'block',
                  child: Text(
                    _blocked ? 'Unblock' : 'Block',
                    style: TextStyle(
                      color: _blocked ? c.textPrimary : c.danger,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _header() => AthleteProfileHeader(
    profile: _profile!,
    counts: _counts ?? SocialCounts.zero,
    countsKnown: _counts != null,
    isSelf: _isSelf,
    followState: _followState,
    followsYou: _followsYou,
    followedBy: _followedBy,
    isBlocked: _blocked,
    onUnblock: _unblock,
    activityCount: _isSelf ? _activityCount : null,
    onEditProfile: _isSelf ? _editProfile : null,
    onToggleFollow: _isSelf ? null : _toggleFollow,
    onTapFollowers: !_canView
        ? null
        : () => _openList(AthleteListMode.followers),
    onTapFollowing: !_canView
        ? null
        : () => _openList(AthleteListMode.following),
  );

  Widget _buildBody(BuildContext context) {
    final c = context.colors;
    if (_loading) return const _ProfileSkeleton();
    if (_failed) {
      return _LoadError(text: "Couldn't load this profile.", onRetry: _retry);
    }
    if (_profile == null) return _NotFound(isSelf: widget.athleteId == null);

    // Locked (private or blocked): one scroll, so nothing can overflow.
    if (!_canView) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            _header(),
            _blocked
                ? _BlockedPanel(name: _profile!.name)
                : const _PrivateAccountPanel(),
          ],
        ),
      );
    }

    final tabs = [if (!_isSelf) 'Activities', 'Stats', 'Gear'];
    return DefaultTabController(
      key: ValueKey(tabs.length),
      length: tabs.length,
      child: RefreshIndicator(
        onRefresh: _load,
        notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
        // The header scrolls away; the tab bar then stays at the top.
        child: NestedScrollView(
          controller: _scroll,
          headerSliverBuilder: (_, _) => [SliverToBoxAdapter(child: _header())],
          body: Column(
            children: [
              TabBar(
                indicatorColor: c.accent,
                indicatorWeight: 2,
                labelColor: c.textPrimary,
                unselectedLabelColor: c.textTertiary,
                labelStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                tabs: [for (final t in tabs) Tab(text: t)],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    if (!_isSelf) _activitiesTab(context),
                    _statsTab(context),
                    _gearTab(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A centred message inside a tab that can still scroll the header.
  Widget _fill(Widget child) => CustomScrollView(
    physics: const AlwaysScrollableScrollPhysics(),
    slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
  );

  // ── Activities tab ───────────────────────────────────────────────────────

  Widget _activitiesTab(BuildContext context) {
    if (_runs.isEmpty) {
      return _fill(
        _runsFailed
            ? _LoadError(
                text: "Couldn't load activities.",
                onRetry: _loadMoreRuns,
              )
            : const _Placeholder(
                icon: PhosphorIconsRegular.personSimpleRun,
                text: 'No activities to show.',
              ),
      );
    }
    return ListView.builder(
      key: const Key('profile-activities'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: _runs.length + (_runsMore || _runsFailed ? 1 : 0),
      itemBuilder: (context, i) {
        if (i >= _runs.length) {
          return _runsFailed
              ? _LoadError(text: "Couldn't load more.", onRetry: _loadMoreRuns)
              : Center(
                  child: TextButton(
                    key: const Key('profile-more-runs'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(120, 48),
                    ),
                    onPressed: _runsBusy ? null : _loadMoreRuns,
                    child: Text(_runsBusy ? 'Loading…' : 'Show more'),
                  ),
                );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: RunFeedCard(
            key: ValueKey('profile-run-${_runs[i].runId}'),
            run: _runs[i],
            onTapAthlete: () {}, // already on their profile
          ),
        );
      },
    );
  }

  // ── Stats tab ────────────────────────────────────────────────────────────

  Widget _statsTab(BuildContext context) {
    if (!_isSelf) return _publicStatsTab(context);
    final s = _stats;
    if (s == null || s.totalActivities == 0) {
      return _fill(
        const _Placeholder(
          icon: PhosphorIconsRegular.chartLine,
          text: 'No runs yet. Your stats will appear here.',
        ),
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: UnitUtils.useMilesNotifier,
      builder: (context, useMiles, _) {
        final unit = UnitUtils.unitLabel(useMiles);
        final pr = PREngine(
          s.prRuns,
          bestEfforts: s.bestEfforts,
          useMiles: useMiles,
        ).calculate();
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            _cardLabel(context, 'THIS WEEK'),
            const SizedBox(height: 12),
            _statRow(context, [
              _Metric(
                UnitUtils.displayDistance(
                  s.weekKm,
                  useMiles,
                ).toStringAsFixed(1),
                unit,
              ),
              _Metric(_fmtDuration(s.weekSeconds), 'time'),
              _Metric(s.weekRuns.toString(), s.weekRuns == 1 ? 'run' : 'runs'),
            ]),
            const SizedBox(height: 24),
            _cardLabel(context, 'ALL-TIME'),
            const SizedBox(height: 12),
            _statRow(context, [
              _Metric(
                UnitUtils.displayDistance(
                  s.totalKm,
                  useMiles,
                ).toStringAsFixed(0),
                unit,
              ),
              _Metric(_fmtDuration(s.totalSeconds), 'time'),
              _Metric(s.totalActivities.toString(), 'runs'),
            ]),
            const SizedBox(height: 12),
            _statRow(context, [
              _Metric(s.totalElevationM.toStringAsFixed(0), 'm elev'),
            ]),
            const SizedBox(height: 24),
            _cardLabel(context, 'PERSONAL RECORDS'),
            const SizedBox(height: 12),
            ...pr.allEntries.map((e) => _prRow(context, e)),
          ],
        );
      },
    );
  }

  Widget _prRow(BuildContext context, PREntry e) {
    final c = context.colors;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: glassCardDecoration(c),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            e.label.toUpperCase(),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: c.textTertiary,
              letterSpacing: 0.8,
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                e.value,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (e.unit != null) ...[
                const SizedBox(width: 4),
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    e.unit!,
                    style: TextStyle(fontSize: 11, color: c.textTertiary),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// Another athlete: high-level figures read from the denormalized aggregate
  /// columns on `profiles` (the raw `runs` table stays RLS-private).
  Widget _publicStatsTab(BuildContext context) {
    final p = _profile!;
    if (!p.hasPublicStats) {
      return _fill(
        const _Placeholder(
          icon: PhosphorIconsRegular.chartLine,
          text: 'No public stats yet.',
        ),
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: UnitUtils.useMilesNotifier,
      builder: (context, useMiles, _) {
        final unit = UnitUtils.unitLabel(useMiles);
        final km = p.totalDistanceMeters / 1000.0;
        final prs = <PREntry>[
          if (p.best5kSeconds != null)
            PREntry(label: 'Best 5K', value: _fmtClock(p.best5kSeconds!)),
          if (p.best10kSeconds != null)
            PREntry(label: 'Best 10K', value: _fmtClock(p.best10kSeconds!)),
          if (p.bestHalfMarathonSeconds != null)
            PREntry(
              label: 'Best half',
              value: _fmtClock(p.bestHalfMarathonSeconds!),
            ),
        ];
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            _cardLabel(context, 'ALL-TIME'),
            const SizedBox(height: 12),
            _statRow(context, [
              _Metric(
                UnitUtils.displayDistance(km, useMiles).toStringAsFixed(0),
                unit,
              ),
              _Metric(_fmtDuration(p.totalMovingSeconds), 'time'),
              _Metric(p.totalRuns.toString(), 'runs'),
            ]),
            const SizedBox(height: 12),
            _statRow(context, [
              _Metric(p.totalElevationMeters.toString(), 'm elev'),
            ]),
            if (prs.isNotEmpty) ...[
              const SizedBox(height: 24),
              _cardLabel(context, 'PERSONAL RECORDS'),
              const SizedBox(height: 12),
              ...prs.map((e) => _prRow(context, e)),
            ],
          ],
        );
      },
    );
  }

  static String _fmtClock(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    final mm = m.toString().padLeft(h > 0 ? 2 : 1, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  // ── Gear tab ─────────────────────────────────────────────────────────────

  Widget _gearTab(BuildContext context) {
    final shoes = _shoes;
    if (shoes == null) {
      return _fill(
        _LoadError(text: "Couldn't load their gear.", onRetry: _load),
      );
    }
    final locker = ShoeLockerView(
      shoes: shoes,
      runStats: _shoeStats,
      editable: _isSelf,
      onAdd: _isSelf ? () => _addOrEditShoe() : null,
      onEdit: _isSelf ? (s) => _addOrEditShoe(s) : null,
    );
    // The empty locker is a centred block, not a list.
    return shoes.isEmpty ? _fill(locker) : locker;
  }

  // ── small helpers ────────────────────────────────────────────────────────

  Widget _cardLabel(BuildContext context, String text) => Text(
    text,
    style: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: context.colors.textTertiary,
      letterSpacing: 1.2,
    ),
  );

  Widget _statRow(BuildContext context, List<_Metric> metrics) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 4),
      decoration: glassCardDecoration(
        c,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: metrics
            .map(
              (m) => Expanded(
                child: Column(
                  children: [
                    Text(
                      m.value,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                        letterSpacing: -0.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      m.label,
                      style: TextStyle(fontSize: 11, color: c.textTertiary),
                    ),
                  ],
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  static String _fmtDuration(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    if (h > 0) return m > 0 ? '${h}h ${m}m' : '${h}h';
    return '${m}m';
  }
}

// ── value types ────────────────────────────────────────────────────────────

class _Metric {
  final String value;
  final String label;
  _Metric(this.value, this.label);
}

class _AthleteStats {
  final double weekKm;
  final int weekSeconds;
  final int weekRuns;
  final double totalKm;
  final int totalSeconds;
  final int totalActivities;
  final double totalElevationM;
  final List<Run> prRuns;

  /// The athlete's #1 Best Effort per distance — the source of the 5K / 10K /
  /// half / marathon records (see PREngine).
  final Map<DistanceCategory, BestEffortRecord> bestEfforts;

  _AthleteStats({
    required this.weekKm,
    required this.weekSeconds,
    required this.weekRuns,
    required this.totalKm,
    required this.totalSeconds,
    required this.totalActivities,
    required this.totalElevationM,
    required this.prRuns,
    required this.bestEfforts,
  });

  factory _AthleteStats.fromRuns(
    List<RunRecord> runs,
    Map<DistanceCategory, BestEffortRecord> bestEfforts,
  ) {
    final now = DateTime.now();
    final monday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: now.weekday - 1));

    double weekKm = 0, totalKm = 0, elev = 0;
    int weekSec = 0, totalSec = 0, weekRuns = 0;
    final prRuns = <Run>[];

    for (final r in runs) {
      totalKm += r.distanceKm;
      totalSec += r.durationSeconds;
      elev += r.elevationGain;
      prRuns.add(
        Run(
          distanceKm: r.distanceKm,
          durationSeconds: r.durationSeconds,
          date: r.date,
        ),
      );
      if (!r.date.isBefore(monday)) {
        weekKm += r.distanceKm;
        weekSec += r.durationSeconds;
        weekRuns++;
      }
    }

    return _AthleteStats(
      weekKm: weekKm,
      weekSeconds: weekSec,
      weekRuns: weekRuns,
      totalKm: totalKm,
      totalSeconds: totalSec,
      totalActivities: runs.length,
      totalElevationM: elev,
      prRuns: prRuns,
      bestEfforts: bestEfforts,
    );
  }
}

// ── small widgets ──────────────────────────────────────────────────────────

class _Placeholder extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Placeholder({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: c.textTertiary),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: c.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotFound extends StatelessWidget {
  final bool isSelf;
  const _NotFound({required this.isSelf});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          isSelf
              ? 'Sign in to set up your athlete profile.'
              : 'This profile is unavailable.',
          textAlign: TextAlign.center,
          style: TextStyle(color: c.textSecondary),
        ),
      ),
    );
  }
}

/// Shown under a private athlete's header until you're an accepted follower.
class _PrivateAccountPanel extends StatelessWidget {
  const _PrivateAccountPanel();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      key: const Key('private-account-panel'),
      children: [
        Divider(height: 1, color: c.divider),
        const SizedBox(height: 48),
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: c.textPrimary, width: 1.5),
          ),
          child: Icon(
            PhosphorIconsRegular.lock,
            size: 28,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'This account is private',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Text(
            'Follow this athlete to see their runs, stats and gear.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: c.textTertiary, height: 1.4),
          ),
        ),
      ],
    );
  }
}

/// Shown under the header of someone you've blocked.
class _BlockedPanel extends StatelessWidget {
  final String name;
  const _BlockedPanel({required this.name});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      key: const Key('blocked-panel'),
      padding: const EdgeInsets.fromLTRB(40, 32, 40, 0),
      child: Column(
        children: [
          Icon(PhosphorIconsRegular.prohibit, size: 40, color: c.textTertiary),
          const SizedBox(height: 12),
          Text(
            'You blocked $name',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "You won't see each other's runs, comments or cheers.",
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: c.textTertiary, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _LoadError extends StatelessWidget {
  final String text;
  final VoidCallback onRetry;
  const _LoadError({required this.text, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              PhosphorIconsRegular.wifiSlash,
              size: 32,
              color: c.textTertiary,
            ),
            const SizedBox(height: 10),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: c.textSecondary),
            ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(96, 48)),
              onPressed: onRetry,
              child: Text(
                'Try again',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Header-shaped placeholders while the profile loads.
class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton();

  @override
  Widget build(BuildContext context) {
    final fill = context.colors.textPrimary.withValues(alpha: 0.07);
    Widget bar(double? w, double h, [double r = 6]) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(r),
      ),
    );
    return Semantics(
      label: 'Loading profile',
      child: ListView(
        key: const Key('profile-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        children: [
          Row(
            children: [
              bar(68, 68, 34),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  bar(150, 18),
                  const SizedBox(height: 8),
                  bar(100, 11),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [bar(64, 34), bar(64, 34), bar(64, 34)],
          ),
          const SizedBox(height: 20),
          bar(null, 48, 10),
          const SizedBox(height: 28),
          bar(null, 180, 10),
          const SizedBox(height: 12),
          bar(null, 180, 10),
        ],
      ),
    );
  }
}
