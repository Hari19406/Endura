import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/home_screen.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/temperature_unit.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _easy = WorkoutDisplayModel(
  category: WorkoutCategory.easy,
  title: 'Easy run',
  coachingReason: '',
  steps: ['10 min easy'],
  distance: '6 km',
);

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData.dark().copyWith(extensions: [AppColors.dark]),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  group('WorkoutCard', () {
    testWidgets('button is a 44px gradient pill', (tester) async {
      await tester.pumpWidget(_host(WorkoutCard(workout: _easy, onTap: () {})));
      final pill = find.byKey(const Key('home-view-workout'));
      expect(pill, findsOneWidget);
      expect(tester.getSize(pill).height, 44);
    });

    testWidgets('tapping the card body opens the workout', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _host(WorkoutCard(workout: _easy, onTap: () => taps++)),
      );
      await tester.tap(find.text('Easy run'));
      expect(taps, 1);
    });

    testWidgets('fallback label replaces View Workout', (tester) async {
      await tester.pumpWidget(
        _host(
          WorkoutCard(workout: _easy, onTap: () {}, actionLabel: 'Open plan'),
        ),
      );
      expect(find.text('Open plan'), findsOneWidget);
      expect(find.text('View Workout'), findsNothing);
    });

    testWidgets('locked card shows a full-width Unlock pill', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _host(WorkoutCard(workout: _easy, locked: true, onTap: () => taps++)),
      );
      final unlock = find.byKey(const Key('home-unlock-workout'));
      expect(tester.getSize(unlock).height, 52);
      await tester.tap(unlock);
      expect(taps, 1);
    });
  });

  group('TemperatureUnit', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('formats in the chosen unit', () {
      expect(TemperatureUnit.format(21, fahrenheit: false), '21°C');
      expect(TemperatureUnit.format(21, fahrenheit: true), '70°F');
      expect(TemperatureUnit.degrees(-5, fahrenheit: true), 23);
    });

    test('set persists and init restores it', () async {
      await TemperatureUnit.set(fahrenheit: true);
      TemperatureUnit.useFahrenheitNotifier.value = false;
      await TemperatureUnit.init();
      expect(TemperatureUnit.useFahrenheitNotifier.value, isTrue);
      await TemperatureUnit.set(fahrenheit: false);
    });
  });
}
