// lib/services/crash_breadcrumbs.dart
//
// Breadcrumbs for Crashlytics: short "what the user just did" lines that ride
// along with the next crash or recorded error. Keep messages free of personal
// data — event / screen names only.

import 'package:firebase_crashlytics/firebase_crashlytics.dart';

class CrashBreadcrumbs {
  CrashBreadcrumbs._();

  /// Never throws: breadcrumbs are best-effort and must not break a user flow
  /// (Firebase is also not initialised in widget tests).
  static void log(String message) {
    try {
      FirebaseCrashlytics.instance.log(message).catchError((Object _) {});
    } catch (_) {}
  }
}
