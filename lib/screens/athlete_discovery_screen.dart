// lib/screens/athlete_discovery_screen.dart
//
// Find other runners by name. Debounced search over
// SocialService.searchAthletes; with no query the screen shows suggested
// runners (most active public athletes you don't already follow). Every row
// carries an inline Follow / Following button and a "Follows you" pill, both
// resolved with one batch relationship lookup per list. Loading, empty and
// failed loads are distinct states; failures offer Retry.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/athlete_profile.dart';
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
  List<AthleteProfile> _suggested = const [];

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

  Future<void> _loadSuggested() async {
    setState(() => _suggestState = _LoadState.loading);
    try {
      final people = await _svc.suggestedAthletes();
      await _mergeRelationships(people);
      if (!mounted) return;
      setState(() {
        _suggested = people;
        _suggestState = _LoadState.ready;
      });
    } catch (_) {
      if (mounted) setState(() => _suggestState = _LoadState.failed);
    }
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    _searchSeq++;
    setState(() {
      _query = q;
      _searchState = _LoadState.loading;
    });
    if (q.isEmpty) return;
    _debounce = Timer(
      const Duration(milliseconds: _debounceMs),
      () => _runSearch(q),
    );
  }

  Future<void> _runSearch(String q) async {
    final seq = ++_searchSeq;
    setState(() => _searchState = _LoadState.loading);
    try {
      final people = await _svc.searchAthletes(q);
      await _mergeRelationships(people);
      if (!mounted || seq != _searchSeq) return; // a newer keystroke won
      setState(() {
        _results = people;
        _searchState = _LoadState.ready;
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq) return;
      setState(() => _searchState = _LoadState.failed);
    }
  }

  void _clear() {
    _controller.clear();
    _onChanged('');
  }

  Future<void> _toggleFollow(AthleteProfile a) async {
    if (_busy.contains(a.id)) return;
    if (!_signedIn) {
      _snack('Sign in to follow runners.');
      return;
    }
    final from = _state[a.id] ?? FollowState.none;
    setState(() => _busy.add(a.id));
    final next = await _svc.toggleFollow(a.id, from: from);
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
          child: TextField(
            controller: _controller,
            onChanged: _onChanged,
            autofocus: true,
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
      body: _buildBody(context),
    );
  }

  Widget _row(AthleteProfile a) => AthleteRow(
    athlete: a,
    followsYou: _followsYou.contains(a.id),
    followState: _state[a.id] ?? FollowState.none,
    followBusy: _busy.contains(a.id),
    onToggleFollow: _signedIn ? () => _toggleFollow(a) : null,
  );

  Widget _buildBody(BuildContext context) {
    final c = context.colors;

    if (_query.isEmpty) {
      switch (_suggestState) {
        case _LoadState.loading:
          return const Center(child: CircularProgressIndicator());
        case _LoadState.failed:
          return _Failure(
            text: "Couldn't load suggested runners.",
            onRetry: _loadSuggested,
          );
        case _LoadState.ready:
          if (_suggested.isEmpty) {
            return const _Hint(
              icon: PhosphorIconsRegular.magnifyingGlass,
              text: 'No suggestions right now.\nSearch runners by name.',
            );
          }
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'SUGGESTED',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: c.textTertiary,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              ..._suggested.map(_row),
            ],
          );
      }
    }

    switch (_searchState) {
      case _LoadState.loading:
        return const Center(child: CircularProgressIndicator());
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
        return ListView.builder(
          itemCount: _results.length,
          itemBuilder: (context, i) => _row(_results[i]),
        );
    }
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
                'Retry',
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
