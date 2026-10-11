// lib/dev/feed_previews.dart
//
// DEV LAUNCHER ONLY (imported solely by lib/main_dev.dart; never by main.dart).
//
// Two previews for eyeballing the Feed redesign with data a real feed may not
// have:
//   • FeedMockPreview    — the real FeedScreen fed by an in-memory loader:
//                          populated + pagination → end of feed, empty,
//                          loading, and a larger-text option.
//   • FeedCardsGallery   — one RunFeedCard per variation (plan / verified /
//                          route / extreme stats / comments / reactions) with
//                          a switch to force reaction failures (rollback).
//
// Safety: reactions go through a local fake toggler — never SocialService —
// so nothing is written. Every mock run uses a NEGATIVE run id, which no real
// `runs` row can have, so anything that does reach the backend from a mock
// (e.g. posting a comment from the comments sheet or the detail screen) fails
// the foreign key instead of touching a real run. Theme, text size and units
// are overridden locally; the saved theme / unit preferences are not written.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../models/feed_run.dart';
import '../screens/feed_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/unit_utils.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Mock data
// ─────────────────────────────────────────────────────────────────────────────

/// "lat,lng;lat,lng" loop around Bengaluru — the app's polyline format.
String _loop({double r = 0.012, int n = 60, double stretch = 1.4}) {
  final pts = <String>[];
  for (var i = 0; i <= n; i++) {
    final a = i / n * 6.283185307;
    final wob = 1 + 0.08 * _sin(a * 3) + 0.03 * _sin(a * 7);
    pts.add(
      '${(12.97 + r * wob * _sin(a)).toStringAsFixed(6)},'
      '${(77.59 + r * stretch * wob * _cos(a)).toStringAsFixed(6)}',
    );
  }
  return pts.join(';');
}

/// Out-and-back along a gently curving road.
String _outAndBack({int n = 40}) {
  final out = <String>[];
  var lat = 9.93, lng = 76.26, h = 0.4;
  for (var i = 0; i < n; i++) {
    h += 0.08 * _sin(i * 0.7);
    lat += 0.0009 * _sin(h);
    lng += 0.0012 * _cos(h);
    out.add('${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}');
  }
  return [...out, ...out.reversed].join(';');
}

/// Track repeats: a 400 m oval, 6 laps.
String _track() => [
  for (var i = 0; i < 6; i++) _loop(r: 0.0006, n: 30, stretch: 1.9),
].join(';');

double _sin(double x) => math.sin(x);
double _cos(double x) => math.cos(x);

DateTime _ago(Duration d) => DateTime.now().subtract(d);

int _nextId = -1000;

FeedRun _mock({
  required String name,
  String? location,
  required Duration ago,
  required double km,
  required String pace,
  required int secs,
  double elev = 0,
  String workoutType = 'easy',
  String? title,
  String polyline = '',
  bool verified = false,
  String? planName,
  String? planProgress,
  int comments = 0,
  int reactions = 0,
  bool reacted = false,
}) => FeedRun(
  runId: _nextId--, // negative: can never match a real runs.id
  athleteId: 'mock-${name.hashCode}',
  displayName: name,
  location: location,
  date: _ago(ago),
  distanceKm: km,
  averagePace: pace,
  durationSeconds: secs,
  elevationGain: elev,
  workoutType: workoutType,
  customTitle: title,
  routePolyline: polyline,
  isSubscribed: verified,
  planName: planName,
  planProgress: planProgress,
  commentCount: comments,
  reactionCount: reactions,
  viewerReacted: reacted,
);

/// One card per variation, labelled for the gallery.
List<(String, FeedRun)> mockFeedVariations() => [
  (
    'Plan · verified · loop route · comments',
    _mock(
      name: 'Arjun Mehta',
      location: 'Bengaluru, India',
      ago: const Duration(hours: 2),
      km: 10.24,
      pace: '4:52',
      secs: 2978,
      elev: 84,
      workoutType: 'tempo',
      polyline: _loop(),
      verified: true,
      planName: 'Half Marathon Plan',
      planProgress: 'Week 6 / 12',
      comments: 2,
      reactions: 7,
    ),
  ),
  (
    'No plan · unverified · out-and-back · you reacted',
    _mock(
      name: 'Priya Nair',
      location: 'Kochi, India',
      ago: const Duration(hours: 5),
      km: 6.4,
      pace: '6:05',
      secs: 2337,
      elev: 22,
      polyline: _outAndBack(),
      reactions: 4,
      reacted: true,
    ),
  ),
  (
    'Long run · plan · no location · many comments',
    _mock(
      name: 'Daniel Okafor',
      ago: const Duration(days: 1),
      km: 24.1,
      pace: '5:31',
      secs: 7979,
      elev: 214,
      workoutType: 'long',
      polyline: _loop(r: 0.03, stretch: 2.2),
      verified: true,
      planName: 'Marathon Plan',
      planProgress: 'Week 9 / 16',
      comments: 5,
      reactions: 12,
    ),
  ),
  (
    'Intervals · track route · no reactions yet',
    _mock(
      name: 'Sara Lindqvist',
      location: 'Stockholm, Sweden',
      ago: const Duration(days: 2),
      km: 8.0,
      pace: '4:40',
      secs: 2240,
      elev: 31,
      workoutType: 'interval',
      title: 'Intervals · 6 × 800m',
      polyline: _track(),
      planName: '10K Plan',
      planProgress: 'Week 4 / 10',
    ),
  ),
  (
    'Manual / treadmill · no route · no elevation',
    _mock(
      name: 'Rahul Verma',
      location: 'Pune, India',
      ago: const Duration(days: 3),
      km: 5.0,
      pace: '5:58',
      secs: 1790,
      workoutType: 'free',
      comments: 1,
      reactions: 1,
    ),
  ),
  (
    'Extremes · long name / title / place · ultra stats · big counts',
    _mock(
      name: 'Meera Krishnaswamy-Iyengar',
      location: 'Thiruvananthapuram, Kerala, India',
      ago: const Duration(days: 9),
      km: 142.37,
      pace: '12:58',
      secs: 11 * 3600 + 4 * 60,
      elev: 2840,
      workoutType: 'long',
      title:
          'Recovery jog with the Sunday club after a very long week at work '
          'and a late flight home',
      polyline: _outAndBack(n: 80),
      verified: true,
      planName: 'Marathon Plan — Sub 3:30 build',
      planProgress: 'Week 14 / 16',
      comments: 128,
      reactions: 1204,
      reacted: true,
    ),
  ),
  (
    'Short run · just now',
    _mock(
      name: 'Kenji Watanabe',
      location: 'Osaka, Japan',
      ago: const Duration(seconds: 20),
      km: 2.1,
      pace: '5:20',
      secs: 672,
      elev: 6,
      polyline: _loop(r: 0.004),
    ),
  ),
];

/// A full first page (so pagination triggers) and a short second page (so
/// the feed then ends with "You're all caught up").
List<FeedRun> _pagedPool() {
  final base = mockFeedVariations().map((e) => e.$2).toList();
  return [
    for (var i = 0; i < 19; i++)
      _mock(
        name: base[i % base.length].displayName,
        location: base[i % base.length].location,
        ago: Duration(hours: 2 + i * 9),
        km: base[i % base.length].distanceKm,
        pace: base[i % base.length].averagePace,
        secs: base[i % base.length].durationSeconds,
        elev: base[i % base.length].elevationGain,
        workoutType: base[i % base.length].workoutType,
        polyline: base[i % base.length].routePolyline,
        verified: base[i % base.length].isSubscribed,
        planName: base[i % base.length].planName,
        planProgress: base[i % base.length].planProgress,
        comments: base[i % base.length].commentCount,
        reactions: base[i % base.length].reactionCount,
        reacted: base[i % base.length].viewerReacted,
      ),
  ];
}

/// Local reaction "backend": resolves after a short delay with the new
/// state, or null (→ the card rolls back) when [fail] is on. No I/O.
Future<bool?> Function(int, {required bool currentlyReacted}) fakeToggler(
  ValueListenable<bool> fail,
) => (runId, {required currentlyReacted}) async {
  await Future<void>.delayed(const Duration(milliseconds: 500));
  return fail.value ? null : !currentlyReacted;
};

// ─────────────────────────────────────────────────────────────────────────────
// Shared preview controls (theme / text size / units), all local
// ─────────────────────────────────────────────────────────────────────────────

class _PreviewSettings {
  final ValueNotifier<ThemeMode> theme = ValueNotifier(ThemeMode.dark);
  final ValueNotifier<double> textScale = ValueNotifier(1.0);
  final ValueNotifier<bool> failReactions = ValueNotifier(false);

  /// Captured when the preview opens; put back when it closes.
  final bool _savedMiles = UnitUtils.useMilesNotifier.value;

  void restoreUnits() => UnitUtils.useMilesNotifier.value = _savedMiles;
}

/// Applies the preview theme + text scale to [child] without touching the
/// app's saved preferences.
class _PreviewFrame extends StatelessWidget {
  final _PreviewSettings settings;
  final Widget child;
  const _PreviewFrame({required this.settings, required this.child});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: settings.theme,
    builder: (context, mode, _) => Theme(
      data: mode == ThemeMode.light ? AppTheme.light : AppTheme.dark,
      child: ValueListenableBuilder<double>(
        valueListenable: settings.textScale,
        builder: (context, scale, _) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child,
        ),
      ),
    ),
  );
}

class _Controls extends StatelessWidget {
  final _PreviewSettings settings;
  final bool showFailSwitch;
  const _Controls({required this.settings, this.showFailSwitch = false});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget seg<T>(
      String label,
      ValueListenable<T> listenable,
      List<(T, String)> options,
      void Function(T) onSelect,
    ) => ValueListenableBuilder<T>(
      valueListenable: listenable,
      builder: (context, value, _) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            SizedBox(
              width: 72,
              child: Text(
                label,
                style: TextStyle(fontSize: 12, color: c.textSecondary),
              ),
            ),
            Expanded(
              child: SegmentedButton<T>(
                showSelectedIcon: false,
                segments: [
                  for (final (v, l) in options)
                    ButtonSegment(value: v, label: Text(l)),
                ],
                selected: {value},
                onSelectionChanged: (s) => onSelect(s.first),
              ),
            ),
          ],
        ),
      ),
    );

    return Column(
      children: [
        seg<ThemeMode>('Theme', settings.theme, const [
          (ThemeMode.dark, 'Dark'),
          (ThemeMode.light, 'Light'),
        ], (v) => settings.theme.value = v),
        seg<double>('Text size', settings.textScale, const [
          (1.0, '1.0×'),
          (1.3, '1.3×'),
          (2.0, '2.0×'),
        ], (v) => settings.textScale.value = v),
        seg<bool>(
          'Units',
          UnitUtils.useMilesNotifier,
          const [(false, 'km'), (true, 'mi')],
          (v) => UnitUtils.useMilesNotifier.value = v,
        ),
        if (showFailSwitch)
          seg<bool>(
            'Reactions',
            settings.failReactions,
            const [(false, 'Succeed'), (true, 'Fail → rollback')],
            (v) => settings.failReactions.value = v,
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feed · mock
// ─────────────────────────────────────────────────────────────────────────────

enum _MockFeedMode {
  populated('Populated → pagination → end of feed'),
  empty('Empty (no one followed)'),
  loading('Loading (never resolves)');

  const _MockFeedMode(this.label);
  final String label;
}

class FeedMockPreview extends StatefulWidget {
  const FeedMockPreview({super.key});

  @override
  State<FeedMockPreview> createState() => _FeedMockPreviewState();
}

class _FeedMockPreviewState extends State<FeedMockPreview> {
  final _settings = _PreviewSettings();

  @override
  void dispose() {
    _settings.restoreUnits();
    super.dispose();
  }

  Future<List<FeedRun>> Function({DateTime? before, int limit}) _loader(
    _MockFeedMode mode,
  ) {
    final pool = _pagedPool();
    return ({DateTime? before, int limit = 15}) async {
      switch (mode) {
        case _MockFeedMode.loading:
          return Completer<List<FeedRun>>().future; // never completes
        case _MockFeedMode.empty:
          await Future<void>.delayed(const Duration(milliseconds: 400));
          return const [];
        case _MockFeedMode.populated:
          await Future<void>.delayed(const Duration(milliseconds: 700));
          // Same keyset cursor the real service uses: runs older than before.
          return pool
              .where((r) => before == null || r.date.isBefore(before))
              .take(limit)
              .toList();
      }
    };
  }

  void _open(_MockFeedMode mode) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _PreviewFrame(
          settings: _settings,
          child: FeedScreen(
            feedLoader: _loader(mode),
            reactionToggler: fakeToggler(_settings.failReactions),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(title: const Text('Feed · mock')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Mock data only — nothing is read from or written to the backend '
            'feed. Reactions use a local fake.',
            style: TextStyle(fontSize: 12, color: c.textSecondary),
          ),
          const SizedBox(height: 16),
          _Controls(settings: _settings, showFailSwitch: true),
          const SizedBox(height: 8),
          for (final mode in _MockFeedMode.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton(
                onPressed: () => _open(mode),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: Text(mode.label),
              ),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feed cards · gallery
// ─────────────────────────────────────────────────────────────────────────────

class FeedCardsGallery extends StatefulWidget {
  const FeedCardsGallery({super.key});

  @override
  State<FeedCardsGallery> createState() => _FeedCardsGalleryState();
}

class _FeedCardsGalleryState extends State<FeedCardsGallery> {
  final _settings = _PreviewSettings();
  late final _variations = mockFeedVariations();

  @override
  void dispose() {
    _settings.restoreUnits();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final toggler = fakeToggler(_settings.failReactions);
    return _PreviewFrame(
      settings: _settings,
      child: Builder(
        builder: (context) {
          final c = context.colors;
          return Scaffold(
            backgroundColor: c.background,
            appBar: AppBar(title: const Text('Feed cards · gallery')),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _Controls(settings: _settings, showFailSwitch: true),
                for (final (label, run) in _variations) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                    child: Text(
                      label,
                      style: TextStyle(fontSize: 11, color: c.textSecondary),
                    ),
                  ),
                  RunFeedCard(
                    run: run,
                    reactionToggler: toggler,
                    onTapAthlete: () => ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(
                            "Would open ${run.displayName}'s profile",
                          ),
                        ),
                      ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
