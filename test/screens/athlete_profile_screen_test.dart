/// Athlete profile audit fixes: honest load errors, relationship context,
/// activities, block / unblock / report, and the Blocked accounts list.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/athlete_profile_screen.dart';
import 'package:run_app/screens/blocked_accounts_screen.dart';
import 'package:run_app/services/social_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/discovery_fakes.dart';

class _Feed implements FeedStore {
  _Feed(this.world);
  final DiscoveryWorld world;

  @override
  Future<List<String>> followingIds(String me) async => const [];
  @override
  Future<List<Map<String, dynamic>>> runsForUsers(
    List<String> userIds, {
    DateTime? before,
    required int limit,
  }) async => const [];
  @override
  Future<Map<String, Map<String, dynamic>>> profilesByIds(
    List<String> ids,
  ) async => {
    for (final id in ids)
      if (world.profiles[id] != null) id: world.profiles[id]!,
  };
  @override
  Future<Map<int, int>> commentCountsFor(List<int> runIds) async => const {};
  @override
  Future<Map<int, int>> reactionCountsFor(List<int> runIds) async => const {};
  @override
  Future<Set<int>> reactedRunIdsFor(String userId, List<int> runIds) async =>
      const {};
}

void main() {
  const me = 'me';
  late DiscoveryWorld world;
  late FakeDiscoveryStore discovery;
  late FakeProfileStore profiles;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    world = DiscoveryWorld()
      ..addProfile(me, 'Me Myself')
      ..addProfile('r', 'Ravi', runs: 12)
      ..addProfile('mira', 'Mira')
      ..addProfile('p', 'Priya', isPublic: false);
    world
      ..follow('r', me)
      ..follow(me, 'mira')
      ..follow('mira', 'r');
    discovery = FakeDiscoveryStore(world);
    profiles = FakeProfileStore(world)
      ..runs.add({
        'id': 1,
        'user_id': 'r',
        'date': '2026-11-01T06:00:00Z',
        'distance': 5.0,
        'distance_km': 5.0,
        'average_pace': '5:30',
        'duration_seconds': 1650,
        'title': 'Morning Run',
      });
  });

  SocialService service() => SocialService.forTest(
    store: FakeFollowStore(world),
    uid: me,
    discoveryStore: discovery,
    profileStore: profiles,
    feedStore: _Feed(world),
  );

  Widget app(Widget home) => MaterialApp(
    theme: ThemeData(extensions: const [AppColors.dark]),
    home: home,
  );

  Widget profile(String id) => app(
    AthleteProfileScreen(
      athleteId: id,
      service: service(),
      shoeLoader: (_) async => const [],
    ),
  );

  Future<void> open(WidgetTester t, Widget w) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(w);
    await t.pumpAndSettle();
  }

  Future<void> menu(WidgetTester t, String item) async {
    await t.tap(find.byKey(const Key('profile-menu')));
    await t.pumpAndSettle();
    await t.tap(find.text(item));
    await t.pumpAndSettle();
  }

  testWidgets('relationship context and the activities tab', (t) async {
    await open(t, profile('r'));
    expect(find.text('Follows you'), findsOneWidget);
    expect(find.text('Follow back'), findsOneWidget);
    expect(find.text('Followed by Mira'), findsOneWidget);
    expect(find.text('Activities'), findsWidgets);
    expect(find.byKey(const ValueKey('profile-run-1')), findsOneWidget);
    expect(find.text('Stats'), findsOneWidget);
    expect(find.text('Gear'), findsOneWidget);
  });

  testWidgets('a failed load is an error with Try again, not "unavailable"', (
    t,
  ) async {
    discovery.failEdges = false;
    final broken = _Broken(world);
    await open(
      t,
      app(
        AthleteProfileScreen(
          athleteId: 'r',
          service: SocialService.forTest(
            store: FakeFollowStore(world),
            uid: me,
            discoveryStore: broken,
            profileStore: profiles,
            feedStore: _Feed(world),
          ),
          shoeLoader: (_) async => const [],
        ),
      ),
    );
    expect(find.text("Couldn't load this profile."), findsOneWidget);
    expect(find.textContaining('unavailable'), findsNothing);
    broken.fail = false;
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text('Follow back'), findsOneWidget);
  });

  testWidgets('unknown counts show a dash; failed activities say so', (
    t,
  ) async {
    profiles
      ..failCounts = true
      ..failRuns = true;
    await open(t, profile('r'));
    expect(find.text('–'), findsNWidgets(2));
    expect(find.text("Couldn't load activities."), findsOneWidget);
    profiles.failRuns = false;
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('profile-run-1')), findsOneWidget);
  });

  testWidgets('a private athlete shows the locked panel', (t) async {
    await open(t, profile('p'));
    expect(find.byKey(const Key('private-account-panel')), findsOneWidget);
    expect(find.text('Activities'), findsOneWidget); // header count label only
    expect(find.text('Gear'), findsNothing);
  });

  testWidgets('block asks first, hides everything, and unblock restores', (
    t,
  ) async {
    await open(t, profile('r'));
    await menu(t, 'Block');
    expect(find.text('Block Ravi?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(profiles.blocks, isEmpty);

    await menu(t, 'Block');
    await t.tap(find.byKey(const Key('profile-confirm')));
    await t.pumpAndSettle();
    expect(profiles.blocks, [(me, 'r')]);
    expect(find.byKey(const Key('blocked-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-run-1')), findsNothing);
    expect(find.text('Follow back'), findsNothing);

    await t.tap(find.byKey(const Key('profile-unblock-button')));
    await t.pumpAndSettle();
    expect(profiles.blocks, isEmpty);
    expect(find.byKey(const Key('blocked-panel')), findsNothing);
  });

  testWidgets('a failed block changes nothing and says so', (t) async {
    profiles.failBlock = true;
    await open(t, profile('r'));
    await menu(t, 'Block');
    await t.tap(find.byKey(const Key('profile-confirm')));
    await t.pumpAndSettle();
    expect(find.text("Couldn't block Ravi. Try again."), findsOneWidget);
    expect(find.byKey(const Key('blocked-panel')), findsNothing);
  });

  testWidgets('report a person', (t) async {
    await open(t, profile('r'));
    await menu(t, 'Report');
    expect(find.text('Report Ravi'), findsOneWidget);
    await t.tap(find.byKey(const Key('profile-report-reason-harassment')));
    await t.pumpAndSettle();
    expect(profiles.reports, [('r', 'harassment')]);
    expect(find.text("Thanks. We'll review this profile."), findsOneWidget);
  });

  testWidgets('Blocked accounts lists people and unblocks', (t) async {
    profiles.blocks.add((me, 'r'));
    await open(t, app(BlockedAccountsScreen(service: service())));
    expect(find.text('Ravi'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('unblock-r')));
    await t.pumpAndSettle();
    expect(profiles.blocks, isEmpty);
    expect(find.text("You haven't blocked anyone."), findsOneWidget);
  });

  test('blocked people are left out of search and suggestions', () async {
    profiles.blocks.add((me, 'r'));
    final svc = service();
    expect(await svc.searchAthletes('ravi'), isEmpty);
    final s = await svc.discoverySuggestions(recentIds: ['r']);
    expect(s.everyone.map((a) => a.id), isNot(contains('r')));
  });
}

/// Profile reads fail until [fail] is cleared.
class _Broken extends FakeDiscoveryStore {
  _Broken(super.world);
  bool fail = true;

  @override
  Future<List<Map<String, dynamic>>> profilesByIds(List<String> ids) {
    if (fail) throw Exception('offline');
    return super.profilesByIds(ids);
  }
}
