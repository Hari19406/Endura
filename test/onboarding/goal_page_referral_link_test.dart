import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';

Widget _host({VoidCallback? onHaveReferralCode}) => MaterialApp(
  home: Scaffold(
    body: OPageGoal(
      selected: null,
      onOpenRaceFunnel: () {},
      onSelectFirstTimer: (_) {},
      onSelectGeneralFitness: () {},
      onHaveReferralCode: onHaveReferralCode,
    ),
  ),
);

Widget _welcomeHost({VoidCallback? onHaveReferralCode}) => MaterialApp(
  home: Scaffold(
    body: OPageWelcome(
      firstName: 'Sam',
      goal: '5k',
      vdot: 40,
      planWeeks: 8,
      experienceLevel: 'intermediate',
      currentTimeSec: 1500,
      paceDistanceKm: 5,
      runsPerWeek: 4,
      baselineWeeklyKm: 20,
      raceDate: null,
      onContinue: () {},
      onHaveReferralCode: onHaveReferralCode,
    ),
  ),
);

void main() {
  const link = Key('onboarding-referral-link');
  const welcomeLink = Key('welcome-referral-link');

  testWidgets('the Welcome page offers code entry before the app opens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    var opened = false;
    await tester.pumpWidget(
      _welcomeHost(onHaveReferralCode: () => opened = true),
    );
    await tester.pump(const Duration(seconds: 1));

    expect(find.byKey(welcomeLink), findsOneWidget);
    await tester.tap(find.byKey(welcomeLink));
    expect(opened, isTrue);
  });

  testWidgets('the Welcome page hides it on re-plans and applied codes', (
    tester,
  ) async {
    await tester.pumpWidget(_welcomeHost());
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(welcomeLink), findsNothing);
  });

  testWidgets('first run offers code entry, and tapping it opens the sheet', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(_host(onHaveReferralCode: () => opened = true));

    expect(find.byKey(link), findsOneWidget);
    await tester.tap(find.byKey(link));
    expect(opened, isTrue);
  });

  testWidgets('re-plans and applied codes hide the link', (tester) async {
    await tester.pumpWidget(_host());
    expect(find.byKey(link), findsNothing);
  });

  testWidgets('the link fits beside the setup pill on a small phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host(onHaveReferralCode: () {}));

    expect(find.byKey(link), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
