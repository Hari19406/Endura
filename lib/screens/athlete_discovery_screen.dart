// lib/screens/athlete_discovery_screen.dart
//
// Find other runners by name. Debounced search over
// SocialService.searchAthletes, ranked so names starting with the query come
// first, then people you're connected to, with the match in bold. With no
// query the screen shows sections that explain themselves: RECENT (people you
// opened from search, kept on this phone), FOLLOW BACK, PEOPLE YOU MAY KNOW
// (friends of friends), NEAR YOU (your city) and ACTIVE RUNNERS. Every row
// carries an inline Follow button and a "Follows you" pill, resolved with one
// batch relationship lookup per list. Loading, empty and failed loads are
// distinct states; failures offer Try again.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/athlete_profile.dart';
import '../services/recent_athletes.dart';
import '../services/social_service.dart';
import '../theme/app_colors.dart';
import 'athlete_list_screen.dart';
import '../widgets/ambient_scaffold.dart';

class AthleteDiscoveryScreen extends StatefulWidget {
  /// Test seam: a [SocialService.forTest] instance backed by in-memory stores.
  @visibleForTesting
  final SocialService? service;

  const AthleteDiscoveryScreen({super.key, this.service});

  @override
  State<AthleteDiscoveryScreen> createState() => _AthleteDiscoveryScreenState();
}

enum _LoadState { loading, ready, failed }

class _AthleteDiscoveryScreenState extends State<AthleteDiscoveryScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;

  SocialService get _svc => widget.service ?? SocialService.instance;

  String _query = '';

  _LoadState _suggestState = _LoadState.loading;
  DiscoverySuggestions _suggestions = const DiscoverySuggestions(sections: {});

  _LoadState _searchState = _LoadState.loading;
  List<AthleteProfile> _results = const [];

  /// Bumped on every search so a slow, older response never overwrites a
  /// newer one.
  int _searchSeq = 0;

  /// The signed-in user's follow state per athlete (missing = none).
  final Map<String, FollowState> _state = {};
  final Set<String> _followsYou = {};

  /// Athletes with a follow / unfollow write in flight.
  final Set<String> _busy = {};

  /// Suggestions hidden with ✕.
  Set<String> _hidden = {};

  /// A search is running (older results stay on screen meanwhile).
  bool _searching = false;

  static const _debounceMs = 300;

  bool get _signedIn => _svc.currentUserId != null;

  @override
  void initState() {
    super.initState();
    _loadSuggested();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// One batch lookup for the whole list (never per row).
  Future<void> _mergeRelationships(List<AthleteProfile> people) async {
    final rel = await _svc.relationshipsAmong(people.map((p) => p.id).toList());
    final ids = people.map((p) => p.id).toSet();
    for (final id in ids) {
      _state[id] = rel.stateOf(id);
    }
    _followsYou
      ..removeAll(ids)
      ..addAll(rel.followsYou);
  }

  /// [silent] (pull to refresh) keeps the current lists on screen.
  Future<void> _loadSuggested({bool silent = false}) async {
    if (!silent) setState(() => _suggestState = _LoadState.loading);
    try {
      _hidden = await HiddenSuggestions.load(_svc.currentUserId);
      final recent = await RecentAthletes.load(_svc.currentUserId);
      final found = await _svc.discoverySuggestions(recentIds: recent);
      await _mergeRelationships(found.everyone.toList());
      if (!mounted) return;
      setState(() {
        _suggestions = found;
        _suggestState = _LoadState.ready;
      });
    } catch (_) {
      if (!mounted) return;
      if (silent) {
        _snack("Couldn't refresh. Try again.");
      } else {
        setState(() => _suggestState = _LoadState.failed);
      }
    }
  }

  /// Re-reads one person after their profile closes: a block removes them, and
  /// a follow or unfollow there shows on the row.
  Future<void> _refreshPerson(String id) async {
    if (!_signedIn) return;
    try {
      if (await _svc.isBlocked(id)) {
        if (mounted) _drop(id);
        return;
      }
      final rel = await _svc.relationshipsAmong([id]);
      if (!mounted) return;
      setState(() {
        _state[id] = rel.stateOf(id);
        rel.followsYou.contains(id)
            ? _followsYou.add(id)
            : _followsYou.remove(id);
      });
    } catch (_) {
      // Leave the row as it was.
    }
  }

  /// Takes someone out of every list on screen.
  void _drop(String id) => setState(() {
    _results = [
      for (final a in _results)
        if (a.id != id) a,
    ];
    _suggestions = DiscoverySuggestions(
      sections: {
        for (final e in _suggestions.sections.entries)
          e.key: [
            for (final s in e.value)
              if (s.athlete.id != id) s,
          ],
      },
      failed: _suggestions.failed,
    );
  });

  Future<void> _hide(AthleteProfile a) async {
    final uid = _svc.currentUserId;
    await HiddenSuggestions.set(uid, a.id, hidden: true);
    if (!mounted) return;
    setState(() => _hidden = {..._hidden, a.id});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('${a.name} hidden.'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              await HiddenSuggestions.set(uid, a.id, hidden: false);
              if (mounted) {
                setState(() => _hidden = {..._hidden}..remove(a.id));
              }
            },
          ),
        ),
      );
  }

  /// A search pick goes to the top of RECENT (and leaves other sections).
  void _rememberOpened(AthleteProfile a) {
    RecentAthletes.add(_svc.currentUserId, a.id);
    final sections = {
      for (final e in _suggestions.sections.entries)
        e.key: [
          for (final s in e.value)
            if (s.athlete.id != a.id) s,
        ],
    };
    sections[SuggestionSection.recent] = [
      SuggestedAthlete(a),
      ...?sections[SuggestionSection.recent],
    ].take(RecentAthletes.max).toList();
    setState(() {
      _suggestions = DiscoverySuggestions(
        sections: sections,
        failed: _suggestions.failed,
      );
    });
  }

  void _setRecent(List<SuggestedAthlete> recent) => setState(() {
    _suggestions = DiscoverySuggestions(
      sections: {..._suggestions.sections, SuggestionSection.recent: recent},
      failed: _suggestions.failed,
    );
  });

  void _dismissRecent(AthleteProfile a) {
    RecentAthletes.remove(_svc.currentUserId, a.id);
    _setRecent([
      for (final s in _suggestions[SuggestionSection.recent])
        if (s.athlete.id != a.id) s,
    ]);
  }

  void _clearRecent() {
    RecentAthletes.clear(_svc.currentUserId);
    _setRecent(const []);
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    _searchSeq++;
    setState(() {
      _query = q;
      if (q.isEmpty) _results = const [];
      _searching = q.isNotEmpty;
      // Keep the last results while the next ones load.
      if (_results.isEmpty) _searchState = _LoadState.loading;
    });
    if (q.isEmpty) return;
    _debounce = Timer(
      const Duration(milliseconds: _debounceMs),
      () => _runSearch(q),
    );
  }

  Future<void> _runSearch(String q) async {
    final seq = ++_searchSeq;
    setState(() {
      _searching = true;
      if (_results.isEmpty) _searchState = _LoadState.loading;
    });
    try {
      final people = await _svc.searchAthletes(q);
      await _mergeRelationships(people);
      if (!mounted || seq != _searchSeq) return; // a newer keystroke won
      setState(() {
        _results = rankSearchResults(q, people, connected: _connected);
        _searchState = _LoadState.ready;
        _searching = false;
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _searchState = _LoadState.failed;
        _results = const [];
        _searching = false;
      });
    }
  }

  void _clear() {
    _controller.clear();
    _onChanged('');
  }

  /// People you follow, have requested, or who follow you.
  Set<String> get _connected => {
    for (final e in _state.entries)
      if (e.value != FollowState.none) e.key,
    ..._followsYou,
  };

  Future<void> _toggleFollow(AthleteProfile a, String source) async {
    if (_busy.contains(a.id)) return;
    if (!_signedIn) {
      _snack('Sign in to follow runners.');
      return;
    }
    final from = _state[a.id] ?? FollowState.none;
    if (from == FollowState.following && !a.isPublic) {
      if (!await confirmUnfollowPrivate(context, a.name) || !mounted) return;
    }
    setState(() => _busy.add(a.id));
    final next = await _svc.toggleFollow(a.id, from: from, source: source);
    if (!mounted) return;
    setState(() {
      _busy.remove(a.id);
      if (next != null) _state[a.id] = next;
    });
    if (next == null) {
      _snack(switch (from) {
        FollowState.following => "Couldn't unfollow ${a.name}. Try again.",
        FollowState.requested => "Couldn't cancel the request. Try again.",
        FollowState.none => "Couldn't follow ${a.name}. Try again.",
      });
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 16),
          child: MergeSemantics(
            child: Semantics(
              label: 'Search runners by name',
              child: TextField(
                controller: _controller,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                style: TextStyle(color: c.textPrimary, fontSize: 15),
                decoration: InputDecoration(
                  hintText: 'Search runners by name',
                  hintStyle: TextStyle(color: c.textFaint, fontSize: 14),
                  prefixIcon: Icon(
                    PhosphorIconsRegular.magnifyingGlass,
                    size: 20,
                    color: c.textTertiary,
                  ),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: Icon(
                            PhosphorIconsRegular.x,
                            size: 18,
                            color: c.textTertiary,
                          ),
                          onPressed: _clear,
                          tooltip: 'Clear',
                        ),
                  isDense: true,
                  filled: true,
                  fillColor: c.surface,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: c.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: c.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: c.accent),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      body: _buildBody(context),
    );
  }

  Widget _row(
    AthleteProfile a, {
    required String source,
    String? reason,
    String? highlight,
    VoidCallback? onOpened,
    VoidCallback? onDismiss,
    VoidCallback? onHide,
  }) => AthleteRow(
    key: ValueKey('$source-${a.id}'),
    athlete: a,
    reason: reason,
    highlight: highlight,
    onOpened: onOpened,
    onDismiss: onDismiss,
    onHide: onHide,
    onClosed: () => _refreshPerson(a.id),
    followsYou: _followsYou.contains(a.id),
    followState: _state[a.id] ?? FollowState.none,
    followBusy: _busy.contains(a.id),
    onToggleFollow: _signedIn ? () => _toggleFollow(a, source) : null,
  );

  static const _sectionTitles = {
    SuggestionSection.recent: 'RECENT',
    SuggestionSection.followBack: 'FOLLOW BACK',
    SuggestionSection.mutual: 'PEOPLE YOU MAY KNOW',
    SuggestionSection.nearby: 'NEAR YOU',
    SuggestionSection.active: 'ACTIVE RUNNERS',
  };

  static const _sources = {
    SuggestionSection.recent: 'recent',
    SuggestionSection.followBack: 'follow_back',
    SuggestionSection.mutual: 'mutual',
    SuggestionSection.nearby: 'nearby',
    SuggestionSection.active: 'active',
  };

  Widget _header(AppColors c, SuggestionSection section) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      section == SuggestionSection.recent ? 4 : 16,
      4,
      0,
    ),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              _sectionTitles[section]!,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: c.textTertiary,
                letterSpacing: 1.2,
              ),
            ),
          ),
        ),
        if (section == SuggestionSection.recent)
          TextButton(
            key: const Key('recent-clear'),
            style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: _clearRecent,
            child: Text(
              'Clear',
              style: TextStyle(fontSize: 13, color: c.textSecondary),
            ),
          )
        else
          const SizedBox(height: 44),
      ],
    ),
  );

  Widget _buildBody(BuildContext context) {
    final c = context.colors;

    if (_query.isEmpty) {
      switch (_suggestState) {
        case _LoadState.loading:
          return const _SkeletonRows();
        case _LoadState.failed:
          return _Failure(
            text: "Couldn't load suggestions.",
            onRetry: _loadSuggested,
          );
        case _LoadState.ready:
          List<SuggestedAthlete> shown(SuggestionSection x) => [
            for (final s in _suggestions[x])
              if (x == SuggestionSection.recent ||
                  !_hidden.contains(s.athlete.id))
                s,
          ];
          final nothing =
              SuggestionSection.values.every((x) => shown(x).isEmpty) &&
              _suggestions.failed.isEmpty;
          return RefreshIndicator(
            onRefresh: () => _loadSuggested(silent: true),
            child: nothing
                ? const CustomScrollView(
                    physics: AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _Hint(
                          icon: PhosphorIconsRegular.magnifyingGlass,
                          text:
                              'No suggestions right now.\nSearch runners by name.',
                        ),
                      ),
                    ],
                  )
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.only(top: 8, bottom: 24),
                    children: [
                      for (final section in SuggestionSection.values)
                        if (shown(section).isNotEmpty) ...[
                          _header(c, section),
                          for (final s in shown(section))
                            _row(
                              s.athlete,
                              source: _sources[section]!,
                              reason: s.reason,
                              onDismiss: section == SuggestionSection.recent
                                  ? () => _dismissRecent(s.athlete)
                                  : null,
                              onHide:
                                  section == SuggestionSection.recent ||
                                      !_signedIn
                                  ? null
                                  : () => _hide(s.athlete),
                            ),
                        ],
                      if (_suggestions.failed.isNotEmpty)
                        Padding(
                          key: const Key('suggestions-partial-failure'),
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  "Some suggestions couldn't load.",
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: c.textSecondary,
                                  ),
                                ),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(88, 44),
                                ),
                                onPressed: _loadSuggested,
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
                    ],
                  ),
          );
      }
    }

    switch (_searchState) {
      case _LoadState.loading:
        return const _SkeletonRows();
      case _LoadState.failed:
        return _Failure(
          text: "Couldn't search runners.",
          onRetry: () => _runSearch(_query),
        );
      case _LoadState.ready:
        if (_results.isEmpty) {
          return _Hint(
            icon: PhosphorIconsRegular.userMinus,
            text: "No runners found matching '$_query'.",
          );
        }
        return Column(
          children: [
            // Older results stay put under a thin bar while searching.
            SizedBox(
              height: 2,
              child: _searching ? const LinearProgressIndicator() : null,
            ),
            Expanded(
              child: ListView.builder(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.only(top: 6, bottom: 24),
                itemCount: _results.length,
                itemBuilder: (context, i) => _row(
                  _results[i],
                  source: 'search',
                  highlight: _query,
                  onOpened: () => _rememberOpened(_results[i]),
                ),
              ),
            ),
          ],
        );
    }
  }
}

/// Search results in display order: names starting with [query] first, then
/// names with a word starting with it, then the rest; within each, people in
/// [connected] first, then A–Z.
List<AthleteProfile> rankSearchResults(
  String query,
  List<AthleteProfile> people, {
  Set<String> connected = const {},
}) {
  final q = query.trim().toLowerCase();
  int matchRank(AthleteProfile a) {
    final n = a.name.toLowerCase();
    if (n.startsWith(q)) return 0;
    if (n.split(RegExp(r'\s+')).any((w) => w.startsWith(q))) return 1;
    return 2;
  }

  final sorted = [...people];
  sorted.sort((a, b) {
    final m = matchRank(a).compareTo(matchRank(b));
    if (m != 0) return m;
    final ca = connected.contains(a.id) ? 0 : 1;
    final cb = connected.contains(b.id) ? 0 : 1;
    if (ca != cb) return ca.compareTo(cb);
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return sorted;
}

/// Row-shaped placeholders while suggestions or results load.
class _SkeletonRows extends StatelessWidget {
  const _SkeletonRows();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fill = c.textPrimary.withValues(alpha: 0.07);
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(6),
      ),
    );
    return Semantics(
      label: 'Loading runners',
      child: ListView(
        key: const Key('discovery-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 16),
        children: [
          for (var i = 0; i < 7; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: fill,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        bar(120.0 + (i % 3) * 30, 12),
                        const SizedBox(height: 8),
                        bar(80.0 + (i % 2) * 40, 10),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  bar(96, 32),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Hint({required this.icon, required this.text});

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
              style: TextStyle(fontSize: 14, color: c.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Failed load: what went wrong plus Retry — never the empty state.
class _Failure extends StatelessWidget {
  final String text;
  final VoidCallback onRetry;
  const _Failure({required this.text, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              PhosphorIconsRegular.wifiSlash,
              size: 40,
              color: c.textTertiary,
            ),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: c.textSecondary),
            ),
            const SizedBox(height: 8),
            TextButton(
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
