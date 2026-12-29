import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/athlete_profile.dart';
import '../services/notifications_service.dart';
import '../services/social_service.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_scaffold.dart';
import 'athlete_list_screen.dart' show AthleteAvatar, confirmUnfollowPrivate;
import 'athlete_profile_screen.dart';
import 'open_own_run.dart';
import 'settings_screen.dart';

/// Notifications: follow requests to confirm or decline on top, then recent
/// activity — cheers and comments on your runs and new followers — with a
/// dot on anything new since you last looked.
class NotificationsScreen extends StatefulWidget {
  /// Test seam: replaces [SocialService.followRequests].
  @visibleForTesting
  final Future<List<AthleteProfile>> Function()? requestsLoader;

  /// Test seam: replaces [NotificationsService.recentActivity].
  @visibleForTesting
  final Future<List<ActivityItem>> Function()? activityLoader;

  /// Test seam: replaces [NotificationsService.lastSeen] / markSeen.
  @visibleForTesting
  final Future<DateTime?> Function()? lastSeenLoader;

  const NotificationsScreen({
    super.key,
    this.requestsLoader,
    this.activityLoader,
    this.lastSeenLoader,
    this.relationshipsLoader,
    this.followToggler,
  });

  /// Test seam: replaces [SocialService.relationshipsAmong].
  @visibleForTesting
  final Future<AthleteRelationships> Function(List<String> ids)?
  relationshipsLoader;

  /// Test seam: replaces [SocialService.toggleFollow].
  @visibleForTesting
  final Future<FollowState?> Function(String id, FollowState from)?
  followToggler;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AthleteProfile>? _requests;
  List<ActivityItem>? _activity;
  bool _requestsFailed = false;
  bool _activityFailed = false;
  bool _loading = true;
  final Set<String> _busy = {};

  /// Your follow state toward each follower in the activity list. A follower
  /// missing here (lookup failed) gets no button rather than a wrong one.
  final Map<String, FollowState> _followState = {};
  final Set<String> _followBusy = {};

  /// Name taps in activity rows (one recognizer per row, disposed with the
  /// screen).
  final Map<String, TapGestureRecognizer> _nameTaps = {};

  TapGestureRecognizer _nameTap(ActivityItem i) => _nameTaps.putIfAbsent(
    '${i.kind.name}-${i.actorId}-${i.runId}-${i.createdAt.microsecondsSinceEpoch}',
    () => TapGestureRecognizer()..onTap = () => _openProfile(i.actorId),
  )..onTap = () => _openProfile(i.actorId);

  @override
  void dispose() {
    for (final r in _nameTaps.values) {
      r.dispose();
    }
    super.dispose();
  }

  /// "Last seen" as of opening this screen — items newer than it get a dot
  /// for this visit, even though opening marks everything seen.
  DateTime? _seenBefore;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      _seenBefore = widget.lastSeenLoader != null
          ? await widget.lastSeenLoader!()
          : await NotificationsService.instance.lastSeen();
    } catch (_) {}
    await _load();
    if (widget.lastSeenLoader == null) {
      try {
        await NotificationsService.instance.markSeen();
      } catch (_) {}
    }
  }

  Future<void> _load() async {
    setState(() {
      _requestsFailed = false;
      _activityFailed = false;
    });
    await Future.wait([_loadRequests(), _loadActivity()]);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadRequests() async {
    try {
      final requests = widget.requestsLoader != null
          ? await widget.requestsLoader!()
          : await SocialService.instance.followRequests();
      if (mounted) setState(() => _requests = requests);
    } catch (_) {
      if (mounted) setState(() => _requestsFailed = true);
    }
  }

  Future<void> _loadActivity() async {
    try {
      final items = widget.activityLoader != null
          ? await widget.activityLoader!()
          : await NotificationsService.instance.recentActivity();
      await _loadFollowStates(items);
      if (mounted) setState(() => _activity = items);
    } catch (e) {
      debugPrint('[Notifications] activity load failed: $e');
      if (mounted) setState(() => _activityFailed = true);
    }
  }

  Future<void> _loadFollowStates(List<ActivityItem> items) async {
    final ids = {
      for (final i in items)
        if (i.kind == ActivityKind.follow) i.actorId,
    }.toList();
    if (ids.isEmpty) return;
    try {
      final rel = widget.relationshipsLoader != null
          ? await widget.relationshipsLoader!(ids)
          : await SocialService.instance.relationshipsAmong(ids);
      if (!mounted) return;
      setState(() {
        for (final id in ids) {
          _followState[id] = rel.stateOf(id);
        }
      });
    } catch (e) {
      debugPrint('[Notifications] follow state load failed: $e');
    }
  }

  Future<void> _toggleFollow(AthleteProfile a) async {
    final from = _followState[a.id];
    if (from == null || _followBusy.contains(a.id)) return;
    HapticFeedback.lightImpact();
    if (from == FollowState.following && !a.isPublic) {
      if (!await confirmUnfollowPrivate(context, a.name) || !mounted) return;
    }
    setState(() => _followBusy.add(a.id));
    final next = widget.followToggler != null
        ? await widget.followToggler!(a.id, from)
        : await SocialService.instance.toggleFollow(
            a.id,
            from: from,
            source: 'notifications',
          );
    if (!mounted) return;
    setState(() {
      _followBusy.remove(a.id);
      if (next != null) _followState[a.id] = next;
    });
    if (next == null) _snack("Couldn't update. Try again.");
  }

  bool _isNew(ActivityItem i) {
    final seen = _seenBefore;
    return seen == null || i.createdAt.isAfter(seen.toLocal());
  }

  Future<void> _confirm(AthleteProfile a) async {
    if (_busy.contains(a.id)) return;
    HapticFeedback.lightImpact();
    setState(() => _busy.add(a.id));
    final ok = await SocialService.instance.acceptRequest(a.id);
    if (!mounted) return;
    setState(() {
      _busy.remove(a.id);
      if (ok) _requests?.removeWhere((r) => r.id == a.id);
    });
    _snack(
      ok
          ? '${a.name} can now follow you.'
          : "Couldn't update the request. Try again.",
    );
    // They're a follower now: show their row, with "Follow back".
    if (ok) await _loadActivity();
  }

  /// Decline with Undo: the row goes at once, the request is only removed
  /// on the server once the Undo snackbar closes without Undo.
  void _decline(AthleteProfile a) {
    HapticFeedback.lightImpact();
    final index = _requests?.indexWhere((r) => r.id == a.id) ?? -1;
    if (index < 0) return;
    setState(() => _requests!.removeAt(index));
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    final controller = messenger.showSnackBar(
      SnackBar(
        content: const Text('Request declined.'),
        duration: const Duration(seconds: 5),
        action: SnackBarAction(label: 'Undo', onPressed: () {}),
      ),
    );
    controller.closed.then((reason) async {
      if (reason == SnackBarClosedReason.action) {
        if (mounted) {
          setState(() {
            final list = _requests ?? <AthleteProfile>[];
            list.insert(index.clamp(0, list.length), a);
            _requests = list;
          });
        }
        return;
      }
      final ok = await SocialService.instance.removeFollower(a.id);
      if (!ok && mounted) {
        setState(() {
          final list = _requests ?? <AthleteProfile>[];
          list.insert(index.clamp(0, list.length), a);
          _requests = list;
        });
        _snack("Couldn't decline the request. Try again.");
      }
    });
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openProfile(String id) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AthleteProfileScreen(athleteId: id)),
    );
    // They may have been followed or unfollowed over there.
    if (mounted && _followState.containsKey(id)) {
      await _loadFollowStates(_activity ?? const []);
    }
  }

  void _openItem(ActivityItem i) {
    HapticFeedback.selectionClick();
    final runId = i.runId;
    if (i.kind != ActivityKind.follow && runId != null) {
      openOwnRunByCloudId(context, runId);
    } else {
      _openProfile(i.actorId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AmbientScaffold(
      // Glow runs behind the transparent header; the default SafeArea still
      // keeps content below it (Scaffold adds the bar height to the inset).
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          'Notifications',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
            fontSize: 18,
            letterSpacing: -0.5,
          ),
        ),
        centerTitle: false,
        elevation: 0,
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: 'Back',
          icon: Icon(PhosphorIconsRegular.arrowLeft, color: c.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            key: const Key('notifications-settings'),
            tooltip: 'Notification settings',
            icon: Icon(PhosphorIconsRegular.gear, color: c.textPrimary),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const _SkeletonRows();
    final requests = _requests ?? const <AthleteProfile>[];
    final activity = _activity ?? const <ActivityItem>[];
    final nothing = requests.isEmpty && activity.isEmpty && !_activityFailed;

    if (nothing || (_requestsFailed && _activityFailed)) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          children: [
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.7,
              child: (_requestsFailed && _activityFailed)
                  ? _Failure(onRetry: _load)
                  : const _AllCaughtUp(),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (requests.isNotEmpty) ...[
            _sectionLabel('FOLLOW REQUESTS · ${requests.length}'),
            for (final a in requests) _requestRow(context, a),
            const SizedBox(height: 12),
          ],
          _sectionLabel('ACTIVITY'),
          if (_activityFailed)
            _inlineNote(
              "Couldn't load recent activity. Pull down to try again.",
            )
          else if (activity.isEmpty)
            _inlineNote('No cheers, comments or new followers in 30 days.')
          else
            for (final i in activity) _activityRow(context, i),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: c.textTertiary,
            letterSpacing: 1.2,
          ),
        ),
      ),
    );
  }

  Widget _inlineNote(String text) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Text(text, style: TextStyle(fontSize: 13, color: c.textTertiary)),
    );
  }

  Widget _requestRow(BuildContext context, AthleteProfile a) {
    final c = context.colors;
    final busy = _busy.contains(a.id);
    // At large text sizes the two buttons would eat the whole row, so they
    // drop under the name instead of sitting beside it.
    if (MediaQuery.textScalerOf(context).scale(10) >= 14) {
      return InkWell(
        key: ValueKey('request-${a.id}'),
        onTap: () => _openProfile(a.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AthleteAvatar(athlete: a, radius: 20),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: c.textPrimary,
                      ),
                    ),
                    Text(
                      'wants to follow you',
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                    const SizedBox(height: 8),
                    if (busy)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _pill(
                            context,
                            key: ValueKey('confirm-${a.id}'),
                            label: 'Confirm',
                            spoken: "Confirm ${a.name}'s follow request",
                            filled: true,
                            onTap: () => _confirm(a),
                          ),
                          _pill(
                            context,
                            key: ValueKey('decline-${a.id}'),
                            label: 'Decline',
                            spoken: "Decline ${a.name}'s follow request",
                            filled: false,
                            onTap: () => _decline(a),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ListTile(
      key: ValueKey('request-${a.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      onTap: () => _openProfile(a.id),
      leading: AthleteAvatar(athlete: a, radius: 20),
      title: Text(
        a.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: FontWeight.w600, color: c.textPrimary),
      ),
      subtitle: Text(
        'wants to follow you',
        style: TextStyle(fontSize: 12, color: c.textTertiary),
      ),
      trailing: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _pill(
                  context,
                  key: ValueKey('confirm-${a.id}'),
                  label: 'Confirm',
                  spoken: "Confirm ${a.name}'s follow request",
                  filled: true,
                  onTap: () => _confirm(a),
                ),
                const SizedBox(width: 8),
                _pill(
                  context,
                  key: ValueKey('decline-${a.id}'),
                  label: 'Decline',
                  spoken: "Decline ${a.name}'s follow request",
                  filled: false,
                  onTap: () => _decline(a),
                ),
              ],
            ),
    );
  }

  Widget _activityRow(BuildContext context, ActivityItem i) {
    final c = context.colors;
    final isNew = _isNew(i);
    final when = _ago(i.createdAt);
    final icon = switch (i.kind) {
      ActivityKind.reaction => PhosphorIconsFill.heart,
      ActivityKind.comment => PhosphorIconsFill.chatCircle,
      ActivityKind.follow => PhosphorIconsFill.userPlus,
    };
    final actor = i.actor;
    final follow = i.kind == ActivityKind.follow && actor != null
        ? _followButton(context, actor)
        : null;
    // At large text sizes the button drops under the text.
    final stacked = MediaQuery.textScalerOf(context).scale(10) >= 14;

    // Photo and name → their profile; the rest of the row → the run (or the
    // profile, for a new follower).
    final row = Semantics(
      button: true,
      label: '${isNew ? 'New. ' : ''}${i.actorName} ${i.text}, $when',
      customSemanticsActions: {
        CustomSemanticsAction(label: "Open ${i.actorName}'s profile"): () =>
            _openProfile(i.actorId),
      },
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('activity-${i.kind.name}-${i.actorId}-${i.runId}'),
        onTap: () => _openItem(i),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
          constraints: const BoxConstraints(minHeight: 64),
          child: Row(
            children: [
              Semantics(
                button: true,
                label: 'Open profile',
                child: GestureDetector(
                  key: ValueKey('activity-avatar-${i.actorId}-${i.runId}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _openProfile(i.actorId),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      i.actor != null
                          ? AthleteAvatar(athlete: i.actor!, radius: 20)
                          : CircleAvatar(
                              radius: 20,
                              backgroundColor: c.surfaceAlt,
                              child: Icon(
                                PhosphorIconsRegular.user,
                                size: 18,
                                color: c.textTertiary,
                              ),
                            ),
                      Positioned(
                        right: -4,
                        bottom: -4,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: c.surface,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(icon, size: 12, color: c.chartAccent),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: i.actorName,
                            recognizer: _nameTap(i),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          TextSpan(text: ' ${i.text}'),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: c.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      when,
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                  ],
                ),
              ),
              if (isNew)
                Container(
                  key: const Key('activity-unread-dot'),
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.only(left: 8),
                  decoration: BoxDecoration(
                    color: c.chartAccent,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return Material(
      color: isNew ? c.chartAccent.withValues(alpha: 0.06) : Colors.transparent,
      child: follow == null
          ? row
          : stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                row,
                Padding(
                  padding: const EdgeInsets.fromLTRB(74, 0, 16, 10),
                  child: follow,
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: row),
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: follow,
                ),
              ],
            ),
    );
  }

  /// "Follow back" / "Requested" / "Following" beside a new follower.
  Widget? _followButton(BuildContext context, AthleteProfile a) {
    final state = _followState[a.id];
    if (state == null) return null;
    return _pill(
      context,
      key: ValueKey('follow-back-${a.id}'),
      label: switch (state) {
        FollowState.none => 'Follow back',
        FollowState.requested => 'Requested',
        FollowState.following => 'Following',
      },
      spoken: switch (state) {
        FollowState.none => 'Follow back ${a.name}',
        FollowState.requested => 'Cancel follow request to ${a.name}',
        FollowState.following => 'Unfollow ${a.name}',
      },
      filled: state == FollowState.none,
      onTap: () => _toggleFollow(a),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'Just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    if (d.inDays < 7) return '${d.inDays}d ago';
    return '${(d.inDays / 7).floor()}w ago';
  }

  /// Confirm / Decline: real 44px buttons with spoken labels.
  Widget _pill(
    BuildContext context, {
    required Key key,
    required String label,
    required String spoken,
    required bool filled,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return Semantics(
      button: true,
      label: spoken,
      excludeSemantics: true,
      child: Material(
        color: filled ? c.accent : c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: filled ? c.accent : c.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: filled ? c.onAccent : c.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Loading placeholder: a few row shapes instead of a bare spinner.
class _SkeletonRows extends StatelessWidget {
  const _SkeletonRows();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: c.divider,
        borderRadius: BorderRadius.circular(4),
      ),
    );
    return Semantics(
      label: 'Loading notifications',
      excludeSemantics: true,
      child: ListView(
        key: const Key('notifications-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          for (var i = 0; i < 6; i++)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
              child: Row(
                children: [
                  CircleAvatar(radius: 20, backgroundColor: c.divider),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      bar(i.isEven ? 190 : 150, 12),
                      const SizedBox(height: 8),
                      bar(60, 10),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _AllCaughtUp extends StatelessWidget {
  const _AllCaughtUp();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: c.surface,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                PhosphorIconsRegular.bell,
                size: 32,
                color: c.textFaint,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              "You're all caught up",
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Cheers, comments and new followers will show up here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: c.textTertiary,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Failure extends StatelessWidget {
  final VoidCallback onRetry;
  const _Failure({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "Couldn't load notifications.",
            style: TextStyle(color: c.textTertiary),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(minimumSize: const Size(88, 48)),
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
    );
  }
}
