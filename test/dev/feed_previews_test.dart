/// Dev Launcher Feed previews: mock data only, reactions never reach the
/// real service, every variation lays out at 320 / 375dp in both themes and
/// at larger text, and the mock feed modes drive the real FeedScreen states.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/dev/feed_previews.dart';
import 'package:run_app/screens/feed_screen.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/utils/unit_utils.dart';

Future<void> _size(WidgetTester t, double width, [double height = 6000]) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, height);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

Widget _app(Widget home) => MaterialApp(theme: AppTheme.dark, home: home);

void main() {
  tearDown(() => UnitUtils.useMilesNotifier.value = false);

  test('every mock run has a negative id (can never match a real run)', () {
    final runs = mockFeedVariations().map((e) => e.$2).toList();
    expect(runs, hasLength(greaterThanOrEqualTo(7)));
    for (final r in runs) {
      expect(r.runId, isNegative, reason: r.displayName);
    }
  });

  test('variations cover the card states that a real feed may lack', () {
    final runs = mockFeedVariations().map((e) => e.$2).toList();
    expect(runs.any((r) => r.planName != null), isTrue);
    expect(runs.any((r) => r.planName == null), isTrue);
    expect(runs.any((r) => r.isSubscribed), isTrue);
    expect(runs.any((r) => !r.isSubscribed), isTrue);
    expect(runs.any((r) => r.points.length > 1), isTrue);
    expect(runs.any((r) => r.points.isEmpty), isTrue);
    expect(runs.any((r) => r.elevationGain == 0), isTrue);
    expect(runs.any((r) => r.location == null), isTrue);
    expect(runs.any((r) => r.viewerReacted), isTrue);
    expect(runs.any((r) => r.reactionCount == 0), isTrue);
    expect(runs.any((r) => r.commentCount > 99), isTrue);
  });

  group('Feed cards · gallery', () {
    for (final width in [320.0, 375.0]) {
      for (final theme in ['Dark', 'Light']) {
        for (final scale in ['1.0×', '1.3×', '2.0×']) {
          testWidgets('${width.toInt()}dp $theme $scale: every variation, '
              'no overflow', (t) async {
            await _size(t, width, 9000);
            await t.pumpWidget(_app(const FeedCardsGallery()));
            await t.tap(find.text(theme));
            await t.pumpAndSettle();
            await t.tap(find.text(scale));
            await t.pumpAndSettle();
            expect(
              find.byType(RunFeedCard),
              findsNWidgets(mockFeedVariations().length),
            );
            expect(t.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('reactions use the local fake: success sticks, forced '
        'failure rolls back — no service call', (t) async {
      await _size(t, 375);
      await t.pumpWidget(_app(const FeedCardsGallery()));
      final firstCard = find.byType(RunFeedCard).first;
      Finder inFirst(Finder f) => find.descendant(of: firstCard, matching: f);

      expect(inFirst(find.text('7 people cheered')), findsOneWidget);
      await t.tap(inFirst(find.byTooltip('Cheer')));
      await t.pump();
      expect(inFirst(find.text('You and 7 others cheered')), findsOneWidget);
      // The real SocialService (no Supabase here) would fail and roll back;
      // the fake resolves with success, so the reaction stays.
      await t.pump(const Duration(milliseconds: 600));
      expect(inFirst(find.text('You and 7 others cheered')), findsOneWidget);
      expect(find.textContaining("Couldn't update"), findsNothing);

      await t.tap(find.text('Fail → rollback'));
      await t.pumpAndSettle();
      await t.tap(inFirst(find.byTooltip('Remove cheer')));
      await t.pump();
      expect(inFirst(find.text('7 people cheered')), findsOneWidget); // optimistic
      await t.pump(const Duration(milliseconds: 600));
      expect(inFirst(find.text('You and 7 others cheered')), findsOneWidget);
      expect(find.textContaining("Couldn't update"), findsOneWidget);
    });

    testWidgets('units switch is local and restored on close', (t) async {
      await _size(t, 375);
      UnitUtils.useMilesNotifier.value = false;
      await t.pumpWidget(_app(const FeedCardsGallery()));
      await t.tap(find.text('mi'));
      await t.pumpAndSettle();
      expect(UnitUtils.useMilesNotifier.value, isTrue);
      await t.pumpWidget(_app(const SizedBox()));
      expect(UnitUtils.useMilesNotifier.value, isFalse);
    });
  });

  group('Feed · mock', () {
    Future<void> open(WidgetTester t, String label) async {
      await _size(t, 375, 812);
      await t.pumpWidget(_app(const FeedMockPreview()));
      await t.tap(find.textContaining(label));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
    }

    testWidgets('loading never resolves: skeleton cards stay', (t) async {
      await open(t, 'Loading');
      await t.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('feed-loading')), findsOneWidget);
    });

    testWidgets('empty: the Find Runners state', (t) async {
      await open(t, 'Empty');
      await t.pumpAndSettle();
      expect(find.text('See what friends are up to'), findsOneWidget);
    });

    testWidgets('populated: a full page, pagination, then end of feed', (
      t,
    ) async {
      await open(t, 'Populated');
      // The mock page lands after a 700ms simulated network delay.
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.byType(RunFeedCard), findsWidgets);
      expect(find.byKey(const Key('feed-end')), findsNothing);

      // Scroll until the next page is requested (spinner row), let the
      // mock page land, then scroll on to the end-of-feed note.
      final list = find.byType(Scrollable).first;
      for (var i = 0; i < 100; i++) {
        if (find.byType(CircularProgressIndicator).evaluate().isNotEmpty) break;
        await t.drag(list, const Offset(0, -700));
        await t.pump();
      }
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byKey(const Key('feed-end')),
        600,
        maxScrolls: 50,
      );
      await t.pumpAndSettle();
      expect(find.byKey(const Key('feed-end')), findsOneWidget);
    });
  });
}
