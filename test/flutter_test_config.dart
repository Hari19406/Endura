import 'dart:async';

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
    setUp(
      () => binding.platformDispatcher.textScaleFactorTestValue = _textScale,
    );
  }
  await testMain();
}
