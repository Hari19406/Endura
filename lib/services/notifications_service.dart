// lib/services/notifications_service.dart
//
// The Notifications screen's activity list and the bell's unread count.
//
// No notifications table: activity is read straight from what the app already
// stores — cheers (activity_reactions) and comments (activity_comments) on
// the signed-in athlete's runs, and accepted follows of them (follows). Their
// RLS already lets a run's owner read these rows. "Unread" = newer than the
// last time the Notifications screen was opened, kept on this phone.

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/athlete_profile.dart';
import 'social_service.dart';

enum ActivityKind { reaction, comment, follow }

class ActivityItem {
  final ActivityKind kind;
  final String actorId;
  final DateTime createdAt;

  /// Cloud `runs.id` for a cheer / comment.
  final int? runId;
  final String? runTitle;
  final String? comment;

  /// Filled in after the profile lookup; null if it isn't visible.
  final AthleteProfile? actor;

  const ActivityItem({
    required this.kind,
    required this.actorId,
    required this.createdAt,
    this.runId,
    this.runTitle,
    this.comment,
    this.actor,
  });

  ActivityItem withActor(AthleteProfile? a) => ActivityItem(
    kind: kind,
    actorId: actorId,
    createdAt: createdAt,
    runId: runId,
    runTitle: runTitle,
    comment: comment,
    actor: a,
  );

  String get actorName => actor?.name ?? 'Someone';

  /// "cheered your run Morning Tempo" / "commented: Nice pace!" / …
  String get text => switch (kind) {
    ActivityKind.reaction =>
      runTitle == null || runTitle!.trim().isEmpty
          ? 'cheered your run'
          : 'cheered your run ${runTitle!.trim()}',
    ActivityKind.comment => 'commented: ${comment ?? ''}',
    ActivityKind.follow => 'started following you',
  };
}

class NotificationsService {
  NotificationsService._();
  static final NotificationsService instance = NotificationsService._();

  static const lastSeenKey = 'notifications_last_seen';

  /// How far back the activity list reaches.
  static const window = Duration(days: 30);

  /// Bumped whenever the screen marks everything seen, so bell badges can
  /// refresh without polling.
  final ValueNotifier<int> seenTick = ValueNotifier<int>(0);

  SupabaseClient get _c => Supabase.instance.client;

  String? get _me {
    try {
      return _c.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  Future<DateTime?> lastSeen() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(lastSeenKey);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> markSeen([DateTime? at]) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      lastSeenKey,
      (at ?? DateTime.now()).toUtc().toIso8601String(),
    );
    seenTick.value++;
  }

  /// Cheers, comments and new followers from the last [window], newest
  /// first, others only (your own cheer on your own run isn't news).
  Future<List<ActivityItem>> recentActivity({int limit = 60}) async {
    final me = _me;
    if (me == null) return const [];
    final since = DateTime.now().subtract(window).toUtc().toIso8601String();

    final results = await Future.wait([
      _c
          .from('activity_reactions')
          .select('run_id, user_id, created_at, runs!inner(user_id, title)')
          .eq('runs.user_id', me)
          .neq('user_id', me)
          .gte('created_at', since)
          .order('created_at', ascending: false)
          .limit(limit),
      _c
          .from('activity_comments')
          .select(
            'run_id, user_id, comment, created_at, runs!inner(user_id, title)',
          )
          .eq('runs.user_id', me)
          .neq('user_id', me)
          .gte('created_at', since)
          .order('created_at', ascending: false)
          .limit(limit),
      _c
          .from('follows')
          .select('follower_id, created_at')
          .eq('following_id', me)
          .eq('status', 'accepted')
          .gte('created_at', since)
          .order('created_at', ascending: false)
          .limit(limit),
    ]);

    String? titleOf(Map<String, dynamic> r) {
      final run = r['runs'];
      return run is Map ? run['title'] as String? : null;
    }

    final items = <ActivityItem>[
      for (final r in (results[0] as List).cast<Map<String, dynamic>>())
        ActivityItem(
          kind: ActivityKind.reaction,
          actorId: r['user_id'] as String,
          createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
          runId: (r['run_id'] as num).toInt(),
          runTitle: titleOf(r),
        ),
      for (final r in (results[1] as List).cast<Map<String, dynamic>>())
        ActivityItem(
          kind: ActivityKind.comment,
          actorId: r['user_id'] as String,
          createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
          runId: (r['run_id'] as num).toInt(),
          runTitle: titleOf(r),
          comment: r['comment'] as String?,
        ),
      for (final r in (results[2] as List).cast<Map<String, dynamic>>())
        ActivityItem(
          kind: ActivityKind.follow,
          actorId: r['follower_id'] as String,
          createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
        ),
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final trimmed = items.take(limit).toList();
    final profiles = await SocialService.instance.profilesFor(
      trimmed.map((i) => i.actorId).toSet().toList(),
    );
    return [for (final i in trimmed) i.withActor(profiles[i.actorId])];
  }

  /// Bell badge: pending follow requests + activity newer than last seen.
  /// Best-effort — any failure reads as 0 (no dot), never an error.
  Future<int> unreadCount() async {
    if (_me == null) return 0;
    var count = 0;
    try {
      count += (await SocialService.instance.followRequests()).length;
    } catch (_) {}
    try {
      final seen = await lastSeen();
      final items = await recentActivity(limit: 30);
      count += items
          .where((i) => seen == null || i.createdAt.isAfter(seen.toLocal()))
          .length;
    } catch (e) {
      debugPrint('[Notifications] unreadCount activity failed: $e');
    }
    return count;
  }
}
