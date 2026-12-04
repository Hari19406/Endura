import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/screen_awake.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late List<bool> calls;

  setUp(() {
    calls = [];
    ScreenAwake.toggle = (enable) async => calls.add(enable);
  });

  test('holds the screen on by default (no saved choice)', () async {
    SharedPreferences.setMockInitialValues({});
    await ScreenAwake.holdForRun();
    expect(calls, [true]);
  });

  test('does nothing when the runner turned it off in Settings', () async {
    SharedPreferences.setMockInitialValues({ScreenAwake.prefKey: false});
    await ScreenAwake.holdForRun();
    expect(calls, isEmpty);
  });

  test('release always lets the screen sleep', () async {
    SharedPreferences.setMockInitialValues({ScreenAwake.prefKey: false});
    await ScreenAwake.release();
    expect(calls, [false]);
  });

  test('a refused wakelock never throws', () async {
    SharedPreferences.setMockInitialValues({});
    ScreenAwake.toggle = (_) async => throw Exception('refused');
    await ScreenAwake.holdForRun();
    await ScreenAwake.release();
  });
}
