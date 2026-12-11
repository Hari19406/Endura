// Audit 27: screens that had never been audited.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/device_pairing_screen.dart';
import 'package:run_app/screens/race_history_screen.dart';
import 'package:run_app/screens/reset_password_screen.dart';
import 'package:run_app/theme/app_theme.dart';

Widget _app(Widget child) => MaterialApp(theme: AppTheme.dark, home: child);

void main() {
  test('reset errors: expired link and unknown errors are in plain words', () {
    expect(
      resetPasswordError('Auth session missing!'),
      contains('expired or was already used'),
    );
    expect(
      resetPasswordError('same_password: different from the old password'),
      contains('not used before'),
    );
  });

  testWidgets('reset password: eye buttons are named and fields validate', (
    t,
  ) async {
    await t.pumpWidget(_app(const ResetPasswordScreen()));
    expect(find.byTooltip('Back'), findsOneWidget);
    expect(find.byTooltip('Show password'), findsNWidgets(2));

    await t.enterText(find.byKey(const Key('reset-password')), 'longenough1');
    await t.enterText(find.byKey(const Key('reset-confirm')), 'different');
    await t.tap(find.byKey(const Key('reset-submit')));
    await t.pump();
    expect(find.text('Passwords do not match'), findsOneWidget);

    await t.tap(find.byKey(const Key('reset-toggle-password')));
    await t.pump();
    expect(find.byTooltip('Hide password'), findsOneWidget);
  });

  testWidgets('race history: failed load shows error + retry, not empty', (
    t,
  ) async {
    var calls = 0;
    await t.pumpWidget(
      _app(
        RaceHistoryScreen(
          loadRaces: () async {
            calls++;
            if (calls == 1) throw Exception('db');
            return [];
          },
        ),
      ),
    );
    await t.pump();
    expect(find.byKey(const Key('race-history-error')), findsOneWidget);
    await t.tap(find.byKey(const Key('race-history-retry')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('race-history-error')), findsNothing);
    expect(calls, 2);
  });

  test('pairing: signal strength in words', () {
    expect(pairingSignalLabel(-50), 'Strong signal');
    expect(pairingSignalLabel(-70), 'Good signal');
    expect(pairingSignalLabel(-90), contains('Weak'));
  });
}
