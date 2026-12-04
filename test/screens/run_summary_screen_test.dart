import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:run_app/screens/run_screen_summary.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host({required VoidCallback onDone}) {
  return MaterialApp(
    theme: ThemeData.dark().copyWith(extensions: [AppColors.dark]),
    home: RunSummaryScreen(
      distanceKm: 5.2,
      durationSeconds: 1800,
      averagePace: '5:46',
      routePoints: const <LatLng>[],
      runDate: DateTime(2026, 11, 28, 7, 30),
      onDone: onDone,
      onDiscard: () {},
      initialTitle: 'Easy run',
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Done is locked until effort is rated or skipped', (
    tester,
  ) async {
    var done = 0;
    await tester.pumpWidget(_host(onDone: () => done++));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Rate your effort to continue'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('summary-rpe-skip')));
    await tester.tap(find.byKey(const Key('summary-rpe-skip')));
    await tester.pump();
    expect(find.text('Done'), findsOneWidget);
    expect(find.byKey(const Key('summary-rpe-skip')), findsNothing);
  });

  testWidgets('effort options are 48px targets with spoken labels', (
    tester,
  ) async {
    await tester.pumpWidget(_host(onDone: () {}));
    await tester.pump(const Duration(milliseconds: 100));
    final six = find.byKey(const Key('summary-rpe-6'));
    expect(tester.getSize(six), const Size(48, 48));
    expect(
      find.bySemanticsLabel(RegExp(r'^Effort 6, ')),
      findsOneWidget,
    );
  });

  testWidgets('back without a rating asks first; Rate effort stays', (
    tester,
  ) async {
    var done = 0;
    await tester.pumpWidget(_host(onDone: () => done++));
    await tester.pump(const Duration(milliseconds: 100));

    // System back (Android back button / iOS swipe).
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Leave without rating?'), findsOneWidget);

    await tester.tap(find.byKey(const Key('summary-back-rate')));
    await tester.pumpAndSettle();
    expect(find.text('Leave without rating?'), findsNothing);
    expect(done, 0);
    expect(find.byType(RunSummaryScreen), findsOneWidget);
  });
}
