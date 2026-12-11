import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/cheer_summary.dart';

void main() {
  testWidgets('2x text: the cheer line wraps to two lines and stays a button', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 600);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (c, w) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(2)),
          child: w!,
        ),
        home: Scaffold(
          body: CheerSummary(
            count: 3,
            viewerCheered: true,
            others: const [
              AthleteProfile(id: 'a', displayName: 'Asha Rao'),
              AthleteProfile(id: 'b', displayName: 'Bo Chen'),
            ],
            onTap: () {},
          ),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    final text = t.widget<Text>(find.byKey(const Key('cheer-summary-text')));
    expect(text.maxLines, 2);
    expect(find.byKey(const Key('cheer-summary')), findsOneWidget);
  });
}
