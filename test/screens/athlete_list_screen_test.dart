/// Followers / Following list states: a genuinely empty list shows the empty
/// state, a failed load shows an error with Retry (never "Nobody here yet."),
/// and Retry reloads into the populated list.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/screens/athlete_list_screen.dart';
import 'package:run_app/services/social_service.dart';
import 'package:run_app/theme/app_colors.dart';

Widget _screen(
  Future<List<AthleteProfile>> Function() loader, {
  AthleteListMode mode = AthleteListMode.followers,
}) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  home: AthleteListScreen(userId: 'me', mode: mode, peopleLoader: loader),
);

void main() {
  testWidgets('genuinely empty → "Nobody here yet."', (t) async {
    await t.pumpWidget(_screen(() async => []));
    await t.pumpAndSettle();

    expect(find.text('Nobody here yet.'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('load failure → error state with Retry, not the empty state', (
    t,
  ) async {
    await t.pumpWidget(
      _screen(() async => throw const SocialLoadException('404')),
    );
    await t.pumpAndSettle();

    expect(find.text("Couldn't load followers."), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Nobody here yet.'), findsNothing);
  });

  testWidgets('Retry reloads and shows the athletes', (t) async {
    var calls = 0;
    await t.pumpWidget(
      _screen(() async {
        calls++;
        if (calls == 1) throw const SocialLoadException('offline');
        return const [
          AthleteProfile(id: 'b', displayName: 'Bee'),
          AthleteProfile(id: 'c', displayName: 'Cee'),
        ];
      }, mode: AthleteListMode.following),
    );
    await t.pumpAndSettle();
    expect(find.text("Couldn't load following."), findsOneWidget);

    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();

    expect(calls, 2);
    expect(find.text('Bee'), findsOneWidget);
    expect(find.text('Cee'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });
}
