/// You screen audit fixes: real buttons in the profile header and shoe
/// locker, and the heatmap's "Open run".
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/models/shoe.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/activity_heatmap.dart';
import 'package:run_app/widgets/athlete_profile_header.dart';
import 'package:run_app/widgets/shoe_locker_view.dart';
import 'package:run_app/widgets/stats/consistency_card.dart';

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(
    brightness: Brightness.dark,
    extensions: const [AppColors.dark],
  ),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

Widget _heatmap(List<HeatmapRun> runs, ValueChanged<HeatmapRun> onOpen) =>
    _host(
      ConsistencyCard(
        data: ActivityHeatmapData.build(
          runs: runs,
          now: DateTime(2026, 11, 4, 12),
          weeklyTarget: 4,
        ),
        useMiles: false,
        onOpenRun: onOpen,
      ),
    );

void main() {
  testWidgets('profile header: Followers is a 48px button with a spoken '
      'count; Edit Profile is a button', (t) async {
    var followers = 0;
    await t.pumpWidget(
      _host(
        AthleteProfileHeader(
          profile: const AthleteProfile(id: 'u1', displayName: 'Mo'),
          counts: const SocialCounts(followers: 12, following: 3),
          isSelf: true,
          onEditProfile: () {},
          onTapFollowers: () => followers++,
          onTapFollowing: () {},
        ),
      ),
    );
    final cell = find.byKey(const Key('profile-stat-followers'));
    expect(t.getSize(cell).height, greaterThanOrEqualTo(48));
    expect(find.bySemanticsLabel('Followers, 12'), findsOneWidget);
    await t.tap(cell);
    expect(followers, 1);
    expect(
      t.getSize(find.byKey(const Key('profile-edit-button'))).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('shoe locker: Add a shoe is a 48px button', (t) async {
    var added = 0;
    await t.pumpWidget(
      _host(
        ShoeLockerView(
          shoes: const <Shoe>[],
          runStats: const {},
          editable: true,
          onAdd: () async => added++,
          onEdit: (_) async {},
        ),
      ),
    );
    final add = find.byKey(const Key('shoe-add-button'));
    expect(t.getSize(add).height, greaterThanOrEqualTo(48));
    await t.tap(add);
    expect(added, 1);
  });

  testWidgets('heatmap: a day with one run offers Open run', (t) async {
    HeatmapRun? opened;
    await t.pumpWidget(
      _heatmap([
        HeatmapRun(date: DateTime(2026, 11, 3, 7), km: 6, runId: 42),
      ], (r) => opened = r),
    );
    final open = find.byKey(const Key('consistency-open-run'));
    expect(open, findsOneWidget);
    await t.ensureVisible(open);
    await t.tap(open);
    expect(opened?.runId, 42);
  });

  testWidgets('heatmap: two runs on a day → pick one from a list', (t) async {
    HeatmapRun? opened;
    await t.pumpWidget(
      _heatmap([
        HeatmapRun(date: DateTime(2026, 11, 3, 7), km: 6, runId: 1),
        HeatmapRun(date: DateTime(2026, 11, 3, 18), km: 4, runId: 2),
      ], (r) => opened = r),
    );
    await t.ensureVisible(find.byKey(const Key('consistency-open-run')));
    await t.tap(find.byKey(const Key('consistency-open-run')));
    await t.pumpAndSettle();
    expect(find.text('2 runs this day'), findsOneWidget);
    await t.tap(find.byKey(const Key('consistency-day-run-2')));
    await t.pumpAndSettle();
    expect(opened?.runId, 2);
  });

  testWidgets('heatmap: runs without ids show no Open run', (t) async {
    await t.pumpWidget(
      _heatmap([HeatmapRun(date: DateTime(2026, 11, 3, 7), km: 6)], (_) {}),
    );
    expect(find.byKey(const Key('consistency-open-run')), findsNothing);
  });
}
