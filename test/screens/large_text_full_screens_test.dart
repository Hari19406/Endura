/// Whole screens at twice the system text size on a small phone: nothing may
/// overflow and the page must still reach everything (the page scrolls).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/onboarding/onboarding_pages.dart';
import 'package:run_app/screens/notifications_screen.dart';
import 'package:run_app/theme/app_colors.dart';

Widget _app(Widget home) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  builder: (c, w) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(2)),
    child: w!,
  ),
  home: home,
);

void _phone(WidgetTester t) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(320, 640);
  addTearDown(t.view.reset);
}

void main() {
  testWidgets('goal page at 2x: the whole page scrolls, no overflow', (
    t,
  ) async {
    _phone(t);
    await t.pumpWidget(
      _app(
        Scaffold(
          body: OPageGoal(
            selected: null,
            onOpenRaceFunnel: () {},
            onSelectFirstTimer: (_) {},
            onSelectGeneralFitness: () {},
          ),
        ),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
    // The last option is reachable by scrolling.
    await t.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -3000),
    );
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('notifications follow request at 2x: buttons stay reachable', (
    t,
  ) async {
    _phone(t);
    await t.pumpWidget(
      _app(
        NotificationsScreen(
          requestsLoader: () async => [
            const AthleteProfile(
              id: 'a',
              displayName: 'Arunachalam Venkatesan',
            ),
          ],
          activityLoader: () async => const [],
          lastSeenLoader: () async => null,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('confirm-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('decline-a')), findsOneWidget);
  });

  testWidgets('notifications empty state at 2x fits', (t) async {
    _phone(t);
    await t.pumpWidget(
      _app(
        NotificationsScreen(
          requestsLoader: () async => const [],
          activityLoader: () async => const [],
          lastSeenLoader: () async => null,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
