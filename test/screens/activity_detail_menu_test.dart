/// Activity detail audit fixes: ⋯ menu (Delete for own runs, View profile +
/// Report for others'), Feed's heart, no-route message, section headings.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:run_app/models/activity_telemetry.dart';
import 'package:run_app/screens/activity_detail_screen.dart';
import 'package:run_app/services/user_name_service.dart';
import 'package:run_app/theme/app_colors.dart';

ActivityDetail _activity({
  String? athleteId,
  bool cloud = true,
  String runnerName = 'Priya',
}) => ActivityDetail(
  runId: 5,
  runIdIsCloud: cloud,
  athleteId: athleteId,
  runnerName: runnerName,
  timestamp: DateTime(2026, 9, 12, 7),
  source: 'Endura Tracker',
  location: 'Pune',
  title: 'Tempo Run',
  distanceKm: 9.5,
  avgPace: '4:55',
  movingTime: const Duration(minutes: 46, seconds: 30),
  workoutType: 'tempo',
  routePoints: const [],
  splits: const [],
  telemetrySeries: const [],
  hrZones: const [],
);

Widget _host(ActivityDetail a, {Future<void> Function()? onDelete}) =>
    MaterialApp(
      theme: ThemeData.dark().copyWith(extensions: [AppColors.dark]),
      home: ActivityDetailScreen(activity: a, onDelete: onDelete),
    );

void main() {
  testWidgets("someone else's run: ⋯ has View profile + Report, no Delete", (
    tester,
  ) async {
    await tester.pumpWidget(_host(_activity(athleteId: 'someone-else')));
    await tester.tap(find.byKey(const Key('activity-more-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('activity-menu-profile')), findsOneWidget);
    expect(find.byKey(const Key('activity-menu-report')), findsOneWidget);
    expect(find.byKey(const Key('activity-menu-delete')), findsNothing);

    await tester.tap(find.byKey(const Key('activity-menu-report')));
    await tester.pumpAndSettle();
    expect(find.text('Report activity'), findsOneWidget);
    expect(find.byKey(const Key('detail-report-reason-spam')), findsOneWidget);
  });

  testWidgets("someone else's name opens their profile target", (tester) async {
    await tester.pumpWidget(_host(_activity(athleteId: 'someone-else')));
    expect(find.byKey(const Key('activity-open-profile')), findsOneWidget);
  });

  testWidgets('own run: Delete lives in ⋯ and still asks first', (
    tester,
  ) async {
    var deleted = 0;
    await tester.pumpWidget(
      _host(_activity(cloud: false), onDelete: () async => deleted++),
    );
    expect(find.byTooltip('Delete workout'), findsNothing);
    expect(find.byKey(const Key('activity-open-profile')), findsNothing);

    await tester.tap(find.byKey(const Key('activity-more-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('activity-menu-report')), findsNothing);
    await tester.tap(find.byKey(const Key('activity-menu-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Delete workout?'), findsOneWidget);
    expect(deleted, 0);
  });

  testWidgets('a failed delete says so and stays on the screen', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        _activity(cloud: false),
        onDelete: () async => throw Exception('db locked'),
      ),
    );
    await tester.tap(find.byKey(const Key('activity-more-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('activity-menu-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't delete this run. Try again."), findsOneWidget);
    expect(find.byType(ActivityDetailScreen), findsOneWidget);
  });

  testWidgets('reaction uses the heart; no-route runs say so; sections', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_activity()));
    expect(find.byIcon(PhosphorIconsRegular.heart), findsOneWidget);
    expect(find.byIcon(PhosphorIconsRegular.fire), findsNothing);
    expect(find.text('No GPS route for this run'), findsOneWidget);
    expect(find.text('OVERVIEW'), findsOneWidget);
  });

  testWidgets('own run opened with a "You" placeholder shows your name', (
    tester,
  ) async {
    UserNameService.nameNotifier.value = 'Asha';
    addTearDown(() => UserNameService.nameNotifier.value = '');
    await tester.pumpWidget(_host(_activity(cloud: false, runnerName: 'You')));
    await tester.pump();
    expect(find.text('Asha'), findsOneWidget);
    expect(find.text('You'), findsNothing);
  });
}
