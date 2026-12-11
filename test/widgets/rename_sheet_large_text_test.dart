import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/rename_run_sheet.dart';

void main() {
  testWidgets(
    'rename sheet at 2x text on a 320x568 phone: no overflow, Save is 48px',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          builder: (c, w) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(2)),
            child: w!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showRenameRunSheet(
                  context,
                  runId: 1,
                  currentTitle: 'Morning run',
                  surface: 'test',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(
        t.getSize(find.byKey(const Key('rename-save'))).height,
        greaterThanOrEqualTo(48),
      );
    },
  );
}
