import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The athlete's temperature unit (°C / °F), set in Settings → Units.
///
/// Separate from the km/miles choice on purpose: plenty of runners use km
/// but think in °F, or the other way round. Weather is always stored in °C;
/// this only changes how it is shown.
class TemperatureUnit {
  static const String prefsKey = 'temperature_unit';

  /// Live value: true = °F. Seeded by [init] at startup, updated by [set].
  static final ValueNotifier<bool> useFahrenheitNotifier = ValueNotifier<bool>(
    false,
  );

  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    useFahrenheitNotifier.value = prefs.getString(prefsKey) == 'f';
  }

  static Future<void> set({required bool fahrenheit}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, fahrenheit ? 'f' : 'c');
    useFahrenheitNotifier.value = fahrenheit;
  }

  static double cToF(double c) => c * 9 / 5 + 32;

  /// Whole degrees in the chosen unit, no symbol ("21" / "70").
  static int degrees(double tempC, {bool? fahrenheit}) {
    final f = fahrenheit ?? useFahrenheitNotifier.value;
    return (f ? cToF(tempC) : tempC).round();
  }

  /// "21°C" / "70°F".
  static String format(double tempC, {bool? fahrenheit}) {
    final f = fahrenheit ?? useFahrenheitNotifier.value;
    return '${degrees(tempC, fahrenheit: f)}°${f ? 'F' : 'C'}';
  }
}
