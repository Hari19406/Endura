// lib/screens/feed_screen.dart
//
// Tab 0 — the activity feed. Runs by athletes the signed-in user follows plus
// their own, newest first, with pull-to-refresh and keyset (cursor) pagination.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/activity_telemetry.dart';
import '../models/athlete_profile.dart';
import '../models/feed_run.dart';
import '../services/analytics_service.dart';
import '../services/run_photo_service.dart';
import '../services/social_service.dart';
import '../services/notifications_service.dart';
import '../theme/app_colors.dart';
import '../utils/date_format_utils.dart';
import '../utils/unit_utils.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/feed_media_carousel.dart';
import '../widgets/route_trace_painter.dart';
import '../widgets/run_comments_sheet.dart';
import '../widgets/run_photos_section.dart'
    show RunPhotoImage, resolveRunPhotoImages;
import '../widgets/run_share_card.dart' show showRunShareSheet;
import '../widgets/stats/stats_card.dart' show StatsPalette;
import 'activity_detail_screen.dart';
import 'run_photo_viewer_screen.dart';
import 'athlete_discovery_screen.dart';
import 'athlete_list_screen.dart' show AthleteAvatar;
import 'athlete_profile_screen.dart';
import 'notifications_screen.dart';
import '../widgets/cheer_summary.dart';
import '../widgets/glass_card.dart';
import '../widgets/report_run_sheet.dart';
import '../widgets/glass_header_actions.dart';

class FeedScreen extends StatefulWidget {
  /// Test seam: replaces [SocialService.fetchFriendsFeed] so widget tests can
  /// drive the loading / empty / populated / pagination states. Defaults to
  /// the real service.
  @visibleForTesting
  final Future<List<FeedRun>> Function({DateTime? before, int limit})?
  feedLoader;

  /// Test / dev-preview seam: handed to every [RunFeedCard] so mock feeds
  /// never call the real reaction service. Defaults to the real one.
  @visibleForTesting
  final Future<bool?> Function(int runId, {required bool currentlyReacted})?
  reactionToggler;

  /// Test seam: how many follow requests are waiting (the bell's badge).
  /// Defaults to [SocialService.followRequests].
  @visibleForTesting
  final Future<int> Function()? pendingRequestsLoader;

  /// Test seam: the signed-in user's id, to tell own runs from friends'.
  /// Defaults to [SocialService.currentUserId].
  @visibleForTesting
  final String? Function()? currentUserId;

  const FeedScreen({
    super.key,
    this.feedLoader,
    this.reactionToggler,
    this.pendingRequestsLoader,
    this.currentUserId,
  });

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen>
    with AutomaticKeepAliveClientMixin {
  static const _pageSize = 15;
  static const _infiniteScrollThreshold = 200.0;

  final ScrollController _scrollController = ScrollController();

  final List<FeedRun> _runs = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  Object? _error;

  @override
  bool get wantKeepAlive => true;

  /// Follow requests waiting — drives the dot on the bell.
  int _pendingRequests = 0;

  String? get _myId =>
      (widget.currentUserId ?? () => SocialService.instance.currentUserId)();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _load(refresh: true);
    _loadPendingRequests();
    NotificationsService.instance.seenTick.addListener(_loadPendingRequests);
  }

  Future<void> _loadPendingRequests() async {
    try {
      final count = widget.pendingRequestsLoader != null
          ? await widget.pendingRequestsLoader!()
          // Requests + cheers/comments/followers since Notifications was
          // last opened.
          : await NotificationsService.instance.unreadCount();
      if (mounted && count != _pendingRequests) {
        setState(() => _pendingRequests = count);
      }
    } catch (_) {
      // Badge is best-effort; a failed lookup just shows no dot.
    }
  }

  Future<void> _openNotifications() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const NotificationsScreen()),
    );
    // Requests may have been answered in there.
    _loadPendingRequests();
  }

  @override
  void dispose() {
    NotificationsService.instance.seenTick.removeListener(_loadPendingRequests);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore || _loading) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - _infiniteScrollThreshold) {
      _load();
    }
  }

  Future<void> _load({bool refresh = false}) async {
    if (refresh) {
      setState(() {
        _loading = _runs.isEmpty;
        _error = null;
      });
    } else {
      if (_loadingMore) return;
      setState(() => _loadingMore = true);
    }

    final before = refresh || _runs.isEmpty ? null : _runs.last.date;
    try {
      final load = widget.feedLoader ?? SocialService.instance.fetchFriendsFeed;
      final page = await load(before: before, limit: _pageSize);
      if (!mounted) return;
      setState(() {
        if (refresh) _runs.clear();
        _runs.addAll(page);
        _hasMore = page.length == _pageSize;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      // A failed load throws (it never comes back as an empty page), so the
      // cards already on screen are kept: an offline pull never wipes them.
      final hadRuns = _runs.isNotEmpty;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (!hadRuns) _error = e;
      });
      if (hadRuns) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                refresh
                    ? "Couldn't refresh the feed. Check your connection."
                    : "Couldn't load more runs. Check your connection.",
              ),
            ),
          );
      }
    }
  }

  void _openDiscovery() {
    HapticFeedback.lightImpact();
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AthleteDiscoveryScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = context.colors;
    return AmbientScaffold(
      safeArea: false,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        // Same title treatment as the You tab.
        title: Text(
          'Feed',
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
                onPressed: _openDiscovery,
              ),
              GlassHeaderAction(
                icon: PhosphorIconsRegular.bell,
                tooltip: 'Notifications',
                badgeCount: _pendingRequests,
                onPressed: _openNotifications,
              ),
            ],
          ),
        ],
      ),
      // extendBodyBehindAppBar (above) lets the ambient glow run behind the
      // now-transparent header, so the Scaffold no longer reserves that
      // space for us — push content below the status bar + app bar manually.
      body: Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + kToolbarHeight,
        ),
        child: RefreshIndicator(
          color: c.accent,
          onRefresh: () async {
            _loadPendingRequests();
            await _load(refresh: true);
          },
          child: _buildBody(),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) return const _FeedSkeleton();
    if (_error != null && _runs.isEmpty) {
      return _FeedMessage(
        icon: PhosphorIconsRegular.wifiSlash,
        title: "Couldn't load the feed",
        body: 'Check your connection and try again.',
        onRetry: () => _load(refresh: true),
      );
    }
    if (_runs.isEmpty) {
      return _EmptyFeed(onFindRunners: _openDiscovery);
    }

    return ListView.builder(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      // One trailing row: the load-more spinner, or the end-of-feed note.
      itemCount: _runs.length + 1,
      itemBuilder: (context, i) {
        if (i >= _runs.length && !_hasMore) {
          return Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
              'You’re all caught up',
              key: const Key('feed-end'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: StatsPalette.of(context).label,
              ),
            ),
          );
        }
        if (i >= _runs.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: RunFeedCard(
            run: _runs[i],
            isOwn: _myId != null && _runs[i].athleteId == _myId,
            reactionToggler: widget.reactionToggler,
            onTapAthlete: () {
              HapticFeedback.lightImpact();
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      AthleteProfileScreen(athleteId: _runs[i].athleteId),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ACTIVITY CARD
//
// Colours come from AppColors tokens (context.colors).
// ─────────────────────────────────────────────────────────────────────────────

class RunFeedCard extends StatefulWidget {
  final FeedRun run;
  final VoidCallback onTapAthlete;

  /// The signed-in athlete's own run: no "Report activity", and photos open
  /// without the report option.
  final bool isOwn;

  /// Test seam: overrides the report call. Defaults to
  /// [SocialService.reportRun].
  @visibleForTesting
  final Future<ReportResult> Function(int runId, ReportReason reason)? reporter;

  /// Test seam: overrides the persistence call [_toggleReaction] awaits, so a
  /// widget test can control exactly when it resolves (and with what) to
  /// deterministically observe the optimistic-then-settled sequence. Defaults
  /// to the real [SocialService.toggleReaction].
  @visibleForTesting
  final Future<bool?> Function(int runId, {required bool currentlyReacted})?
  reactionToggler;

  const RunFeedCard({
    super.key,
    required this.run,
    required this.onTapAthlete,
    this.isOwn = false,
    this.reactionToggler,
    this.reporter,
  });

  @override
  State<RunFeedCard> createState() => _RunFeedCardState();
}

class _RunFeedCardState extends State<RunFeedCard> {
  late bool _kudosed = widget.run.viewerReacted;
  late int _reactionCount = widget.run.reactionCount;
  late int _comments = widget.run.commentCount;

  /// A photo is being opened (the signed links are fetched first).
  bool _openingPhoto = false;

  FeedRun get run => widget.run;

  void _snack(String msg) {
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Opens the full activity detail view. Reaction / comment-count changes
  /// made in there are applied back onto this card immediately (via the
  /// screen's `onReactedChanged` / `onCommentCountChanged`), not just on pop —
  /// so they survive however the athlete leaves that screen.
  Future<void> _openActivity() {
    HapticFeedback.lightImpact();
    return Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ActivityDetailScreen(
          activity: ActivityDetail.fromFeedRun(
            run,
            commentCountOverride: _comments,
            reactionCountOverride: _reactionCount,
          ),
          initialReacted: _kudosed,
          onReactedChanged: (v) {
            if (mounted) setState(() => _kudosed = v);
          },
          onReactionCountChanged: (v) {
            if (mounted) setState(() => _reactionCount = v);
          },
          onCommentCountChanged: (v) {
            if (mounted) setState(() => _comments = v);
          },
        ),
      ),
    );
  }

  /// Real, persisted cheer — optimistic UI, rolled back on failure (offline,
  /// RLS denial, etc).
  Future<void> _toggleReaction() async {
    HapticFeedback.selectionClick();
    final wasReacted = _kudosed;
    final prevCount = _reactionCount;
    setState(() {
      _kudosed = !wasReacted;
      _reactionCount = prevCount + (_kudosed ? 1 : -1);
    });
    final toggle =
        widget.reactionToggler ?? SocialService.instance.toggleReaction;
    final result = await toggle(run.runId, currentlyReacted: wasReacted);
    if (!mounted) return;
    if (result == null) {
      setState(() {
        _kudosed = wasReacted;
        _reactionCount = prevCount;
      });
      _snack("Couldn't update your reaction — check your connection.");
    }
  }

  Future<void> _openComments() async {
    HapticFeedback.lightImpact();
    final count = await showRunCommentsSheet(
      context,
      runId: run.runId,
      initialCount: _comments,
    );
    if (mounted && count != _comments) setState(() => _comments = count);
  }

  /// The same branded image card Activity detail shares (map, stats, splits).
  Future<void> _share() async {
    HapticFeedback.lightImpact();
    await showRunShareSheet(
      context,
      shareRunDataFor(
        ActivityDetail.fromFeedRun(run),
        useMiles: UnitUtils.useMilesNotifier.value,
      ),
      source: 'feed',
    );
  }

  /// Double-tap on the media: react if not reacted yet (never un-reacts, so a
  /// stray double-tap can't take a reaction back).
  void _doubleTapReact() {
    if (!_kudosed) _toggleReaction();
  }

  /// Full-screen photo viewer, starting at [index].
  Future<void> _openPhoto(int index) async {
    if (_openingPhoto) return;
    HapticFeedback.lightImpact();
    Analytics.runPhotoOpened(own: widget.isOwn);
    final service = RunPhotoService.instance;
    setState(() => _openingPhoto = true);
    final List<RunPhotoImage> images;
    try {
      images = await resolveRunPhotoImages(service, run.photos);
    } catch (e) {
      debugPrint('[Feed] open photo failed: $e');
      if (mounted) {
        setState(() => _openingPhoto = false);
        _snack("Couldn't open the photo. Try again.");
      }
      return;
    }
    if (!mounted) return;
    setState(() => _openingPhoto = false);
    if (images.isEmpty) {
      _snack("Couldn't open the photo. Try again.");
      return;
    }
    await Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (_, _, _) => RunPhotoViewerScreen(
          images: images,
          initialIndex: index.clamp(0, images.length - 1),
          allowReport: !widget.isOwn,
          service: service,
        ),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  /// ⋯ → Report activity: pick a reason, file a real report.
  Future<void> _report() async {
    final reason = await showReportRunSheet(
      context,
      keyPrefix: 'feed-report-reason',
    );
    if (reason == null || !mounted) return;
    final report = widget.reporter ?? SocialService.instance.reportRun;
    final result = await report(run.runId, reason);
    if (!mounted) return;
    if (result != ReportResult.failed) {
      Analytics.capture(
        'feed_run_reported',
        properties: {'reason': reason.code},
      );
    }
    _snack(switch (result) {
      ReportResult.reported => "Thanks. We'll review this activity.",
      ReportResult.alreadyReported => "You've already reported this activity.",
      ReportResult.failed => "Couldn't send the report. Try again.",
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final points = run.points;
    // The card reads as one item for screen readers; its buttons (author,
    // menu, react, comments, share) stay separately focusable.
    return Semantics(
      container: true,
      label: _semanticSummary(),
      child: DecoratedBox(
        decoration: glassCardDecoration(c),
        child: Material(
          color: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _openActivity,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 6),
                        Text(
                          run.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                            letterSpacing: -0.2,
                            height: 1.3,
                          ),
                        ),
                        if (run.description case final text?) ...[
                          const SizedBox(height: 4),
                          Text(
                            text,
                            key: const Key('feed-run-description'),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              color: c.textSecondary,
                              height: 1.35,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        _stats(),
                        if (run.planName != null) ...[
                          const SizedBox(height: 12),
                          _planLine(),
                        ],
                        if (run.photos.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Stack(
                            alignment: Alignment.center,
                            children: [
                              FeedMediaCarousel(
                                photos: run.photos,
                                mapSlide: points.length > 1
                                    ? _map(points, height: null)
                                    : null,
                                onPhotoTap: _openPhoto,
                                onDoubleTap: _doubleTapReact,
                              ),
                              if (_openingPhoto)
                                const Positioned.fill(
                                  child: IgnorePointer(
                                    child: ColoredBox(
                                      color: Color(0x33000000),
                                      child: Center(
                                        child: SizedBox(
                                          key: Key('feed-photo-opening'),
                                          width: 28,
                                          height: 28,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ] else if (points.length > 1) ...[
                          const SizedBox(height: 12),
                          // No double-tap here: it would make every single
                          // tap on the map (→ open activity) wait ~300 ms.
                          _map(points),
                        ],
                        const SizedBox(height: 8),
                        Divider(height: 1, thickness: 1, color: c.divider),
                      ],
                    ),
                  ),
                  _socialBar(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _semanticSummary() {
    final useMiles = UnitUtils.useMilesNotifier.value;
    final d = UnitUtils.displayDistance(run.distanceKm, useMiles);
    final ago = relativeTime(run.date);
    return '${run.displayName}, ${run.title}, '
        '${d.toStringAsFixed(1)} ${useMiles ? 'miles' : 'kilometres'}, '
        '${ago == 'just now' || !RegExp(r'^\d').hasMatch(ago) ? ago : '$ago ago'}';
  }

  // ── Header ─────────────────────────────────────────────────────────────────

  Widget _header() {
    final c = context.colors;
    final p = StatsPalette.of(context);
    final meta = [
      relativeTime(run.date),
      if (run.location != null && run.location!.isNotEmpty) run.location!,
    ].join(' · ');
    return Row(
      children: [
        // Avatar + name are one 48dp-tall target to the athlete's profile.
        Expanded(
          child: Semantics(
            button: true,
            label: "View ${run.displayName}'s profile",
            excludeSemantics: true,
            child: InkWell(
              key: const Key('feed-card-athlete'),
              onTap: widget.onTapAthlete,
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    // Ring keeps the initials circle visible in light mode,
                    // where surfaceAlt is the same white as the card.
                    DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: c.border),
                      ),
                      child: AthleteAvatar(
                        athlete: AthleteProfile(
                          id: run.athleteId,
                          displayName: run.displayName,
                          avatarUrl: run.avatarUrl,
                        ),
                        radius: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  run.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: c.textPrimary,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                              ),
                              if (run.isSubscribed) ...[
                                const SizedBox(width: 5),
                                Icon(
                                  PhosphorIconsFill.sealCheck,
                                  size: 14,
                                  color: p.chart,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            meta,
                            key: const Key('feed-card-meta'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: p.label),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        PopupMenuButton<String>(
          tooltip: 'More options',
          icon: Icon(
            PhosphorIconsRegular.dotsThree,
            size: 20,
            color: c.textSecondary,
          ),
          color: c.surfaceAlt,
          onSelected: (v) {
            if (v == 'profile') {
              widget.onTapAthlete();
            } else if (v == 'report') {
              _report();
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'profile',
              child: Text(
                'View profile',
                style: TextStyle(color: c.textPrimary),
              ),
            ),
            if (!widget.isOwn)
              PopupMenuItem(
                value: 'report',
                child: Text(
                  'Report activity',
                  style: TextStyle(color: c.textPrimary),
                ),
              ),
          ],
        ),
      ],
    );
  }

  // ── Stats: distance as the hero, then pace / time / elevation ─────────────

  Widget _stats() {
    return ValueListenableBuilder<bool>(
      valueListenable: UnitUtils.useMilesNotifier,
      builder: (context, useMiles, _) {
        final p = StatsPalette.of(context);
        final unit = UnitUtils.unitLabel(useMiles);
        final distance = _StatCell(
          key: const Key('feed-stat-distance'),
          label: 'Distance',
          value: UnitUtils.displayDistance(
            run.distanceKm,
            useMiles,
          ).toStringAsFixed(1),
          unit: unit,
          hero: true,
          palette: p,
        );
        final rest = [
          _StatCell(
            key: const Key('feed-stat-pace'),
            label: 'Pace',
            value: UnitUtils.formatPaceString(run.averagePace, useMiles),
            unit: UnitUtils.perUnitLabel(useMiles),
            palette: p,
          ),
          _StatCell(
            key: const Key('feed-stat-time'),
            label: 'Time',
            value: _fmtDuration(run.durationSeconds),
            palette: p,
          ),
          _StatCell(
            key: const Key('feed-stat-elevation'),
            label: 'Elev',
            value: run.elevationGain > 0
                ? '${run.elevationGain.round()}'
                : '--',
            unit: run.elevationGain > 0 ? 'm' : null,
            palette: p,
          ),
        ];
        return _StatsRow(distance: distance, rest: rest);
      },
    );
  }

  // ── Training plan (info only) ──────────────────────────────────────────────

  Widget _planLine() {
    final c = context.colors;
    final p = StatsPalette.of(context);
    return Row(
      key: const Key('feed-card-plan'),
      children: [
        Icon(PhosphorIconsRegular.lightning, size: 16, color: p.chart),
        const SizedBox(width: 6),
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: run.planName!,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                if (run.planProgress != null)
                  TextSpan(text: ' · ${run.planProgress!}'),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: c.textSecondary),
          ),
        ),
      ],
    );
  }

  // ── Route preview ──────────────────────────────────────────────────────────

  /// [height] null = fill the parent (the map as a carousel slide).
  Widget _map(List<Map<String, double>> points, {double? height = 160}) {
    final c = context.colors;
    return Semantics(
      container: true,
      image: true,
      label: 'Route map',
      child: Container(
        key: const Key('feed-card-route'),
        height: height,
        width: double.infinity,
        decoration: BoxDecoration(
          color: c.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: c.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: CustomPaint(
          size: Size.infinite,
          painter: RouteTracePainter(
            points: points,
            color: StatsPalette.of(context).chart,
            strokeWidth: 3,
            padding: 14,
          ),
        ),
      ),
    );
  }

  // ── Social interaction bar ─────────────────────────────────────────────────

  Widget _socialBar() {
    final c = context.colors;
    final p = StatsPalette.of(context);
    return Row(
      children: [
        IconButton(
          key: const Key('feed-card-react'),
          tooltip: _kudosed ? 'Remove cheer' : 'Cheer',
          isSelected: _kudosed,
          icon: Icon(
            _kudosed ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
            size: 20,
            color: _kudosed ? p.chart : c.textSecondary,
          ),
          onPressed: _toggleReaction,
        ),
        // Faces + "You and 2 others cheered"; tap → who cheered.
        Expanded(
          child: CheerSummary(
            count: _reactionCount,
            viewerCheered: _kudosed,
            others: run.recentReactors,
            onTap: () => showCheersSheet(context, run.runId),
          ),
        ),
        Semantics(
          button: true,
          label: _comments == 1 ? 'Comments, 1' : 'Comments, $_comments',
          excludeSemantics: true,
          child: InkResponse(
            key: const Key('feed-card-comments'),
            onTap: _openComments,
            radius: 24,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(width: 8),
                  Icon(
                    PhosphorIconsRegular.chatCircle,
                    size: 19,
                    color: c.textSecondary,
                  ),
                  if (_comments > 0) ...[
                    const SizedBox(width: 6),
                    Text(
                      '$_comments',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: c.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          key: const Key('feed-card-share'),
          tooltip: 'Share',
          icon: Icon(
            PhosphorIconsRegular.export,
            size: 20,
            color: c.textSecondary,
          ),
          onPressed: _share,
        ),
      ],
    );
  }

  static String _fmtDuration(int totalSeconds) {
    if (totalSeconds <= 0) return '--';
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

/// One stat in the card's stat row: tracked caps label over a value with an
/// optional smaller unit. [hero] is the 28px distance.
class _StatCell extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final bool hero;
  final StatsPalette palette;

  const _StatCell({
    super.key,
    required this.label,
    required this.value,
    required this.palette,
    this.unit,
    this.hero = false,
  });

  TextStyle get _labelStyle => TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.7,
    color: palette.label,
  );

  TextStyle _valueStyle(Color color) => TextStyle(
    fontSize: hero ? 28 : 15,
    fontWeight: hero ? FontWeight.w800 : FontWeight.w700,
    letterSpacing: hero ? -1 : -0.2,
    height: hero ? 1.0 : null,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  TextStyle get _unitStyle => TextStyle(
    fontSize: hero ? 13 : 11,
    fontWeight: hero ? FontWeight.w600 : FontWeight.w500,
    color: palette.label,
  );

  double get _unitGap => hero ? 3 : 2;

  /// Natural width at [scaler] — what [_StatsRow] lays out by, so the text
  /// is never shrunk to fit.
  double naturalWidth(TextScaler scaler) {
    double measure(String text, TextStyle style) => (TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout()).width;
    final labelW = measure(label.toUpperCase(), _labelStyle);
    var valueW = measure(value, _valueStyle(const Color(0xFF000000)));
    if (unit != null) valueW += _unitGap + measure(unit!, _unitStyle);
    // +2: measuring value and unit separately comes out a fraction of a
    // pixel narrower than the laid-out baseline Row on some devices
    // ("15.1 km" overflowed by 0.39 px). The slack keeps it from spilling.
    return (labelW > valueW ? labelW : valueW).ceilToDouble() + 2;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final scaler = MediaQuery.textScalerOf(context);
    final valueText = Text(value, style: _valueStyle(c.textPrimary));
    final unitText = unit == null ? null : Text(unit!, style: _unitStyle);
    return LayoutBuilder(
      builder: (context, box) {
        // Normally value + unit sit on one baseline. Only when even this
        // cell's own row is too narrow (very large text on a small phone) do
        // they wrap — the text is never scaled down.
        final fits = naturalWidth(scaler) <= box.maxWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.clip,
              softWrap: false,
              style: _labelStyle,
            ),
            SizedBox(height: hero ? 2 : 3),
            if (fits)
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  valueText,
                  if (unitText != null) ...[
                    SizedBox(width: _unitGap),
                    unitText,
                  ],
                ],
              )
            else
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: _unitGap,
                children: [valueText, ?unitText],
              ),
          ],
        );
      },
    );
  }
}

/// Pace / time / elevation beside a content-sized distance when they fit at
/// the current width and text scale; otherwise distance on its own row with
/// the other three below (wrapping if even three-up won't fit). Text is never
/// shrunk to fit.
class _StatsRow extends StatelessWidget {
  final _StatCell distance;
  final List<_StatCell> rest;

  const _StatsRow({required this.distance, required this.rest});

  static const double _gap = 12;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final maxW = box.maxWidth;
        final distanceW = distance.naturalWidth(scaler);
        final restW = rest
            .map((s) => s.naturalWidth(scaler))
            .fold<double>(0, (m, w) => w > m ? w : m);

        // Distance column: its content, but at least 28% of the row so the
        // columns line up from card to card for everyday distances.
        final distanceCol = distanceW > maxW * 0.28 ? distanceW : maxW * 0.28;
        final perRest = (maxW - distanceCol - _gap) / rest.length;
        if (perRest >= restW + 4) {
          return Row(
            key: const Key('feed-stats-inline'),
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(width: distanceCol, child: distance),
              const SizedBox(width: _gap),
              for (final s in rest) Expanded(child: s),
            ],
          );
        }

        final threeUp = maxW / rest.length >= restW + 4;
        return Column(
          key: const Key('feed-stats-stacked'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            distance,
            const SizedBox(height: 10),
            if (threeUp)
              Row(children: [for (final s in rest) Expanded(child: s)])
            else
              Wrap(spacing: 16, runSpacing: 8, children: rest),
          ],
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// LOADING / EMPTY / ERROR STATES
// ─────────────────────────────────────────────────────────────────────────────

/// Two placeholder cards shaped like real ones, shown on first load.
class _FeedSkeleton extends StatelessWidget {
  const _FeedSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget bar(double w, double h, {double r = 6}) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: c.divider,
        borderRadius: BorderRadius.circular(r),
      ),
    );
    Widget card() => Container(
      padding: const EdgeInsets.all(16),
      decoration: glassCardDecoration(c),
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                bar(40, 40, r: 20),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    bar(box.maxWidth * 0.4, 14),
                    const SizedBox(height: 8),
                    bar(box.maxWidth * 0.25, 10),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            bar(box.maxWidth * 0.6, 16),
            const SizedBox(height: 16),
            Row(
              children: [
                bar(box.maxWidth * 0.28, 30),
                const SizedBox(width: 12),
                bar(box.maxWidth * 0.18, 30),
                const SizedBox(width: 12),
                bar(box.maxWidth * 0.18, 30),
              ],
            ),
            const SizedBox(height: 14),
            bar(box.maxWidth, 160, r: 8),
            const SizedBox(height: 18),
            bar(box.maxWidth * 0.4, 14),
          ],
        ),
      ),
    );
    return Semantics(
      label: 'Loading feed',
      child: ListView(
        key: const Key('feed-loading'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [card(), const SizedBox(height: 12), card()],
      ),
    );
  }
}

class _EmptyFeed extends StatelessWidget {
  final VoidCallback onFindRunners;
  const _EmptyFeed({required this.onFindRunners});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        16,
        56,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
          decoration: glassCardDecoration(c),
          child: Column(
            children: [
              Icon(PhosphorIconsRegular.users, size: 40, color: p.label),
              const SizedBox(height: 14),
              Text(
                'See what friends are up to',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Follow other runners and their workouts will show up here.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: c.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              // Primary CTA: the app's gradient pill (as on the paywall).
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: c.heroGradient,
                  borderRadius: BorderRadius.circular(28),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    key: const Key('feed-find-runners'),
                    onPressed: onFindRunners,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      foregroundColor: c.onAccent,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(28),
                      ),
                    ),
                    child: const Text(
                      'Find Runners',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FeedMessage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final VoidCallback? onRetry;
  const _FeedMessage({
    required this.icon,
    required this.title,
    required this.body,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        24,
        100,
        24,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Icon(icon, size: 40, color: StatsPalette.of(context).label),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          body,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: c.textSecondary, height: 1.4),
        ),
        if (onRetry != null) ...[
          const SizedBox(height: 20),
          Center(
            child: OutlinedButton(
              key: const Key('feed-retry'),
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(140, 48),
                foregroundColor: c.textPrimary,
                side: BorderSide(color: c.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              child: const Text(
                'Try again',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
