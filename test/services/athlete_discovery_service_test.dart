/// SocialService discovery: suggestions exclude you and anyone you follow,
/// search is name-only over public named athletes, relationships come back in
/// one batch query, failures throw [SocialLoadException], and follow /
/// unfollow require a signed-in user.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/social_service.dart';

import 'discovery_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const me = 'me';

  late DiscoveryWorld world;
  late FakeFollowStore follows;
  late FakeDiscoveryStore discovery;
  late SocialService svc;

  SocialService serviceFor(String? uid) => SocialService.forTest(
    store: follows,
    uid: uid,
    discoveryStore: discovery,
    peopleStore: FakePeopleStore(world),
  );

  setUp(() {
    world = DiscoveryWorld()
      ..addProfile(me, 'Me Myself', runs: 99)
      ..addProfile('a', 'Arun', runs: 50)
      ..addProfile('b', 'Bala', runs: 40)
      ..addProfile('c', 'Chitra', runs: 30)
      ..addProfile('p', 'Private Priya', runs: 80, isPublic: false)
      ..addProfile('n', null, runs: 70);
    follows = FakeFollowStore(world);
    discovery = FakeDiscoveryStore(world);
    svc = serviceFor(me);
  });

  List<String> ids(List<dynamic> people) => [for (final p in people) p.id];

  group('suggestedAthletes', () {
    test(
      'most active first, private included; never yourself or unnamed',
      () async {
        expect(ids(await svc.suggestedAthletes()), ['p', 'a', 'b', 'c']);
      },
    );

    test('excludes athletes you have requested to follow', () async {
      await svc.follow('p'); // private → pending
      expect(ids(await svc.suggestedAthletes()), ['a', 'b', 'c']);
    });

    test('excludes athletes you already follow', () async {
      world
        ..follow(me, 'a')
        ..follow('b', me); // b follows me — still suggested
      expect(ids(await svc.suggestedAthletes()), ['p', 'b', 'c']);
    });

    test('respects the limit', () async {
      expect(ids(await svc.suggestedAthletes(limit: 2)), ['p', 'a']);
    });

    test(
      'signed out still lists public athletes, reads no follow edges',
      () async {
        final people = await serviceFor(null).suggestedAthletes();
        expect(ids(people), [me, 'p', 'a', 'b', 'c']);
        expect(discovery.followingCalls, 0);
      },
    );

    test('failure throws SocialLoadException (not an empty list)', () async {
      discovery.failSuggest = true;
      expect(svc.suggestedAthletes(), throwsA(isA<SocialLoadException>()));
    });
  });

  group('searchAthletes', () {
    test('case-insensitive name match, excluding yourself', () async {
      expect(ids(await svc.searchAthletes('A')), containsAll(['a', 'b', 'c']));
      expect(ids(await svc.searchAthletes('me')), isEmpty);
      expect(ids(await svc.searchAthletes('chi')), ['c']);
    });

    test('blank query returns nothing without hitting the store', () async {
      expect(await svc.searchAthletes('   '), isEmpty);
      expect(discovery.searchCalls, 0);
    });

    test('finds private athletes too (shown with a lock)', () async {
      final found = await svc.searchAthletes('priya');
      expect(ids(found), ['p']);
      expect(found.single.isPublic, isFalse);
    });

    test('failure throws SocialLoadException', () async {
      discovery.failSearch = true;
      expect(svc.searchAthletes('ar'), throwsA(isA<SocialLoadException>()));
    });
  });

  group('relationshipsAmong — one query per batch', () {
    test('both directions resolved from a single lookup', () async {
      world
        ..follow(me, 'a')
        ..follow('b', me)
        ..follow(me, 'c')
        ..follow('c', me)
        ..follow('a', 'b'); // unrelated edge
      final rel = await svc.relationshipsAmong(['a', 'b', 'c']);
      expect(rel.youFollow, {'a', 'c'});
      expect(rel.followsYou, {'b', 'c'});
      expect(discovery.edgeCalls, 1);
    });

    test('signed out → empty, no query', () async {
      final rel = await serviceFor(null).relationshipsAmong(['a']);
      expect(rel.youFollow, isEmpty);
      expect(rel.followsYou, isEmpty);
      expect(discovery.edgeCalls, 0);
    });

    test('failure throws instead of reporting "not following"', () async {
      discovery.failEdges = true;
      expect(
        svc.relationshipsAmong(['a']),
        throwsA(isA<SocialLoadException>()),
      );
    });
  });

  group('follow / unfollow', () {
    test('follow then unfollow writes only my edge', () async {
      expect(await svc.follow('a'), FollowState.following);
      expect(world.edges, {(me, 'a')});
      expect(await svc.unfollow('a'), isTrue);
      expect(world.edges, isEmpty);
    });

    test('following a private athlete sends a request, not a follow', () async {
      expect(await svc.follow('p'), FollowState.requested);
      expect(world.edges, isEmpty);
      expect(await svc.followState('p'), FollowState.requested);
      final rel = await svc.relationshipsAmong(['p']);
      expect(rel.stateOf('p'), FollowState.requested);
      expect(rel.youFollow, isEmpty);
    });

    test('tapping Requested cancels the request', () async {
      await svc.follow('p');
      expect(
        await svc.toggleFollow('p', from: FollowState.requested),
        FollowState.none,
      );
      expect(world.pending, isEmpty);
    });

    test('the private athlete confirms or deletes requests', () async {
      final priya = serviceFor('p');
      await svc.follow('p');
      await serviceFor('a').follow('p');
      expect(ids(await priya.followRequests()), containsAll([me, 'a']));

      expect(await priya.acceptRequest(me), isTrue);
      expect(world.edges, {(me, 'p')});
      expect(await svc.followState('p'), FollowState.following);

      expect(await priya.removeFollower('a'), isTrue); // delete request
      expect(world.pending, isEmpty);
      expect(await priya.followRequests(), isEmpty);

      expect(await priya.removeFollower(me), isTrue); // remove follower
      expect(world.edges, isEmpty);
    });

    test('canView: self, public, or accepted follow only', () async {
      final people = await svc.searchAthletes('i'); // Priya, Chitra…
      final priya = people.firstWhere((x) => x.id == 'p');
      final chitra = people.firstWhere((x) => x.id == 'c');
      expect(svc.canView(chitra, FollowState.none), isTrue);
      expect(svc.canView(priya, FollowState.none), isFalse);
      expect(svc.canView(priya, FollowState.requested), isFalse);
      expect(svc.canView(priya, FollowState.following), isTrue);
    });

    test('signed out cannot follow or unfollow — no write attempted', () async {
      final anon = serviceFor(null);
      expect(await anon.follow('a'), isNull);
      expect(await anon.unfollow('a'), isFalse);
      expect(follows.writes, 0);
    });

    test('a rejected write reports failure', () async {
      follows.failWrites = true;
      expect(await svc.follow('a'), isNull);
      expect(world.edges, isEmpty);
    });
  });
}
