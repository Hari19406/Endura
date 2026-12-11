import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/race_time_sheet.dart';
import 'package:run_app/widgets/top_notice.dart';

Widget _app(Widget home) => MaterialApp(
  theme: AppTheme.dark,
  builder: (c, w) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(2)),
    child: w!,
  ),
  home: home,
);

void main() {
  for (final editing in [false, true]) {
    testWidgets('2x text on 320dp: race time sheet (editing=$editing) fits', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      const c = Color(0xFF222222);
      await t.pumpWidget(
        _app(
          Scaffold(
            body: RaceTimeSheet(
              style: const RaceTimeSheetStyle(
                accent: Colors.teal,
                onAccent: Colors.black,
                surface: c,
                border: Colors.grey,
                textPrimary: Colors.white,
                textSecondary: Colors.white70,
                muted: Colors.white38,
              ),
              distances: const ['5k', '10k', 'half'],
              takenDistances: const {},
              initialDistance: '5k',
              initialSecondsFor: (_) => 1500,
              editing: editing,
            ),
          ),
        ),
      );
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('2x text on 320dp: top notice with detail fits', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    late BuildContext ctx;
    await t.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    showTopNotice(
      ctx,
      title: 'Paces updated from your 10K time',
      detail: 'Your plan now uses the new paces for every workout.',
    );
    await t.pump(const Duration(milliseconds: 500));
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 5));
  });
}
