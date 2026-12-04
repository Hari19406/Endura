import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/onboarding/onboarding_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const link = Key('onboarding-referral-link');

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(WidgetTester tester, {required bool shortened}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(shortenedMode: shortened, onComplete: () {}),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('a first run shows the link on the opening page', (tester) async {
    await pump(tester, shortened: false);
    expect(find.byKey(link), findsOneWidget);
  });

  testWidgets('a re-plan does not', (tester) async {
    await pump(tester, shortened: true);
    expect(find.byKey(link), findsNothing);
  });
}
