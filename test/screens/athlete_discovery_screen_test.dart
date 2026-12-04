/// AthleteDiscoveryScreen states: loading, suggested list, empty, error with
/// Retry; debounced search; inline Follow / Following with a busy state and a
/// failure message; no Follow button when signed out.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/athlete_discovery_screen.dart';
import 'package:run_app/services/social_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/discovery_fakes.dart';

/// Follow store whose writes wait for [gate] — lets a test see the busy state.
class _GatedFollowStore extends FakeFollowStore {
  _GatedFollowStore(super.world);
  Completer<void>? gate;

  @override
  Future<String?> add(String followerId, String followingId) async {
    await gate?.future;
    return super.add(followerId, followingId);
  }
}

void main() {
  const me = 'me';

  late DiscoveryWorld world;
  late _GatedFollowStore follows;
  late FakeDiscoveryStore discovery;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    world = DiscoveryWorld()
      ..addProfile(me, 'Me Myself', runs: 99)
      ..addProfile('a', 'Arun', runs: 50)
      ..addProfile('b', 'Bala', runs: 40);
    follows = _GatedFollowStore(world);
    discovery = FakeDiscoveryStore(world);
  });

  Widget screen({String? uid = me}) => MaterialApp(
    theme: ThemeData(extensions: const [AppColors.dark]),
    home: AthleteDiscoveryScreen(
      service: SocialService.forTest(
        store: follows,
        uid: uid,
        discoveryStore: discovery,
      ),
    ),
  );

  Future<void> search(WidgetTester t, String q) async {
    await t.enterText(find.byType(TextField), q);
    await t.pump(const Duration(milliseconds: 350)); // debounce
    await t.pumpAndSettle();
  }

  Finder followButton(String id) => find.byKey(ValueKey('follow-$id'));

  testWidgets(
    'shows placeholders, then suggested runners with Follow buttons',
    (t) async {
      await t.pumpWidget(screen());
      expect(find.byKey(const Key('discovery-skeleton')), findsOneWidget);

      await t.pumpAndSettle();
      expect(find.text('ACTIVE RUNNERS'), findsOneWidget);
      expect(find.text('Arun'), findsOneWidget);
      expect(find.text('Bala'), findsOneWidget);
      expect(find.text('Me Myself'), findsNothing);
      expect(followButton('a'), findsOneWidget);
      // One relationship query for the whole list, not one per row.
      expect(discovery.edgeCalls, 1);
    },
  );

  testWidgets('already-followed athletes are not suggested', (t) async {
    world.follow(me, 'a');
    await t.pumpWidget(screen());
    await t.pumpAndSettle();
    expect(find.text('Arun'), findsNothing);
    expect(find.text('Bala'), findsOneWidget);
  });

  testWidgets('"Follows you" pill comes from the batch lookup', (t) async {
    world.follow('b', me);
    await t.pumpWidget(screen());
    await t.pumpAndSettle();
    expect(find.text('Follows you'), findsOneWidget);
  });

  testWidgets('no suggestions → empty hint, no Retry', (t) async {
    world.profiles.removeWhere((id, _) => id != me);
    await t.pumpWidget(screen());
    await t.pumpAndSettle();
    expect(find.textContaining('No suggestions right now'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('suggestion failure → error + Retry, which reloads', (t) async {
    discovery.failSuggest = true;
    await t.pumpWidget(screen());
    await t.pumpAndSettle();
    expect(find.text("Couldn't load suggestions."), findsOneWidget);
    expect(find.text('ACTIVE RUNNERS'), findsNothing);

    discovery.failSuggest = false;
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text('Arun'), findsOneWidget);
  });

  testWidgets('relationship lookup failure is an error, not "Follow"', (
    t,
  ) async {
    discovery.failEdges = true;
    await t.pumpWidget(screen());
    await t.pumpAndSettle();
    expect(find.text("Couldn't load suggestions."), findsOneWidget);
    expect(find.text('Follow'), findsNothing);
  });

  testWidgets('search shows matches, then the empty state', (t) async {
    await t.pumpWidget(screen());
    await t.pumpAndSettle();

    await search(t, 'bal');
    expect(find.text('Bala'), findsOneWidget);
    expect(find.text('Arun'), findsNothing);
    expect(find.text('ACTIVE RUNNERS'), findsNothing);

    await search(t, 'zzz');
    expect(find.text("No runners found matching 'zzz'."), findsOneWidget);
  });

  testWidgets('search failure → error + Retry, which re-runs the search', (
    t,
  ) async {
    await t.pumpWidget(screen());
    await t.pumpAndSettle();

    discovery.failSearch = true;
    await search(t, 'ar');
    expect(find.text("Couldn't search runners."), findsOneWidget);
    expect(find.textContaining('No runners found'), findsNothing);

    discovery.failSearch = false;
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text('Arun'), findsOneWidget);
  });

  testWidgets('Follow → busy → Following; tap again unfollows', (t) async {
    await t.pumpWidget(screen());
    await t.pumpAndSettle();

    follows.gate = Completer<void>();
    await t.tap(followButton('a'));
    await t.pump();
    // Busy: spinner on the button, a second tap is ignored.
    expect(
      find.descendant(
        of: followButton('a'),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    await t.tap(followButton('a'));
    follows.gate!.complete();
    await t.pumpAndSettle();

    expect(follows.writes, 1);
    expect(world.edges, contains((me, 'a')));
    expect(
      find.descendant(of: followButton('a'), matching: find.text('Following')),
      findsOneWidget,
    );

    follows.gate = null;
    await t.tap(followButton('a'));
    await t.pumpAndSettle();
    expect(world.edges, isNot(contains((me, 'a'))));
    expect(
      find.descendant(of: followButton('a'), matching: find.text('Follow')),
      findsOneWidget,
    );
  });

  testWidgets('a failed follow keeps "Follow" and explains', (t) async {
    follows.failWrites = true;
    await t.pumpWidget(screen());
    await t.pumpAndSettle();

    await t.tap(followButton('b'));
    await t.pumpAndSettle();
    expect(find.text("Couldn't follow Bala. Try again."), findsOneWidget);
    expect(
      find.descendant(of: followButton('b'), matching: find.text('Follow')),
      findsOneWidget,
    );
    expect(world.edges, isEmpty);
  });

  testWidgets('signed out: runners listed, no Follow buttons', (t) async {
    await t.pumpWidget(screen(uid: null));
    await t.pumpAndSettle();
    expect(find.text('Arun'), findsOneWidget);
    expect(followButton('a'), findsNothing);
    expect(follows.writes, 0);
  });
}
