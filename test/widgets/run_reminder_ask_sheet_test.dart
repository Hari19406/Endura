import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/run_reminder_service.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/widgets/run_reminder_ask_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_reminder_notifier.dart';

void main() {
  late FakeReminderNotifier phone;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    phone = FakeReminderNotifier();
    RunReminderService.instance = RunReminderService(notifier: phone);
  });

  Future<void> open(WidgetTester tester, {double textScale = 1}) async {
    tester.view.physicalSize = const Size(390, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => askForRunReminders(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<bool?> flag(String key) async =>
      (await SharedPreferences.getInstance()).getBool(key);

  testWidgets('yes turns reminders on and remembers the ask', (tester) async {
    await open(tester);
    expect(find.text('Want a nudge on run days?'), findsOneWidget);
    expect(find.textContaining('7:00 AM'), findsOneWidget);

    await tester.tap(find.byKey(const Key('reminder-ask-accept')));
    await tester.pumpAndSettle();

    expect(await flag(RunReminderService.enabledKey), isTrue);
    expect(await flag(RunReminderService.askedKey), isTrue);
  });

  testWidgets('not now leaves them off and remembers the ask', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('reminder-ask-decline')));
    await tester.pumpAndSettle();

    expect(await flag(RunReminderService.enabledKey), isNull);
    expect(await flag(RunReminderService.askedKey), isTrue);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a refused permission says how to allow it', (tester) async {
    phone.allow = false;
    await open(tester);
    await tester.tap(find.byKey(const Key('reminder-ask-accept')));
    await tester.pumpAndSettle();

    expect(await flag(RunReminderService.enabledKey), isNull);
    expect(find.text('Open settings'), findsOneWidget);
  });

  testWidgets('fits at double text size', (tester) async {
    await open(tester, textScale: 2);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('reminder-ask-decline')), findsOneWidget);
  });
}
