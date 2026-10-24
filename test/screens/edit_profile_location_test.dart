/// Edit Profile location: the country picker normalises the stored name, and
/// the "Use my location" button is offered (never auto-run on open).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/data/countries.dart';
import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/screens/edit_athlete_profile_screen.dart';
import 'package:run_app/theme/app_colors.dart';

Widget _host(AthleteProfile p) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  home: EditAthleteProfileScreen(profile: p),
);

void main() {
  group('findCountry', () {
    test('matches name, code and aliases, ignoring case', () {
      expect(findCountry('india')?.code, 'IN');
      expect(findCountry(' IN ')?.name, 'India');
      expect(findCountry('USA')?.name, 'United States');
      expect(findCountry('Atlantis'), isNull);
      expect(findCountry(''), isNull);
    });

    test('flag is built from the code', () {
      expect(findCountry('IN')!.flag, '🇮🇳');
    });
  });

  testWidgets('shows the location button and picks a country from the list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _host(
        const AthleteProfile(id: 'me', displayName: 'Hari', country: 'india'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('use-my-location')), findsOneWidget);
    expect(find.text('Use my location'), findsOneWidget);
    // Free-text "india" is shown normalised, with its flag.
    expect(find.text('India'), findsOneWidget);

    await tester.tap(find.byKey(const Key('country-field')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('country-search')), 'japa');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Japan'));
    await tester.pumpAndSettle();

    expect(find.text('Japan'), findsOneWidget);
    expect(find.text('India'), findsNothing);
  });
}
