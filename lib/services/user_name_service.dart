import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Single source for the athlete's first name (Home greeting, paywall,
/// onboarding welcome). Order: profile display name → profile first name →
/// auth metadata name → email prefix. Empty when none is known.
///
/// [nameNotifier] holds the last resolved value so screens update the moment
/// [refresh] runs (e.g. after Edit Profile saves).
class UserNameService {
  UserNameService._();

  static const String fallback = 'Runner';

  static final ValueNotifier<String> nameNotifier = ValueNotifier<String>('');

  /// Name to show in copy such as "Welcome, X." — never empty.
  static String get displayOrFallback =>
      nameNotifier.value.isNotEmpty ? nameNotifier.value : fallback;

  static String _firstWord(String s) {
    final t = s.trim();
    return t.isEmpty ? '' : t.split(RegExp(r'\s+')).first;
  }

  /// Re-resolves the name and publishes it. Safe offline: falls back to auth
  /// metadata / email, and never clears a known name on failure.
  static Future<String> refresh() async {
    String name = '';
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user != null) {
        try {
          final row = await client
              .from('profiles')
              .select('display_name, first_name')
              .eq('id', user.id)
              .maybeSingle();
          name = _firstWord((row?['display_name'] as String?) ?? '');
          if (name.isEmpty) {
            name = _firstWord((row?['first_name'] as String?) ?? '');
          }
        } catch (e) {
          debugPrint('[UserName] profile read failed: $e');
        }
        if (name.isEmpty) {
          final meta = user.userMetadata;
          name = _firstWord(
            (meta?['name'] as String?) ??
                (meta?['full_name'] as String?) ??
                '',
          );
        }
        if (name.isEmpty) {
          name = _firstWord(user.email?.split('@').first ?? '');
        }
      }
    } catch (e) {
      debugPrint('[UserName] refresh error: $e');
    }
    if (name.isNotEmpty) nameNotifier.value = name;
    return nameNotifier.value;
  }

  /// Publishes a name the app already knows (e.g. just saved in Edit Profile)
  /// without a round trip.
  static void set(String? name) {
    final n = _firstWord(name ?? '');
    if (n.isNotEmpty) nameNotifier.value = n;
  }
}
