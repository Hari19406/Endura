/// Settings audit fixes: About links + real version, km|mi and °C|°F choices
/// announced as selected buttons, unit-aware voice copy, no "Settings saved"
/// toast, Social notifications switch.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:run_app/screens/settings_screen.dart';
import 'package:run_app/services/run_reminder_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/fake_reminder_notifier.dart';

Future<void> _pump(WidgetTester t) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(420, 2600);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        extensions: const [AppColors.dark],
      ),
      home: const SettingsScreen(),
    ),
  );
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    // Dummy, never-contacted project (same as the Home tests).
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Endura',
      packageName: 'com.hari.endura',
      version: '1.0.7',
      buildNumber: '21',
      buildSignature: '',
    );
  });

  testWidgets('About shows legal links and the real version', (t) async {
    await _pump(t);
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Terms of Service'), findsOneWidget);
    expect(find.text('Endura 1.0.7 (21)'), findsOneWidget);
    expect(find.text('Endura v1.1.0'), findsNothing);
  });

  testWidgets('km | mi is a choice; miles updates the voice copy and shows '
      'no "Settings saved" toast', (t) async {
    await _pump(t);
    expect(find.bySemanticsLabel('Distance, Kilometres'), findsOneWidget);
    expect(find.textContaining('every km'), findsOneWidget);

    await t.tap(find.byKey(const Key('settings-distance-unit-1')));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('every mile'), findsOneWidget);
    expect(find.text('Settings saved'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('distance_unit'), 'miles');
  });

  testWidgets('Social notifications switch is there, on by default', (t) async {
    await _pump(t);
    final row = find.byKey(const Key('settings-social-push'));
    expect(row, findsOneWidget);
    final sw = t.widget<Switch>(
      find.descendant(of: row, matching: find.byType(Switch)),
    );
    expect(sw.value, isTrue);
  });

  testWidgets('Run reminders: off by default, on shows the 7 AM time', (
    t,
  ) async {
    RunReminderService.instance = RunReminderService(
      notifier: FakeReminderNotifier(),
    );
    await _pump(t);
    final row = find.byKey(const Key('settings-run-reminders'));
    final toggle = find.descendant(of: row, matching: find.byType(Switch));
    expect(t.widget<Switch>(toggle).value, isFalse);
    expect(find.byKey(const Key('settings-reminder-time')), findsNothing);

    await t.tap(toggle);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.widget<Switch>(toggle).value, isTrue);
    expect(find.text('7:00 AM'), findsOneWidget);
  });

  testWidgets('Run reminders: refused permission stays off and offers '
      'the phone settings', (t) async {
    RunReminderService.instance = RunReminderService(
      notifier: FakeReminderNotifier()..allow = false,
    );
    await _pump(t);
    final row = find.byKey(const Key('settings-run-reminders'));
    final toggle = find.descendant(of: row, matching: find.byType(Switch));
    await t.tap(toggle);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.widget<Switch>(toggle).value, isFalse);
    expect(find.text('Open settings'), findsOneWidget);
  });
}
