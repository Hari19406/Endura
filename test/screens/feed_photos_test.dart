/// Feed cards with photos: a swipeable carousel (photos first, route map last)
/// replaces the plain map; runs without photos are unchanged. The feed loads
/// every page's photos in one batch and never fails because of them.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/feed_run.dart';
import 'package:run_app/models/run_photo.dart';
import 'package:run_app/screens/feed_screen.dart';
import 'package:run_app/services/social_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/widgets/route_trace_painter.dart';

import '../services/social_service_test.dart'
    show InMemoryFeedStore, InMemoryFollowStore, FollowEdge;

const _route = '12.97,77.59;12.972,77.591;12.974,77.593';

RunPhoto _photo(String id, int position) => RunPhoto(
  id: id,
  position: position,
  cloudRunId: 1,
  storagePath: 'a1/1/$id.jpg',
  thumbPath: 'a1/1/${id}_t.jpg',
  state: RunPhotoState.uploaded,
  createdAt: DateTime.utc(2026, 11, 9),
);

FeedRun _run({String route = _route, List<RunPhoto> photos = const []}) =>
    FeedRun(
      runId: 1,
      athleteId: 'a1',
      displayName: 'Runner',
      date: DateTime.utc(2026, 11, 9),
      distanceKm: 6,
      averagePace: '5:20',
      durationSeconds: 1900,
      routePolyline: route,
      photos: photos,
    );

Widget _host(FeedRun run) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  home: Scaffold(
    body: SingleChildScrollView(
      child: RunFeedCard(run: run, onTapAthlete: () {}),
    ),
  ),
);

bool _isRouteTrace(Widget w) =>
    w is CustomPaint && w.painter is RouteTracePainter;

void main() {
  group('RunFeedCard', () {
    testWidgets('no photos → the plain route map, no carousel', (t) async {
      await t.pumpWidget(_host(_run()));
      expect(find.byKey(const Key('feed-card-route')), findsOneWidget);
      expect(find.byKey(const Key('feed-card-media')), findsNothing);
    });

    testWidgets('photos → carousel with photos first and the map last', (
      t,
    ) async {
      await t.pumpWidget(
        _host(
          _run(photos: [_photo('p1', 0), _photo('p2', 1), _photo('p3', 2)]),
        ),
      );
      await t.pump();

      expect(find.byKey(const Key('feed-card-media')), findsOneWidget);
      expect(find.text('1 / 4'), findsOneWidget, reason: '3 photos + map');
      expect(find.bySemanticsLabel('Run photo 1 of 3'), findsOneWidget);
      expect(
        find.byWidgetPredicate(_isRouteTrace),
        findsNothing,
        reason: 'map is the last slide, not built yet',
      );

      for (var i = 0; i < 3; i++) {
        await t.drag(
          find.byKey(const Key('feed-card-media')),
          const Offset(-500, 0),
        );
        await t.pumpAndSettle();
      }
      expect(find.text('4 / 4'), findsOneWidget);
      expect(find.byWidgetPredicate(_isRouteTrace), findsOneWidget);
    });

    testWidgets('one photo and no GPS → a single slide, no counter', (t) async {
      await t.pumpWidget(_host(_run(route: '', photos: [_photo('p1', 0)])));
      await t.pump();

      expect(find.byKey(const Key('feed-card-media')), findsOneWidget);
      expect(find.byKey(const Key('feed-card-media-counter')), findsNothing);
      expect(find.byWidgetPredicate(_isRouteTrace), findsNothing);
    });
  });

  group('fetchFriendsFeed photos', () {
    const me = 'me';
    const other = 'other';

    Map<String, dynamic> runRow(int id) => {
      'id': id,
      'user_id': other,
      'date': DateTime.utc(2026, 11, 9, id).toIso8601String(),
      'distance_km': 5.0,
      'average_pace': '5:00',
      'duration_seconds': 1500,
    };

    late InMemoryFeedStore feed;
    setUp(() {
      feed = InMemoryFeedStore()
        ..follows.add(const FollowEdge(me, other))
        ..runs.addAll([runRow(1), runRow(2)]);
    });

    test('attaches each run its photos, loaded once for the page', () async {
      final calls = <List<int>>[];
      final svc = SocialService.forTest(
        store: InMemoryFollowStore(),
        uid: me,
        feedStore: feed,
        loadRunPhotos: (ids) async {
          calls.add(ids);
          return {
            1: [_photo('p1', 0)],
          };
        },
      );

      final page = await svc.fetchFriendsFeed();

      expect(calls, hasLength(1));
      expect(calls.single.toSet(), {1, 2});
      final byId = {for (final r in page) r.runId: r};
      expect(byId[1]!.photos.single.id, 'p1');
      expect(byId[2]!.photos, isEmpty);
    });

    test('a photo failure still returns the runs', () async {
      final svc = SocialService.forTest(
        store: InMemoryFollowStore(),
        uid: me,
        feedStore: feed,
        loadRunPhotos: (_) async => throw StateError('storage down'),
      );

      final page = await svc.fetchFriendsFeed();

      expect(page, hasLength(2));
      expect(page.every((r) => r.photos.isEmpty), isTrue);
    });
  });
}
