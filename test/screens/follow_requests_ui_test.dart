/// Instagram-style follow UI: the row button's three states, the lock on
/// private athletes, and the Notifications follow-requests list.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/screens/athlete_list_screen.dart';
import 'package:run_app/screens/notifications_screen.dart';
import 'package:run_app/services/social_service.dart';
import 'package:run_app/theme/app_colors.dart';

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  home: Scaffold(body: child),
);

const _pub = AthleteProfile(id: 'a', displayName: 'Arun');
const _priv = AthleteProfile(id: 'p', displayName: 'Priya', isPublic: false);

void main() {
  testWidgets('row button shows Follow / Requested / Following', (
    tester,
  ) async {
    for (final (state, label) in [
      (FollowState.none, 'Follow'),
      (FollowState.requested, 'Requested'),
      (FollowState.following, 'Following'),
    ]) {
      await tester.pumpWidget(
        _host(
          AthleteRow(athlete: _priv, followState: state, onToggleFollow: () {}),
        ),
      );
      expect(find.text(label), findsOneWidget, reason: '$state');
    }
  });

  testWidgets('private athletes carry a lock, public ones do not', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        Column(
          children: const [
            AthleteRow(athlete: _priv),
            AthleteRow(athlete: _pub),
          ],
        ),
      ),
    );
    expect(find.byKey(const ValueKey('private-p')), findsOneWidget);
    expect(find.byKey(const ValueKey('private-a')), findsNothing);
  });

  testWidgets('own followers list shows Remove instead of Follow', (
    tester,
  ) async {
    var removed = false;
    await tester.pumpWidget(
      _host(AthleteRow(athlete: _pub, onRemove: () => removed = true)),
    );
    await tester.tap(find.text('Remove'));
    expect(removed, isTrue);
  });

  testWidgets('notifications list follow requests with Confirm / Decline', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppColors.dark]),
        home: NotificationsScreen(
          requestsLoader: () async => [_pub],
          activityLoader: () async => const [],
          lastSeenLoader: () async => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('FOLLOW REQUESTS · 1'), findsOneWidget);
    expect(find.text('Arun'), findsOneWidget);
    expect(find.byKey(const ValueKey('confirm-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('decline-a')), findsOneWidget);
  });

  testWidgets('no requests → all caught up', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppColors.dark]),
        home: NotificationsScreen(
          requestsLoader: () async => const [],
          activityLoader: () async => const [],
          lastSeenLoader: () async => null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("You're all caught up"), findsOneWidget);
  });
}
