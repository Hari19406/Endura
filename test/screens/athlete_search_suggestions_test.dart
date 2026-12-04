/// Search suggestions: RECENT / FOLLOW BACK / PEOPLE YOU MAY KNOW / NEAR YOU /
/// ACTIVE RUNNERS sections (no one twice), reasons, per-section failure,
/// recent add / remove / clear, and search ranking with the match in bold.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/screens/athlete_discovery_screen.dart';
import 'package:run_app/services/recent_athletes.dart';
import 'package:run_app/services/social_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/discovery_fakes.dart';

void main() {
  const me = 'me';
  late DiscoveryWorld world;
  late FakeDiscoveryStore discovery;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    // Opening a profile needs a Supabase instance (never contacted).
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
      ..addProfile(me, 'Me Myself', runs: 99, city: 'Coimbatore')
      ..addProfile('mira', 'Mira', runs: 10)
      ..addProfile('kavi', 'Kavi', runs: 12)
      ..addProfile('ravi', 'Ravi', runs: 30)
      ..addProfile('fan', 'Fanny', runs: 3)
      ..addProfile('local', 'Lakshmi', runs: 25, city: 'coimbatore')
      ..addProfile('busy', 'Bala', runs: 80);
    // I follow Mira and Kavi; both follow Ravi → friend of friends.
    world
      ..follow(me, 'mira')
      ..follow(me, 'kavi')
      ..follow('mira', 'ravi')
      ..follow('kavi', 'ravi')
      ..follow('fan', me);
    discovery = FakeDiscoveryStore(world);
  });

  SocialService service({String? uid = me}) => SocialService.forTest(
    store: FakeFollowStore(world),
    uid: uid,
    discoveryStore: discovery,
  );

  group('discoverySuggestions', () {
    test('fills each section with reasons and no one twice', () async {
      final s = await service().discoverySuggestions();
      List<String> ids(SuggestionSection x) =>
          s[x].map((a) => a.athlete.id).toList();

      expect(ids(SuggestionSection.followBack), ['fan']);
      expect(ids(SuggestionSection.mutual), ['ravi']);
      expect(
        s[SuggestionSection.mutual].single.reason,
        anyOf(
          'Followed by Mira + 1 other you follow',
          'Followed by Kavi + 1 other you follow',
        ),
      );
      expect(ids(SuggestionSection.nearby), ['local']);
      // Active: everyone left, never me / people I follow / earlier rows.
      expect(ids(SuggestionSection.active), ['busy']);
      expect(s[SuggestionSection.active].single.reason, '80 runs');
      expect(s.failed, isEmpty);
    });

    test('recent keeps its order and may include people you follow', () async {
      final s = await service().discoverySuggestions(
        recentIds: ['kavi', me, 'busy'],
      );
      expect(s[SuggestionSection.recent].map((a) => a.athlete.id), [
        'kavi',
        'busy',
      ]);
      expect(
        s[SuggestionSection.active].map((a) => a.athlete.id),
        isNot(contains('busy')),
      );
    });

    test('one failing section comes back empty and is reported', () async {
      discovery.failMutual = true;
      final s = await service().discoverySuggestions();
      expect(s.failed, {SuggestionSection.mutual});
      expect(s[SuggestionSection.mutual], isEmpty);
      // Ravi isn't lost: he still shows as an active runner.
      expect(
        s[SuggestionSection.active].map((a) => a.athlete.id),
        contains('ravi'),
      );
    });

    test('the follow list failing is a whole failure', () async {
      discovery.failSuggest = true;
      expect(
        service().discoverySuggestions(),
        throwsA(isA<SocialLoadException>()),
      );
    });

    test('signed out: only active runners', () async {
      final s = await service(uid: null).discoverySuggestions();
      expect(s[SuggestionSection.followBack], isEmpty);
      expect(s[SuggestionSection.mutual], isEmpty);
      expect(s[SuggestionSection.nearby], isEmpty);
      expect(s[SuggestionSection.active], isNotEmpty);
    });
  });

  test('mutualReason wording', () {
    expect(
      SocialService.mutualReason(viaName: 'Mira', count: 1),
      'Followed by Mira',
    );
    expect(
      SocialService.mutualReason(viaName: 'Mira', count: 3),
      'Followed by Mira + 2 others you follow',
    );
    expect(
      SocialService.mutualReason(count: 2),
      'Followed by 2 people you follow',
    );
  });

  test('rankSearchResults: prefix, then word start, connected, A–Z', () {
    const shari = AthleteProfile(id: '1', displayName: 'Shari');
    const hari = AthleteProfile(id: '2', displayName: 'Hari');
    const anu = AthleteProfile(id: '3', displayName: 'Anu Harish');
    const harsha = AthleteProfile(id: '4', displayName: 'Harsha');
    final ranked = rankSearchResults(
      'har',
      [shari, anu, hari, harsha],
      connected: {'4'},
    );
    expect(ranked.map((a) => a.name), [
      'Harsha', // starts with "har" and connected
      'Hari',
      'Anu Harish', // a word starts with it
      'Shari',
    ]);
  });

  test('RecentAthletes: newest first, capped, remove, clear', () async {
    for (var i = 0; i < 10; i++) {
      await RecentAthletes.add('u', 'p$i');
    }
    await RecentAthletes.add('u', 'p5'); // moves to the front
    final list = await RecentAthletes.load('u');
    expect(list.first, 'p5');
    expect(list, hasLength(RecentAthletes.max));
    expect(await RecentAthletes.remove('u', 'p5'), isNot(contains('p5')));
    expect(await RecentAthletes.load('other'), isEmpty);
    await RecentAthletes.clear('u');
    expect(await RecentAthletes.load('u'), isEmpty);
  });

  group('screen', () {
    Widget screen() => MaterialApp(
      theme: ThemeData(extensions: const [AppColors.dark]),
      home: AthleteDiscoveryScreen(service: service()),
    );

    testWidgets('section headers, reasons and Follow back', (t) async {
      await t.pumpWidget(screen());
      await t.pumpAndSettle();
      expect(find.text('FOLLOW BACK'), findsOneWidget);
      expect(find.text('PEOPLE YOU MAY KNOW'), findsOneWidget);
      expect(find.text('NEAR YOU'), findsOneWidget);
      expect(find.text('ACTIVE RUNNERS'), findsOneWidget);
      expect(find.text('RECENT'), findsNothing);
      expect(find.textContaining('you follow'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('follow-fan')),
          matching: find.text('Follow back'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a failing section shows a Try again line', (t) async {
      discovery.failNearby = true;
      await t.pumpWidget(screen());
      await t.pumpAndSettle();
      expect(
        find.byKey(const Key('suggestions-partial-failure')),
        findsOneWidget,
      );
      expect(find.text('NEAR YOU'), findsNothing);
      discovery.failNearby = false;
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.text('NEAR YOU'), findsOneWidget);
    });

    testWidgets('search: match in bold; opening a result adds it to RECENT, '
        '✕ removes it, Clear empties it', (t) async {
      await t.pumpWidget(screen());
      await t.pumpAndSettle();

      await t.enterText(find.byType(TextField), 'bal');
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();

      final rich = t.widget<Text>(find.text('Bala'));
      final spans = (rich.textSpan! as TextSpan).children!.cast<TextSpan>();
      expect(spans.first.text, 'Bal');
      expect(spans.first.style!.fontWeight, FontWeight.w800);

      await t.tap(find.text('Bala'));
      await t.pump();
      expect(await RecentAthletes.load(me), ['busy']);
      // Back from the profile, clear the search box.
      Navigator.of(t.element(find.byType(AthleteDiscoveryScreen))).pop();
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Clear'));
      await t.pumpAndSettle();

      expect(find.text('RECENT'), findsOneWidget);
      expect(find.byKey(const ValueKey('dismiss-busy')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('dismiss-busy')));
      await t.pumpAndSettle();
      expect(find.text('RECENT'), findsNothing);
      expect(await RecentAthletes.load(me), isEmpty);

      await RecentAthletes.add(me, 'mira');
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(screen());
      await t.pumpAndSettle();
      expect(find.text('RECENT'), findsOneWidget);
      await t.tap(find.byKey(const Key('recent-clear')));
      await t.pumpAndSettle();
      expect(find.text('RECENT'), findsNothing);
      expect(await RecentAthletes.load(me), isEmpty);
    });
  });
}
