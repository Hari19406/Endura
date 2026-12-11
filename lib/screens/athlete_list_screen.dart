// lib/screens/athlete_list_screen.dart
//
// Followers / Following (two tabs, newest first, paged, searchable, with
// Follow buttons) and the AthleteRow it shares with Find runners. Tapping a
// row opens that athlete's profile; closing it re-reads that person.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/athlete_profile.dart';
import '../services/social_service.dart';
import '../theme/app_colors.dart';
import 'athlete_discovery_screen.dart';
import 'athlete_profile_screen.dart';
import '../widgets/ambient_scaffold.dart';

enum AthleteListMode { followers, following }

class AthleteListScreen extends StatefulWidget {
  final String userId;

  /// Which tab opens first.
  final AthleteListMode mode;

  /// Test seams. [peopleLoader] replaces the paged list read.
  @visibleForTesting
  final Future<List<AthleteProfile>> Function()? peopleLoader;
  @visibleForTesting
  final SocialService? service;

  const AthleteListScreen({
    super.key,
    required this.userId,
    required this.mode,
    this.peopleLoader,
    this.service,
  });

  @override
  State<AthleteListScreen> createState() => _AthleteListScreenState();
}

class _AthleteListScreenState extends State<AthleteListScreen> {
  SocialService get _svc => widget.service ?? SocialService.instance;

  /// Whose lists these are; empty until known.
  String _title = '';

  /// Whether your own account is public (changes the Remove warning).
  bool _myAccountPublic = false;

  bool get _own => widget.userId == _svc.currentUserId;

  @override
  void initState() {
    super.initState();
    _loadTitle();
  }

  Future<void> _loadTitle() async {
    final own = _own;
    if (own) setState(() => _title = 'You');
    try {
      final person = await _svc.loadAthlete(widget.userId);
      if (!mounted || person == null) return;
      setState(() {
        if (own) {
          _myAccountPublic = person.isPublic;
        } else {
          _title = person.name;
        }
      });
    } catch (_) {
      // The tabs already say which list this is.
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DefaultTabController(
      length: 2,
      initialIndex: widget.mode == AthleteListMode.followers ? 0 : 1,
      child: AmbientScaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          title: Text(
            _title,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: c.textPrimary,
              fontSize: 18,
            ),
          ),
          bottom: TabBar(
            indicatorColor: c.accent,
            indicatorWeight: 2,
            labelColor: c.textPrimary,
            unselectedLabelColor: c.textTertiary,
            labelStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
            tabs: const [
              Tab(text: 'Followers'),
              Tab(text: 'Following'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            for (final mode in AthleteListMode.values)
              _PeopleTab(
                key: PageStorageKey(mode),
                userId: widget.userId,
                mode: mode,
                service: _svc,
                peopleLoader: widget.peopleLoader,
                myAccountPublic: _myAccountPublic,
              ),
          ],
        ),
      ),
    );
  }
}

class _PeopleTab extends StatefulWidget {
  final String userId;
  final AthleteListMode mode;
  final SocialService service;
  final Future<List<AthleteProfile>> Function()? peopleLoader;
  final bool myAccountPublic;

  const _PeopleTab({
    super.key,
    required this.userId,
    required this.mode,
    required this.service,
    required this.myAccountPublic,
    this.peopleLoader,
  });

  @override
  State<_PeopleTab> createState() => _PeopleTabState();
}

class _PeopleTabState extends State<_PeopleTab>
    with AutomaticKeepAliveClientMixin {
  SocialService get _svc => widget.service;

  List<AthleteProfile>? _people;
  bool _failed = false;
  bool _hasMore = false;
  bool _loadingMore = false;
  bool _moreFailed = false;
  int _offset = 0;

  final Map<String, FollowState> _state = {};
  final Set<String> _followsYou = {};
  final Set<String> _busy = {};
  final Set<String> _removing = {};

  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  List<AthleteProfile> _remote = const [];
  bool _searching = false;
  int _searchSeq = 0;

  @override
  bool get wantKeepAlive => true;

  bool get _followersTab => widget.mode == AthleteListMode.followers;
  String? get _me => _svc.currentUserId;
  bool get _own => widget.userId == _me;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<({List<AthleteProfile> people, bool hasMore})> _page(
    int offset,
  ) async {
    final loader = widget.peopleLoader;
    if (loader != null) return (people: await loader(), hasMore: false);
    return _svc.peoplePage(
      widget.userId,
      followers: _followersTab,
      offset: offset,
    );
  }

  /// Follow state for the buttons. If it can't be read the rows have no
  /// button rather than a wrong one.
  Future<void> _relate(List<AthleteProfile> people) async {
    final ids = [
      for (final p in people)
        if (p.id != _me) p.id,
    ];
    if (_me == null || ids.isEmpty) return;
    try {
      final rel = await _svc.relationshipsAmong(ids);
      if (!mounted) return;
      setState(() {
        for (final id in ids) {
          _state[id] = rel.stateOf(id);
        }
        _followsYou
          ..removeAll(ids)
          ..addAll(rel.followsYou);
      });
    } catch (_) {}
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final page = await _page(0);
      await _relate(page.people);
      if (!mounted) return;
      setState(() {
        _people = page.people;
        _hasMore = page.hasMore;
        _offset = SocialService.peoplePageSize;
        _moreFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      if (_people == null) {
        setState(() => _failed = true);
      } else {
        _snack("Couldn't refresh. Try again.");
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    try {
      final page = await _page(_offset);
      await _relate(page.people);
      if (!mounted) return;
      setState(() {
        final have = {for (final p in _people!) p.id};
        _people = [
          ..._people!,
          for (final p in page.people)
            if (!have.contains(p.id)) p,
        ];
        _hasMore = page.hasMore;
        _offset += SocialService.peoplePageSize;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _moreFailed = true;
      });
    }
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    final q = value.trim();
    final seq = ++_searchSeq;
    setState(() {
      _query = q;
      _remote = const [];
      _searching = q.isNotEmpty;
    });
    if (q.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      var found = const <AthleteProfile>[];
      try {
        found = await _svc.searchConnections(
          widget.userId,
          followers: _followersTab,
          query: q,
        );
        await _relate(found);
      } catch (_) {
        // The loaded people are still filtered locally.
      }
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _remote = found;
        _searching = false;
      });
    });
  }

  List<AthleteProfile> get _shown {
    final people = _people ?? const <AthleteProfile>[];
    if (_query.isEmpty) return people;
    final q = _query.toLowerCase();
    final local = [
      for (final p in people)
        if (p.name.toLowerCase().contains(q)) p,
    ];
    final have = {for (final p in local) p.id};
    return [
      ...local,
      for (final p in _remote)
        if (!have.contains(p.id)) p,
    ];
  }

  void _drop(String id) => setState(() {
    _people?.removeWhere((p) => p.id == id);
    _remote = [
      for (final p in _remote)
        if (p.id != id) p,
    ];
  });

  /// After their profile closes: drop them if they no longer belong here.
  Future<void> _refreshPerson(String id) async {
    if (_me == null) return;
    try {
      if (await _svc.isBlocked(id)) {
        if (mounted) _drop(id);
        return;
      }
      final rel = await _svc.relationshipsAmong([id]);
      if (!mounted) return;
      final state = rel.stateOf(id);
      final followsYou = rel.followsYou.contains(id);
      setState(() {
        _state[id] = state;
        followsYou ? _followsYou.add(id) : _followsYou.remove(id);
      });
      if (_own && (_followersTab ? !followsYou : state == FollowState.none)) {
        _drop(id);
      }
    } catch (_) {}
  }

  Future<void> _toggleFollow(AthleteProfile a) async {
    if (_busy.contains(a.id)) return;
    final from = _state[a.id] ?? FollowState.none;
    if (from == FollowState.following && !a.isPublic) {
      if (!await confirmUnfollowPrivate(context, a.name) || !mounted) return;
    }
    setState(() => _busy.add(a.id));
    final next = await _svc.toggleFollow(
      a.id,
      from: from,
      source: _followersTab ? 'followers_list' : 'following_list',
    );
    if (!mounted) return;
    setState(() {
      _busy.remove(a.id);
      if (next != null) _state[a.id] = next;
    });
    if (next == null) _snack("Couldn't update. Try again.");
  }

  Future<void> _remove(AthleteProfile a) async {
    final c = context.colors;
    final after = widget.myAccountPublic
        ? 'Your account is public, so they can still see your public runs '
              'and follow you again.'
        : "They'll need to send a new request to see your private activity.";
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: c.surface,
        title: Text(
          'Remove follower?',
          style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
        ),
        content: Text(
          "${a.name} won't be told. $after",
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
              'Remove',
              style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _removing.add(a.id));
    final removed = await _svc.removeFollower(a.id);
    if (!mounted) return;
    setState(() => _removing.remove(a.id));
    if (removed) {
      _drop(a.id);
    } else {
      _snack("Couldn't remove ${a.name}. Try again.");
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _message(String text, {String? action, VoidCallback? onAction}) {
    final c = context.colors;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    text,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.textSecondary),
                  ),
                  if (action != null) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(120, 48),
                      ),
                      onPressed: onAction,
                      child: Text(
                        action,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(AthleteProfile a) {
    final isYou = a.id == _me;
    final known = _state.containsKey(a.id);
    return AthleteRow(
      key: ValueKey('person-${a.id}'),
      athlete: a,
      isYou: isYou,
      highlight: _query,
      followsYou: _followsYou.contains(a.id),
      followState: _state[a.id] ?? FollowState.none,
      followBusy: _busy.contains(a.id),
      onToggleFollow: isYou || !known ? null : () => _toggleFollow(a),
      onRemove: _own && _followersTab ? () => _remove(a) : null,
      removeBusy: _removing.contains(a.id),
      onClosed: () => _refreshPerson(a.id),
    );
  }

  Widget _content() {
    final what = _followersTab ? 'followers' : 'following';
    if (_failed) {
      return _message(
        "Couldn't load $what.",
        action: 'Try again',
        onAction: _load,
      );
    }
    if (_people == null) return const _ListSkeleton();
    final shown = _shown;
    if (shown.isEmpty) {
      if (_query.isNotEmpty) {
        return _searching
            ? const _ListSkeleton()
            : _message("No one matching '$_query'.");
      }
      if (!_own) {
        return _message(
          _followersTab ? 'No followers yet.' : 'Not following anyone yet.',
        );
      }
      return _message(
        _followersTab
            ? 'No followers yet.'
            : "You're not following anyone yet.",
        action: 'Find runners',
        onAction: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AthleteDiscoveryScreen()),
          );
          if (mounted) _load();
        },
      );
    }
    final c = context.colors;
    final more = _query.isEmpty && _hasMore;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (more && !_moreFailed && n.metrics.extentAfter < 400) _loadMore();
        return false;
      },
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: shown.length + (more ? 1 : 0),
        separatorBuilder: (_, _) => Divider(height: 1, color: c.divider),
        itemBuilder: (context, i) => i < shown.length
            ? _row(shown[i])
            : Center(
                child: TextButton(
                  key: const Key('people-more'),
                  style: TextButton.styleFrom(minimumSize: const Size(120, 48)),
                  onPressed: _loadingMore ? null : _loadMore,
                  child: Text(
                    _moreFailed
                        ? "Couldn't load more. Try again"
                        : _loadingMore
                        ? 'Loading…'
                        : 'Show more',
                  ),
                ),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = context.colors;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: c.border),
    );
    return Column(
      children: [
        if (_people?.isNotEmpty ?? false)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: MergeSemantics(
              child: Semantics(
                label: _followersTab ? 'Search followers' : 'Search following',
                child: TextField(
                  controller: _search,
                  onChanged: _onSearch,
                  textInputAction: TextInputAction.search,
                  style: TextStyle(color: c.textPrimary, fontSize: 15),
                  decoration: InputDecoration(
                    hintText: 'Search by name',
                    hintStyle: TextStyle(color: c.textFaint, fontSize: 14),
                    prefixIcon: Icon(
                      PhosphorIconsRegular.magnifyingGlass,
                      size: 20,
                      color: c.textTertiary,
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear',
                            icon: Icon(
                              PhosphorIconsRegular.x,
                              size: 18,
                              color: c.textTertiary,
                            ),
                            onPressed: () {
                              _search.clear();
                              _onSearch('');
                            },
                          ),
                    isDense: true,
                    filled: true,
                    fillColor: c.surface,
                    border: border,
                    enabledBorder: border,
                    focusedBorder: border.copyWith(
                      borderSide: BorderSide(color: c.accent),
                    ),
                  ),
                ),
              ),
            ),
          ),
        Expanded(
          child: RefreshIndicator(onRefresh: _load, child: _content()),
        ),
      ],
    );
  }
}

/// Row-shaped placeholders while a list loads.
class _ListSkeleton extends StatelessWidget {
  const _ListSkeleton();

  @override
  Widget build(BuildContext context) {
    final fill = context.colors.textPrimary.withValues(alpha: 0.07);
    Widget bar(double w, double h, [double r = 6]) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(r),
      ),
    );
    return Semantics(
      label: 'Loading people',
      child: ListView(
        key: const Key('people-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        children: [
          for (var i = 0; i < 6; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  bar(40, 40, 20),
                  const SizedBox(width: 16),
                  bar(120.0 + (i % 3) * 30, 12),
                  const Spacer(),
                  bar(96, 32, 10),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A single tappable athlete row (avatar, display name, location; a lock for
/// a private athlete). [followsYou] shows a compact "Follows you" pill.
/// With [onToggleFollow] set, an inline Follow / Requested / Following button
/// replaces the chevron; [followBusy] shows a spinner on it and ignores taps.
/// With [onRemove] set (your own followers list), a Remove button does.
class AthleteRow extends StatelessWidget {
  final AthleteProfile athlete;
  final bool followsYou;
  final FollowState followState;
  final bool followBusy;
  final VoidCallback? onToggleFollow;
  final VoidCallback? onRemove;
  final bool removeBusy;

  /// Line under the name explaining why they're suggested; replaces the
  /// location line when set.
  final String? reason;

  /// Search text to show in bold inside the name.
  final String? highlight;

  /// Called just before the profile opens (e.g. to remember a search pick).
  final VoidCallback? onOpened;

  /// Shows an ✕ instead of the Follow button (RECENT rows).
  final VoidCallback? onDismiss;

  /// An ✕ after the Follow button (hide this suggestion).
  final VoidCallback? onHide;

  /// Called after the profile closes, so the list can re-read this person.
  final VoidCallback? onClosed;

  /// This row is the signed-in user: labelled "You", no buttons.
  final bool isYou;

  const AthleteRow({
    super.key,
    required this.athlete,
    this.followsYou = false,
    this.followState = FollowState.none,
    this.followBusy = false,
    this.onToggleFollow,
    this.onRemove,
    this.removeBusy = false,
    this.reason,
    this.highlight,
    this.onOpened,
    this.onDismiss,
    this.onHide,
    this.onClosed,
    this.isYou = false,
  });

  /// [name] with the first case-insensitive match of [query] in bold.
  static TextSpan highlightedName(String name, String? query, TextStyle base) {
    final q = query?.trim() ?? '';
    final at = q.isEmpty ? -1 : name.toLowerCase().indexOf(q.toLowerCase());
    if (at < 0) return TextSpan(text: name, style: base);
    final bold = base.copyWith(fontWeight: FontWeight.w800);
    final light = base.copyWith(fontWeight: FontWeight.w500);
    return TextSpan(
      children: [
        if (at > 0) TextSpan(text: name.substring(0, at), style: light),
        TextSpan(text: name.substring(at, at + q.length), style: bold),
        if (at + q.length < name.length)
          TextSpan(text: name.substring(at + q.length), style: light),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // With a Follow button AND an ✕ the name has little room, so the pill
    // moves under it (in your followers, where ✕ removes, everyone follows
    // you, so it isn't needed at all).
    final wide = onToggleFollow != null && (onRemove != null || onHide != null);
    final pillBelow = followsYou && wide && onRemove == null;
    final line = reason ?? athlete.location;
    final lineText = line == null
        ? null
        : Text(
            line,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: c.textTertiary, fontSize: 12),
          );
    return ListTile(
      onTap: () async {
        onOpened?.call();
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AthleteProfileScreen(athleteId: athlete.id),
          ),
        );
        onClosed?.call();
      },
      leading: AthleteAvatar(athlete: athlete, radius: 20),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: Text.rich(
              highlightedName(
                athlete.name,
                highlight,
                TextStyle(fontWeight: FontWeight.w600, color: c.textPrimary),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (!athlete.isPublic) ...[
            const SizedBox(width: 6),
            Icon(
              PhosphorIconsFill.lock,
              key: ValueKey('private-${athlete.id}'),
              size: 13,
              color: c.textTertiary,
            ),
          ],
          if (followsYou && !wide) ...[
            const SizedBox(width: 8),
            const FollowsYouPill(),
          ],
        ],
      ),
      subtitle: pillBelow
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ?lineText,
                const SizedBox(height: 3),
                const FollowsYouPill(),
              ],
            )
          : lineText,
      trailing: isYou
          ? Text('You', style: TextStyle(color: c.textTertiary, fontSize: 13))
          : wide
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _followButton(),
                IconButton(
                  key: ValueKey(
                    '${onRemove != null ? 'remove' : 'hide'}-${athlete.id}',
                  ),
                  tooltip: onRemove != null
                      ? 'Remove ${athlete.name} as a follower'
                      : 'Hide ${athlete.name}',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  padding: EdgeInsets.zero,
                  icon: removeBusy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          PhosphorIconsRegular.x,
                          size: 18,
                          color: c.textTertiary,
                        ),
                  onPressed: removeBusy ? null : (onRemove ?? onHide),
                ),
              ],
            )
          : onDismiss != null
          ? IconButton(
              key: ValueKey('dismiss-${athlete.id}'),
              tooltip: 'Remove ${athlete.name} from recent',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(
                PhosphorIconsRegular.x,
                size: 18,
                color: c.textTertiary,
              ),
              onPressed: onDismiss,
            )
          : onRemove != null
          ? _RowButton(
              key: ValueKey('remove-${athlete.id}'),
              label: 'Remove',
              semantics: 'Remove ${athlete.name} as a follower',
              filled: false,
              busy: removeBusy,
              onTap: onRemove!,
            )
          : onToggleFollow == null
          ? Icon(PhosphorIconsRegular.caretRight, color: c.textFaint, size: 20)
          : _followButton(),
    );
  }

  Widget _followButton() => _RowButton(
    key: ValueKey('follow-${athlete.id}'),
    label: switch (followState) {
      FollowState.following => 'Following',
      FollowState.requested => 'Requested',
      FollowState.none => followsYou ? 'Follow back' : 'Follow',
    },
    semantics: switch (followState) {
      FollowState.following => 'Unfollow ${athlete.name}',
      FollowState.requested => 'Cancel follow request to ${athlete.name}',
      FollowState.none =>
        '${followsYou ? 'Follow back' : 'Follow'} ${athlete.name}',
    },
    filled: followState == FollowState.none,
    busy: followBusy,
    onTap: onToggleFollow!,
  );
}

/// Unfollowing a private athlete loses access, so ask first. True to go on.
Future<bool> confirmUnfollowPrivate(BuildContext context, String name) async {
  final c = context.colors;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: c.surface,
      title: Text(
        'Unfollow $name?',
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
          key: const Key('confirm-unfollow'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(
            'Unfollow',
            style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Compact row button for [AthleteRow] — same look as the profile header's
/// (accent fill for Follow, outlined for Requested / Following / Remove).
class _RowButton extends StatelessWidget {
  final String label;
  final String semantics;
  final bool filled;
  final bool busy;
  final VoidCallback onTap;
  const _RowButton({
    super.key,
    required this.label,
    required this.semantics,
    required this.filled,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = filled ? c.onAccent : c.textPrimary;
    return Semantics(
      button: true,
      enabled: !busy,
      label: semantics,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // While busy the button still swallows taps — a null handler would
        // let them fall through to the row and open the profile.
        onTap: busy ? () {} : onTap,
        child: SizedBox(
          height: 48,
          child: Center(
            widthFactor: 1,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 96,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: filled ? c.accent : c.surface,
                border: Border.all(color: filled ? c.accent : c.border),
                borderRadius: BorderRadius.circular(10),
              ),
              child: busy
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: fg,
                      ),
                    )
                  : Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact, muted "Follows you" pill.
class FollowsYouPill extends StatelessWidget {
  const FollowsYouPill({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        'Follows you',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: c.textTertiary,
        ),
      ),
    );
  }
}

/// Circular avatar: network image when set, otherwise initials on a tinted disc.
class AthleteAvatar extends StatelessWidget {
  final AthleteProfile athlete;
  final double radius;
  const AthleteAvatar({super.key, required this.athlete, this.radius = 32});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final url = athlete.avatarUrl;
    final hasPhoto = url != null && url.isNotEmpty;
    final initials = _initials(athlete.name);
    // The photo sits over the initials, so a broken link still shows them.
    return CircleAvatar(
      radius: radius,
      backgroundColor: c.surfaceAlt,
      foregroundImage: hasPhoto ? NetworkImage(url) : null,
      onForegroundImageError: hasPhoto ? (_, _) {} : null,
      child: Text(
        initials,
        style: TextStyle(
          fontSize: radius * 0.7,
          fontWeight: FontWeight.w700,
          color: c.textSecondary,
        ),
      ),
    );
  }

  String _initials(String name) {
    final cleaned = name.replaceAll('@', '').trim();
    if (cleaned.isEmpty) return '?';
    final parts = cleaned.split(RegExp(r'\s+'));
    if (parts.length == 1) {
      return parts.first.characters.take(2).toString().toUpperCase();
    }
    return (parts.first.characters.first + parts.last.characters.first)
        .toUpperCase();
  }
}
