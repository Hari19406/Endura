/// Followers / Following: honest empty and error states, paging, order,
/// Follow buttons, "You", search, Remove copy, tabs, and the Find runners
/// unfollow confirm + hide.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/athlete_discovery_screen.dart';
import 'package:run_app/screens/athlete_list_screen.dart';
import 'package:run_app/services/social_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/discovery_fakes.dart';

class _People extends FakePeopleStore {
  _People(super.world);
  bool fail = false;

  @override
  Future<List<String>> relatedIds(
    String userId, {
    required bool followers,
    required int limit,
    int offset = 0,
  }) async {
    if (fail) throw Exception('offline');
    return super.relatedIds(
      userId,
      followers: followers,
      limit: limit,
      offset: offset,
    );
  }
}

void main() {
  const me = 'me';
  late DiscoveryWorld world;
  late _People people;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    world = DiscoveryWorld()
      ..addProfile(me, 'Me Myself')
      ..addProfile('a', 'Arun')
      ..addProfile('b', 'Bala')
      ..addProfile('p', 'Priya', isPublic: false);
    people = _People(world);
  });

  SocialService service() => SocialService.forTest(
    store: FakeFollowStore(world),
    uid: me,
    peopleStore: people,
    discoveryStore: FakeDiscoveryStore(world),
    profileStore: FakeProfileStore(world),
  );

  Widget app(Widget home) => MaterialApp(
    theme: ThemeData(extensions: const [AppColors.dark]),
    home: home,
  );

  Future<void> open(
    WidgetTester t, {
    String user = me,
    AthleteListMode mode = AthleteListMode.followers,
  }) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      app(AthleteListScreen(userId: user, mode: mode, service: service())),
    );
    await t.pumpAndSettle();
  }

  testWidgets('own empty followers offers Find runners', (t) async {
    await open(t);
    expect(find.text('No followers yet.'), findsOneWidget);
    expect(find.text('Find runners'), findsOneWidget);
    expect(find.text('You'), findsOneWidget); // title
  });

  testWidgets('load failure is an error with Try again', (t) async {
    people.fail = true;
    await open(t);
    expect(find.text("Couldn't load followers."), findsOneWidget);
    expect(find.text('No followers yet.'), findsNothing);
    people.fail = false;
    world.follow('a', me);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text('Arun'), findsOneWidget);
  });

  testWidgets('followers: Follow back, remove warning for a public account', (
    t,
  ) async {
    world.follow('a', me);
    await open(t);
    expect(find.text('Follow back'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('remove-a')));
    await t.pumpAndSettle();
    expect(
      find.textContaining('can still see your public runs'),
      findsOneWidget,
    );
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    expect(find.text('Arun'), findsNothing);
    expect(world.edges, isNot(contains(('a', me))));
  });

  testWidgets("someone else's list: their name, You row, both tabs", (t) async {
    world
      ..follow(me, 'a')
      ..follow('a', 'b');
    await open(t, user: 'a');
    expect(find.text('Arun'), findsOneWidget); // title
    expect(find.byKey(const ValueKey('person-me')), findsOneWidget);
    expect(find.byKey(const ValueKey('follow-me')), findsNothing);
    await t.tap(find.text('Following'));
    await t.pumpAndSettle();
    expect(find.text('Bala'), findsOneWidget);
  });

  testWidgets('pages with Show more, and search finds unloaded people', (
    t,
  ) async {
    for (var i = 0; i < 40; i++) {
      final id = 'f$i';
      world
        ..addProfile(id, 'Runner ${i.toString().padLeft(2, '0')}')
        ..follow(id, me);
    }
    await open(t);
    expect(find.text('Runner 35'), findsNothing);
    await t.enterText(find.byType(TextField), 'runner 35');
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('person-f35')), findsOneWidget);
    await t.tap(find.byTooltip('Clear'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('person-f39')),
      500,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.byKey(const ValueKey('person-f39')), findsOneWidget);
  });

  testWidgets('Find runners: private unfollow confirms; ✕ hides with Undo', (
    t,
  ) async {
    world.follow(me, 'p');
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(AthleteDiscoveryScreen(service: service())));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byType(TextField)).autofocus, isFalse);

    await t.tap(find.byKey(const ValueKey('hide-a')));
    await t.pumpAndSettle();
    expect(find.text('Arun'), findsNothing);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(find.text('Arun'), findsOneWidget);

    await t.enterText(find.byType(TextField), 'priya');
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('follow-p')));
    await t.pumpAndSettle();
    expect(find.text('Unfollow Priya?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(world.edges, contains((me, 'p')));
  });
}
