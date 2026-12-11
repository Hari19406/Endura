import 'dart:async';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/services/referral_service.dart';

/// Run the whole suite at a larger system text size to find clipping:
/// `flutter test --dart-define=TEXT_SCALE=2 test/widgets`.
const int _textScalePercent = int.fromEnvironment(
  'TEXT_SCALE',
  defaultValue: 100,
);
final double _textScale = _textScalePercent / 100;

/// Referral entry points are switched off in the app until the database
/// changes are live; tests exercise the feature as if they were on.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  referralsLive = true;
  if (_textScale != 1) {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    setUp(() {
      binding.platformDispatcher.textScaleFactorTestValue = _textScale;
      // A phone-sized screen (360x800), not the 800x600 default, so the probe
      // reports what a real phone would show.
      final view = binding.platformDispatcher.implicitView!;
      view.devicePixelRatio = 1;
      view.physicalSize = const Size(360, 800);
    });
    tearDown(() {
      final view = binding.platformDispatcher.implicitView!;
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });
  }
  await testMain();
}
