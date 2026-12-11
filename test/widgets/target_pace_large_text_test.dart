import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/coach_message_builder.dart' as message;
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/target_pace_indicator.dart';

void main() {
  for (final free in [false, true]) {
    testWidgets(
      '2x text on 320dp: ${free ? 'free run badge' : 'target pace'} fits',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(320, 400);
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
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: TargetPaceIndicator(
                  currentPaceSecondsPerKm: 330,
                  targetRange: free
                      ? null
                      : const message.PaceRange(
                          minSecondsPerKm: 300,
                          maxSecondsPerKm: 320,
                        ),
                ),
              ),
            ),
          ),
        );
        expect(t.takeException(), isNull);
      },
    );
  }
}
