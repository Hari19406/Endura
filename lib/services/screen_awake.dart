import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// "Keep screen on during runs" (Settings → Training).
///
/// The screen is held awake only while a run is running or paused — never on
/// the ready screen, the summary, or any other tab. Locking the phone or
/// leaving the app lets the OS release it; tracking carries on as before.
class ScreenAwake {
  ScreenAwake._();

  static const String prefKey = 'keep_screen_on';

  /// On by default: a screen that sleeps mid-run hides the runner's pace.
  static const bool defaultOn = true;

  /// Test seam — replaces the platform call.
  @visibleForTesting
  static Future<void> Function(bool enable) toggle = _platformToggle;

  static Future<void> _platformToggle(bool enable) =>
      WakelockPlus.toggle(enable: enable);

  static Future<bool> isPreferred() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(prefKey) ?? defaultOn;
    } catch (_) {
      return defaultOn;
    }
  }

  /// Run started or resumed after a restore: hold the screen on if the
  /// runner wants it.
  static Future<void> holdForRun() async {
    if (!await isPreferred()) return;
    await _set(true);
  }

  /// Run finished, discarded or the screen went away.
  static Future<void> release() => _set(false);

  static Future<void> _set(bool enable) async {
    try {
      await toggle(enable);
    } catch (e) {
      // Never let a refused wakelock affect the run.
      debugPrint('[ScreenAwake] toggle($enable) skipped: $e');
    }
  }
}
