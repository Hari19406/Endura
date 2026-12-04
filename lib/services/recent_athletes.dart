// Runners you recently opened from search, kept on this phone (per signed-in
// account) for the RECENT section of the discovery screen. Ids only; the
// screen reads their current name and photo each time.

import 'package:shared_preferences/shared_preferences.dart';

class RecentAthletes {
  RecentAthletes._();

  /// Most people remembered.
  static const int max = 8;

  static String _key(String? uid) => 'recent_athletes_${uid ?? 'signed_out'}';

  /// Most recent first.
  static Future<List<String>> load(String? uid) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_key(uid)) ?? const [];
  }

  /// Moves [athleteId] to the front, dropping the oldest past [max].
  static Future<List<String>> add(String? uid, String athleteId) async {
    final list = [
      athleteId,
      ...(await load(uid)).where((id) => id != athleteId),
    ].take(max).toList();
    await _save(uid, list);
    return list;
  }

  static Future<List<String>> remove(String? uid, String athleteId) async {
    final list = (await load(uid)).where((id) => id != athleteId).toList();
    await _save(uid, list);
    return list;
  }

  static Future<void> clear(String? uid) => _save(uid, const []);

  static Future<void> _save(String? uid, List<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key(uid), ids);
  }
}
