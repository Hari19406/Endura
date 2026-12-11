// lib/services/social_service.dart
//
// Athlete discovery + the follow graph. Backed by the `follows` table and the
// `public_profiles` view (see supabase/migrations/20261012120000_*). The base
// `profiles` table is owner-only; other athletes are always read through the
// view, which exposes only the public column allowlist below.

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/activity_comment.dart';
import '../models/athlete_profile.dart';
import '../models/feed_run.dart';
import '../models/run_photo.dart';
import 'analytics_service.dart';
import 'run_photo_service.dart';

/// Every column of the `public_profiles` view — the only profile fields readable
/// for other athletes. Keep in sync with the view and [AthleteProfile.fromMap].
const kPublicProfileColumns =
    'id, display_name, avatar_url, bio, city, country, is_public, is_pro, '
    'total_distance_meters, total_runs, total_moving_seconds, '
    'total_elevation_meters, best_5k_seconds, best_10k_seconds, '
    'best_half_marathon_seconds';

/// The raw `follows`-table primitives, behind an interface so the follow-graph
/// logic in [SocialService] can be unit-tested with an in-memory fake.
abstract class FollowStore {
  /// The edge's status (`'pending'` / `'accepted'`), or null when there's no
  /// `(followerId → followingId)` row.
  Future<String?> status(String followerId, String followingId);

  /// Inserts the edge; the SERVER sets its status (pending for a private
  /// athlete). Returns the resulting status.
  Future<String?> add(String followerId, String followingId);

  Future<void> remove(String followerId, String followingId);

  /// Confirms a pending `(followerId → followingId)` request.
  Future<void> accept(String followerId, String followingId);

  /// Who has a pending request to follow [meId], newest first.
  Future<List<String>> pendingFollowerIds(String meId);

  /// Of [candidateFollowerIds], those with an ACCEPTED row
  /// `follower_id = candidate AND following_id = meId`.
  Future<Set<String>> followerIdsAmong(
    String meId,
    List<String> candidateFollowerIds,
  );
}

class SupabaseFollowStore implements FollowStore {
  SupabaseClient get _c => Supabase.instance.client;

  @override
  Future<String?> status(String followerId, String followingId) async {
    final row = await _c
        .from('follows')
        .select('status')
        .eq('follower_id', followerId)
        .eq('following_id', followingId)
        .maybeSingle();
    if (row == null) return null;
    // Before the follow-requests migration there's no status: every edge
    // was an instant follow.
    return row['status'] as String? ?? 'accepted';
  }

  @override
  Future<String?> add(String followerId, String followingId) async {
    await _c
        .from('follows')
        .upsert(
          {'follower_id': followerId, 'following_id': followingId},
          onConflict: 'follower_id,following_id',
          ignoreDuplicates: true,
        );
    return status(followerId, followingId);
  }

  @override
  Future<void> accept(String followerId, String followingId) => _c
      .from('follows')
      .update({'status': 'accepted'})
      .eq('follower_id', followerId)
      .eq('following_id', followingId);

  @override
  Future<List<String>> pendingFollowerIds(String meId) async {
    final rows = await _c
        .from('follows')
        .select('follower_id')
        .eq('following_id', meId)
        .eq('status', 'pending')
        .order('created_at', ascending: false)
        .limit(200);
    return (rows as List)
        .map((r) => (r as Map<String, dynamic>)['follower_id'] as String)
        .toList();
  }

  @override
  Future<void> remove(String followerId, String followingId) => _c
      .from('follows')
      .delete()
      .eq('follower_id', followerId)
      .eq('following_id', followingId);

  @override
  Future<Set<String>> followerIdsAmong(
    String meId,
    List<String> candidateFollowerIds,
  ) async {
    if (candidateFollowerIds.isEmpty) return {};
    final rows = await _c
        .from('follows')
        .select('follower_id')
        .eq('following_id', meId)
        .eq('status', 'accepted')
        .inFilter('follower_id', candidateFollowerIds);
    return (rows as List)
        .map((r) => (r as Map<String, dynamic>)['follower_id'] as String)
        .toSet();
  }
}

/// The raw feed reads (follow edges + runs + profiles), behind an interface so
/// [SocialService.fetchFriendsFeed]'s filtering/pagination logic can be
/// unit-tested with an in-memory fake.
abstract class FeedStore {
  /// IDs the given user follows (`follows.following_id` where
  /// `follower_id = me`).
  Future<List<String>> followingIds(String me);

  /// `runs` rows for [userIds], newest first, with `date < before` when [before]
  /// is set. Returns at most [limit] rows. Returns `[]` for an empty [userIds].
  Future<List<Map<String, dynamic>>> runsForUsers(
    List<String> userIds, {
    DateTime? before,
    required int limit,
  });

  /// `public_profiles` rows for [ids], keyed by `id`.
  Future<Map<String, Map<String, dynamic>>> profilesByIds(List<String> ids);

  /// Comment count per run id in [runIds] (missing key ⇒ 0).
  Future<Map<int, int>> commentCountsFor(List<int> runIds);

  /// Reaction ("cheer") count per run id in [runIds] (missing key ⇒ 0).
  Future<Map<int, int>> reactionCountsFor(List<int> runIds);

  /// Which of [runIds] [userId] has already reacted to.
  Future<Set<int>> reactedRunIdsFor(String userId, List<int> runIds);
}

class SupabaseFeedStore implements FeedStore {
  SupabaseClient get _c => Supabase.instance.client;

  @override
  Future<List<String>> followingIds(String me) async {
    final rows = await _c
        .from('follows')
        .select('following_id')
        .eq('follower_id', me)
        .eq('status', 'accepted');
    return (rows as List)
        .map((r) => (r as Map<String, dynamic>)['following_id'] as String)
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> runsForUsers(
    List<String> userIds, {
    DateTime? before,
    required int limit,
  }) async {
    if (userIds.isEmpty) return [];
    Future<List<Map<String, dynamic>>> fetch({required bool skipMuted}) async {
      var query = _c.from('runs').select().inFilter('user_id', userIds);
      // Muted runs stay on the athlete's profile but never reach a feed.
      if (skipMuted) query = query.eq('hide_from_feed', false);
      if (before != null) {
        query = query.lt('date', before.toUtc().toIso8601String());
      }
      final rows = await query.order('date', ascending: false).limit(limit);
      return (rows as List).cast<Map<String, dynamic>>();
    }

    try {
      return await fetch(skipMuted: true);
    } on PostgrestException catch (e) {
      // A project without the column yet has no muted runs either.
      if (e.code != '42703' || !e.message.contains('hide_from_feed')) rethrow;
      return fetch(skipMuted: false);
    }
  }

  @override
  Future<Map<String, Map<String, dynamic>>> profilesByIds(
    List<String> ids,
  ) async {
    if (ids.isEmpty) return {};
    final rows = await _c
        .from('public_profiles')
        .select('id, display_name, avatar_url, city, country, is_pro')
        .inFilter('id', ids);
    return {
      for (final r in (rows as List))
        (r as Map<String, dynamic>)['id'] as String: r,
    };
  }

  @override
  Future<Map<int, int>> commentCountsFor(List<int> runIds) async {
    if (runIds.isEmpty) return {};
    // One round trip: pull just the run_id column for the page's runs and tally
    // client-side (a page is ~15 runs, so this stays tiny).
    final rows = await _c
        .from('activity_comments')
        .select('run_id')
        .inFilter('run_id', runIds);
    final counts = <int, int>{};
    for (final r in (rows as List)) {
      final id = ((r as Map<String, dynamic>)['run_id'] as num).toInt();
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return counts;
  }

  @override
  Future<Map<int, int>> reactionCountsFor(List<int> runIds) async {
    if (runIds.isEmpty) return {};
    final rows = await _c
        .from('activity_reactions')
        .select('run_id')
        .inFilter('run_id', runIds);
    final counts = <int, int>{};
    for (final r in (rows as List)) {
      final id = ((r as Map<String, dynamic>)['run_id'] as num).toInt();
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return counts;
  }

  @override
  Future<Set<int>> reactedRunIdsFor(String userId, List<int> runIds) async {
    if (runIds.isEmpty) return {};
    final rows = await _c
        .from('activity_reactions')
        .select('run_id')
        .eq('user_id', userId)
        .inFilter('run_id', runIds);
    return (rows as List)
        .map((r) => ((r as Map<String, dynamic>)['run_id'] as num).toInt())
        .toSet();
  }
}

/// What the athlete profile and blocking need: counts, one person's runs, and
/// the signed-in user's block list. Behind an interface for tests.
abstract class ProfileStore {
  Future<SocialCounts> followCounts(String userId);

  /// [userId]'s runs the caller may see (RLS decides), newest first, older
  /// than [before] when set. Muted runs are included: they stay on a profile.
  Future<List<Map<String, dynamic>>> runsOf(
    String userId, {
    DateTime? before,
    required int limit,
  });

  /// Ids [me] has blocked, newest first.
  Future<List<String>> blockedIds(String me);
  Future<void> block(String me, String targetId);
  Future<void> unblock(String me, String targetId);

  /// Files a report about a person.
  Future<void> reportAthlete(String targetId, String reason);
}

class SupabaseProfileStore implements ProfileStore {
  SupabaseClient get _c => Supabase.instance.client;

  @override
  Future<SocialCounts> followCounts(String userId) async {
    final rows = await _c.rpc('follow_counts', params: {'target': userId});
    final row = (rows as List).first as Map<String, dynamic>;
    return SocialCounts(
      followers: (row['followers'] as num).toInt(),
      following: (row['following'] as num).toInt(),
    );
  }

  @override
  Future<List<Map<String, dynamic>>> runsOf(
    String userId, {
    DateTime? before,
    required int limit,
  }) async {
    var query = _c.from('runs').select().eq('user_id', userId);
    if (before != null) {
      query = query.lt('date', before.toUtc().toIso8601String());
    }
    final rows = await query.order('date', ascending: false).limit(limit);
    return (rows as List).cast<Map<String, dynamic>>();
  }

  @override
  Future<List<String>> blockedIds(String me) async {
    final rows = await _c
        .from('blocks')
        .select('blocked_id')
        .eq('blocker_id', me)
        .order('created_at', ascending: false);
    return (rows as List)
        .map((r) => (r as Map<String, dynamic>)['blocked_id'] as String)
        .toList();
  }

  @override
  Future<void> block(String me, String targetId) async {
    try {
      await _c.from('blocks').insert({
        'blocker_id': me,
        'blocked_id': targetId,
      });
    } on PostgrestException catch (e) {
      if (e.code != '23505') rethrow; // already blocked
    }
  }

  @override
  Future<void> unblock(String me, String targetId) => _c
      .from('blocks')
      .delete()
      .eq('blocker_id', me)
      .eq('blocked_id', targetId);

  @override
  Future<void> reportAthlete(String targetId, String reason) =>
      _c.from('content_reports').insert({
        'target_type': 'athlete',
        'target_id': targetId,
        'reason': reason,
      });
}

/// The follower / following list reads, behind an interface so
/// [SocialService.followers] / [SocialService.following] can be unit-tested
/// with an in-memory fake.
abstract class PeopleStore {
  /// Ids at the other end of [userId]'s follow edges: who follows them when
  /// [followers] is true, otherwise whom they follow. Newest follow first;
  /// at most [limit], skipping the first [offset].
  Future<List<String>> relatedIds(
    String userId, {
    required bool followers,
    required int limit,
    int offset = 0,
  });

  /// `public_profiles` rows for [ids] — never the owner-only base table.
  Future<List<Map<String, dynamic>>> publicProfiles(List<String> ids);
}

class SupabasePeopleStore implements PeopleStore {
  SupabaseClient get _c => Supabase.instance.client;

  @override
  Future<List<String>> relatedIds(
    String userId, {
    required bool followers,
    required int limit,
    int offset = 0,
  }) async {
    final column = followers ? 'follower_id' : 'following_id';
    final matchColumn = followers ? 'following_id' : 'follower_id';
    final edges = await _c
        .from('follows')
        .select(column)
        .eq(matchColumn, userId)
        .eq('status', 'accepted')
        // Newest first; the id keeps pages stable when times tie.
        .order('created_at', ascending: false)
        .order(column)
        .range(offset, offset + limit - 1);
    return (edges as List)
        .map((e) => (e as Map<String, dynamic>)[column] as String)
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> publicProfiles(List<String> ids) async {
    if (ids.isEmpty) return [];
    final rows = await _c
        .from('public_profiles')
        .select(kPublicProfileColumns)
        .inFilter('id', ids);
    return (rows as List).cast<Map<String, dynamic>>();
  }
}

/// Discovery reads: search, suggestions and the signed-in user's follow edges
/// toward a batch of athletes — behind an interface so the discovery logic in
/// [SocialService] can be unit-tested with an in-memory fake.
abstract class DiscoveryStore {
  /// Named athletes (public AND private — a private one is listed with only
  /// its identity) whose display name contains [query] (case-insensitive),
  /// excluding [excludeIds]. At most [limit].
  Future<List<Map<String, dynamic>>> searchPublic(
    String query, {
    required Set<String> excludeIds,
    required int limit,
  });

  /// Named athletes (public and private) ordered by lifetime run count (most first),
  /// excluding [excludeIds]. May over-fetch and still contain some excluded
  /// ids when the exclusion list is long — callers filter and trim to
  /// [limit].
  Future<List<Map<String, dynamic>>> mostActivePublic({
    required Set<String> excludeIds,
    required int limit,
  });

  /// Everyone [me] follows (`follower_id = me`), at most [limit].
  Future<Set<String>> followingIds(String me, {required int limit});

  /// [me]'s follow edges with [ids] in both directions, in ONE query:
  /// rows `me → id` and `id → me`, each with its status.
  Future<List<({String follower, String following, String status})>> edgesWith(
    String me,
    List<String> ids,
  );

  /// Everyone who follows [me] (accepted), at most [limit].
  Future<Set<String>> followerIds(String me, {required int limit});

  /// Accepted follow edges `(follower, following)` whose follower is one of
  /// [followerIds] — the people they follow. At most [limit] edges.
  Future<List<(String, String)>> acceptedEdgesFrom(
    List<String> followerIds, {
    required int limit,
  });

  /// `public_profiles` rows for [ids], in any order.
  Future<List<Map<String, dynamic>>> profilesByIds(List<String> ids);

  /// Named athletes whose city is [city] (case-insensitive), most active
  /// first, excluding [excludeIds] (may over-fetch like [mostActivePublic]).
  Future<List<Map<String, dynamic>>> inCity(
    String city, {
    required Set<String> excludeIds,
    required int limit,
  });
}

class SupabaseDiscoveryStore implements DiscoveryStore {
  SupabaseClient get _c => Supabase.instance.client;

  /// PostgREST `in` list for ids (uuids — no quoting needed).
  static String _inList(Iterable<String> ids) => '(${ids.join(',')})';

  /// Most ids sent in a `not.in` filter (~37 chars each) so the request URL
  /// stays short. Any further excluded ids are over-fetched for and dropped
  /// by [SocialService] client-side.
  static const _maxExcludeIdsInUrl = 150;
  static const _maxOverfetch = 200;

  @override
  Future<List<Map<String, dynamic>>> searchPublic(
    String query, {
    required Set<String> excludeIds,
    required int limit,
  }) async {
    final safe = query.replaceAll('%', r'\%').replaceAll('_', r'\_');
    Future<List<Map<String, dynamic>>> find(String pattern) async {
      var filter = _c
          .from('public_profiles')
          .select(kPublicProfileColumns)
          .not('display_name', 'is', null)
          .ilike('display_name', pattern);
      if (excludeIds.isNotEmpty) {
        filter = filter.not('id', 'in', _inList(excludeIds));
      }
      final rows = await filter.order('display_name').limit(limit);
      return (rows as List).cast<Map<String, dynamic>>();
    }

    // Names that START with the query first ("Har" → Hari before Shari), so
    // the limit never cuts them off, then any other name containing it.
    final both = await Future.wait([find('$safe%'), find('%$safe%')]);
    final seen = <Object?>{};
    return [
      for (final r in [...both[0], ...both[1]])
        if (seen.add(r['id'])) r,
    ].take(limit).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> mostActivePublic({
    required Set<String> excludeIds,
    required int limit,
  }) async {
    var filter = _c
        .from('public_profiles')
        .select(kPublicProfileColumns)
        .not('display_name', 'is', null);
    final inUrl = excludeIds.take(_maxExcludeIdsInUrl).toList();
    if (inUrl.isNotEmpty) filter = filter.not('id', 'in', _inList(inUrl));
    final overflow = (excludeIds.length - inUrl.length).clamp(0, _maxOverfetch);
    final rows = await filter
        .order('total_runs', ascending: false)
        .limit(limit + overflow);
    return (rows as List).cast<Map<String, dynamic>>();
  }

  @override
  Future<Set<String>> followingIds(String me, {required int limit}) async {
    final rows = await _c
        .from('follows')
        .select('following_id')
        .eq('follower_id', me)
        .limit(limit);
    return (rows as List)
        .map((r) => (r as Map<String, dynamic>)['following_id'] as String)
        .toSet();
  }

  @override
  Future<List<({String follower, String following, String status})>> edgesWith(
    String me,
    List<String> ids,
  ) async {
    if (ids.isEmpty) return [];
    final list = _inList(ids);
    final rows = await _c
        .from('follows')
        .select('follower_id, following_id, status')
        .or(
          'and(follower_id.eq.$me,following_id.in.$list),'
          'and(following_id.eq.$me,follower_id.in.$list)',
        );
    return [
      for (final r in (rows as List).cast<Map<String, dynamic>>())
        (
          follower: r['follower_id'] as String,
          following: r['following_id'] as String,
          status: r['status'] as String? ?? 'accepted',
        ),
    ];
  }

  @override
  Future<Set<String>> followerIds(String me, {required int limit}) async {
    final rows = await _c
        .from('follows')
        .select('follower_id')
        .eq('following_id', me)
        .eq('status', 'accepted')
        .limit(limit);
    return (rows as List)
        .map((r) => (r as Map<String, dynamic>)['follower_id'] as String)
        .toSet();
  }

  @override
  Future<List<(String, String)>> acceptedEdgesFrom(
    List<String> followerIds, {
    required int limit,
  }) async {
    if (followerIds.isEmpty) return [];
    final rows = await _c
        .from('follows')
        .select('follower_id, following_id')
        .inFilter('follower_id', followerIds)
        .eq('status', 'accepted')
        .limit(limit);
    return [
      for (final r in (rows as List).cast<Map<String, dynamic>>())
        (r['follower_id'] as String, r['following_id'] as String),
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> profilesByIds(List<String> ids) async {
    if (ids.isEmpty) return [];
    final rows = await _c
        .from('public_profiles')
        .select(kPublicProfileColumns)
        .inFilter('id', ids);
    return (rows as List).cast<Map<String, dynamic>>();
  }

  @override
  Future<List<Map<String, dynamic>>> inCity(
    String city, {
    required Set<String> excludeIds,
    required int limit,
  }) async {
    final safe = city.replaceAll('%', r'\%').replaceAll('_', r'\_');
    var filter = _c
        .from('public_profiles')
        .select(kPublicProfileColumns)
        .not('display_name', 'is', null)
        .ilike('city', safe);
    final inUrl = excludeIds.take(_maxExcludeIdsInUrl).toList();
    if (inUrl.isNotEmpty) filter = filter.not('id', 'in', _inList(inUrl));
    final overflow = (excludeIds.length - inUrl.length).clamp(0, _maxOverfetch);
    final rows = await filter
        .order('total_runs', ascending: false)
        .limit(limit + overflow);
    return (rows as List).cast<Map<String, dynamic>>();
  }
}

/// Sections of the empty-search discovery screen, in display order.
enum SuggestionSection { recent, followBack, mutual, nearby, active }

/// A suggested runner and the short line under their name explaining why
/// ("Followed by Mira + 2 others you follow", "Coimbatore", "42 runs").
class SuggestedAthlete {
  final AthleteProfile athlete;
  final String? reason;
  const SuggestedAthlete(this.athlete, {this.reason});
}

/// Result of [SocialService.discoverySuggestions].
class DiscoverySuggestions {
  final Map<SuggestionSection, List<SuggestedAthlete>> sections;

  /// Sections that couldn't load (shown empty).
  final Set<SuggestionSection> failed;

  const DiscoverySuggestions({required this.sections, this.failed = const {}});

  List<SuggestedAthlete> operator [](SuggestionSection s) =>
      sections[s] ?? const [];

  bool get isEmpty => sections.values.every((l) => l.isEmpty);

  Iterable<AthleteProfile> get everyone =>
      sections.values.expand((l) => l.map((s) => s.athlete));
}

/// The signed-in user's follow edge toward one athlete.
enum FollowState {
  /// No edge.
  none,

  /// A pending request to a private athlete.
  requested,

  /// An accepted follow.
  following,
}

FollowState followStateFromStatus(String? status) => switch (status) {
  'accepted' => FollowState.following,
  'pending' => FollowState.requested,
  _ => FollowState.none,
};

/// How the signed-in user relates to a batch of athletes: whom they follow,
/// whom they've requested to follow, and who follows them. All empty when
/// signed out.
class AthleteRelationships {
  final Set<String> youFollow;
  final Set<String> youRequested;
  final Set<String> followsYou;
  const AthleteRelationships({
    this.youFollow = const {},
    this.youRequested = const {},
    this.followsYou = const {},
  });

  FollowState stateOf(String id) => youFollow.contains(id)
      ? FollowState.following
      : youRequested.contains(id)
      ? FollowState.requested
      : FollowState.none;
}

/// A follower / following list failed to load (network, PostgREST, RLS…).
/// Distinct from an empty list, which means the athlete genuinely has none.
class SocialLoadException implements Exception {
  final Object cause;
  const SocialLoadException(this.cause);
  @override
  String toString() => 'SocialLoadException: $cause';
}

class SocialService {
  static final SocialService instance = SocialService._();
  SocialService._()
    : _store = SupabaseFollowStore(),
      _feedStore = SupabaseFeedStore(),
      _peopleStore = SupabasePeopleStore(),
      _discoveryStore = SupabaseDiscoveryStore(),
      _profileStore = SupabaseProfileStore(),
      _loadRunPhotos = _loadFeedPhotos,
      _uidOverride = null,
      _isTest = false;

  /// Test seam: inject a fake [FollowStore] / [FeedStore] and a fixed
  /// current-user id so the follow-graph and feed methods run without a live
  /// Supabase session. A null [uid] is a signed-out user.
  @visibleForTesting
  SocialService.forTest({
    required FollowStore store,
    required String? uid,
    FeedStore? feedStore,
    PeopleStore? peopleStore,
    DiscoveryStore? discoveryStore,
    ProfileStore? profileStore,
    Future<Map<int, List<RunPhoto>>> Function(List<int> runIds)? loadRunPhotos,
  }) : _store = store,
       _feedStore = feedStore ?? SupabaseFeedStore(),
       _peopleStore = peopleStore ?? SupabasePeopleStore(),
       _discoveryStore = discoveryStore ?? SupabaseDiscoveryStore(),
       _profileStore = profileStore ?? SupabaseProfileStore(),
       _loadRunPhotos = loadRunPhotos ?? ((_) async => const {}),
       _uidOverride = uid,
       _isTest = true;

  final FollowStore _store;
  final FeedStore _feedStore;
  final PeopleStore _peopleStore;
  final DiscoveryStore _discoveryStore;
  final ProfileStore _profileStore;

  /// Photos per cloud run id for a feed page (missing key = none).
  final Future<Map<int, List<RunPhoto>>> Function(List<int> runIds)
  _loadRunPhotos;

  /// Default [_loadRunPhotos]: one query for the page's photo rows, then one
  /// batch signing of every photo (memoised in RunPhotoService) so the cards
  /// render without a request each. Enrichment only — never throws.
  static Future<Map<int, List<RunPhoto>>> _loadFeedPhotos(
    List<int> runIds,
  ) async {
    final service = RunPhotoService.instance;
    final byRun = await service.cloudPhotosForRuns(runIds);
    final paths = [
      for (final photos in byRun.values)
        for (final p in photos) ...[?p.storagePath, ?p.thumbPath],
    ];
    if (paths.isNotEmpty) await service.signedUrls(paths);
    return byRun;
  }

  final String? _uidOverride;
  final bool _isTest;

  SupabaseClient get _client => Supabase.instance.client;
  String? get _uid => _isTest ? _uidOverride : _client.auth.currentUser?.id;

  /// The signed-in user's id, or null when signed out / no session. Used to
  /// tell "my comment" from "someone else's" in the comments sheet.
  String? get currentUserId {
    try {
      return _uid;
    } catch (_) {
      return null;
    }
  }

  /// Public profiles (via the `public_profiles` view) for [ids], keyed by id.
  /// Ids that aren't visible are simply missing. Used by the Notifications
  /// activity list.
  Future<Map<String, AthleteProfile>> profilesFor(List<String> ids) async {
    if (ids.isEmpty) return const {};
    try {
      final rows = await _peopleStore.publicProfiles(ids);
      return {
        for (final r in rows) r['id'] as String: AthleteProfile.fromMap(r),
      };
    } catch (e) {
      debugPrint('[SocialService] profilesFor error: $e');
      return const {};
    }
  }

  // ── Discovery ─────────────────────────────────────────────────────────────

  /// Most suggestions shown on the discovery screen.
  static const suggestionLimit = 20;

  /// Follow edges read when excluding already-followed athletes from
  /// suggestions. Anyone beyond this is still filtered out client-side.
  static const _followingScanLimit = 1000;

  /// Public athletes whose display name matches [query] (case-insensitive
  /// partial match, `ILIKE '%query%'`), excluding the signed-in user. Empty
  /// query → empty list. Throws [SocialLoadException] on failure, so the
  /// screen can tell "no matches" from "couldn't search".
  Future<List<AthleteProfile>> searchAthletes(
    String query, {
    int limit = 20,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    final me = _uid;
    final hidden = {?me, ...await blockedIdSet()};
    try {
      final rows = await _discoveryStore.searchPublic(
        q,
        excludeIds: hidden,
        limit: limit,
      );
      return _publicAthletes(rows, exclude: hidden);
    } catch (e) {
      debugPrint('[SocialService] searchAthletes error: $e');
      throw SocialLoadException(e);
    }
  }

  /// Suggested runners for the discovery screen: public, named athletes
  /// ranked by lifetime run count, never the signed-in user and never anyone
  /// they already follow. Throws [SocialLoadException] on failure.
  Future<List<AthleteProfile>> suggestedAthletes({
    int limit = suggestionLimit,
  }) async {
    final me = _uid;
    try {
      final following = me == null
          ? <String>{}
          : await _discoveryStore.followingIds(me, limit: _followingScanLimit);
      final exclude = {?me, ...following};
      final rows = await _discoveryStore.mostActivePublic(
        excludeIds: exclude,
        limit: limit,
      );
      return _publicAthletes(rows, exclude: exclude).take(limit).toList();
    } catch (e) {
      debugPrint('[SocialService] suggestedAthletes error: $e');
      throw SocialLoadException(e);
    }
  }

  /// Most rows per section on the empty-search discovery screen.
  static const sectionLimits = {
    SuggestionSection.recent: 8,
    SuggestionSection.followBack: 10,
    SuggestionSection.mutual: 10,
    SuggestionSection.nearby: 10,
    SuggestionSection.active: 20,
  };

  /// Following ids read as "via" people for friends-of-friends.
  static const _mutualViaLimit = 100;
  static const _mutualEdgeLimit = 2000;

  /// Every section of the empty-search discovery screen, in order, with no
  /// one twice (an earlier section wins). You and people you already follow
  /// never appear outside RECENT. Each section loads on its own: one that
  /// fails comes back empty and is listed in [DiscoverySuggestions.failed].
  /// Throws [SocialLoadException] when the follow list itself, or every
  /// section, fails.
  Future<DiscoverySuggestions> discoverySuggestions({
    List<String> recentIds = const [],
  }) async {
    final me = _uid;
    final Set<String> following;
    try {
      following = me == null
          ? <String>{}
          : await _discoveryStore.followingIds(me, limit: _followingScanLimit);
    } catch (e) {
      debugPrint('[SocialService] discoverySuggestions error: $e');
      throw SocialLoadException(e);
    }
    final blocked = await blockedIdSet();
    final exclude = {?me, ...following, ...blocked};
    final failed = <SuggestionSection>{};

    Future<List<SuggestedAthlete>> guard(
      SuggestionSection section,
      Future<List<SuggestedAthlete>> Function() load,
    ) async {
      try {
        return await load();
      } catch (e) {
        debugPrint('[SocialService] $section suggestions error: $e');
        failed.add(section);
        return const [];
      }
    }

    const none = <SuggestedAthlete>[];
    final loaded = await Future.wait([
      guard(
        SuggestionSection.recent,
        () => _recentAthletes([
          for (final id in recentIds)
            if (!blocked.contains(id)) id,
        ], me),
      ),
      guard(
        SuggestionSection.followBack,
        () async => me == null ? none : await _followBack(me, exclude),
      ),
      guard(
        SuggestionSection.mutual,
        () async =>
            me == null ? none : await _friendsOfFriends(following, exclude),
      ),
      guard(
        SuggestionSection.nearby,
        () async => me == null ? none : await _nearby(me, exclude),
      ),
      guard(SuggestionSection.active, () => _active(exclude)),
    ]);
    if (failed.length == SuggestionSection.values.length) {
      throw SocialLoadException('every suggestion section failed');
    }

    final seen = <String>{};
    final sections = <SuggestionSection, List<SuggestedAthlete>>{};
    for (var i = 0; i < SuggestionSection.values.length; i++) {
      final section = SuggestionSection.values[i];
      sections[section] = [
        for (final s in loaded[i])
          if (seen.add(s.athlete.id)) s,
      ].take(sectionLimits[section]!).toList();
    }
    return DiscoverySuggestions(sections: sections, failed: failed);
  }

  /// People you opened from search, most recent first, as they are now.
  Future<List<SuggestedAthlete>> _recentAthletes(
    List<String> ids,
    String? me,
  ) async {
    final wanted = ids.where((id) => id != me).toList();
    if (wanted.isEmpty) return const [];
    final byId = {
      for (final a in _publicAthletes(
        await _discoveryStore.profilesByIds(wanted),
        exclude: const {},
      ))
        a.id: a,
    };
    return [
      for (final id in wanted)
        if (byId[id] != null) SuggestedAthlete(byId[id]!),
    ];
  }

  /// People who follow you that you don't follow (or haven't requested).
  Future<List<SuggestedAthlete>> _followBack(
    String me,
    Set<String> exclude,
  ) async {
    final ids = (await _discoveryStore.followerIds(
      me,
      limit: 200,
    )).where((id) => !exclude.contains(id)).toList();
    if (ids.isEmpty) return const [];
    final people = _publicAthletes(
      await _discoveryStore.profilesByIds(ids),
      exclude: exclude,
    );
    return [for (final a in people) SuggestedAthlete(a)];
  }

  /// People followed by the people you follow, most shared first:
  /// "Followed by Mira + 2 others you follow".
  Future<List<SuggestedAthlete>> _friendsOfFriends(
    Set<String> following,
    Set<String> exclude,
  ) async {
    if (following.isEmpty) return const [];
    final edges = await _discoveryStore.acceptedEdgesFrom(
      following.take(_mutualViaLimit).toList(),
      limit: _mutualEdgeLimit,
    );
    final via = <String, List<String>>{};
    for (final (from, to) in edges) {
      if (exclude.contains(to) || !following.contains(from)) continue;
      (via[to] ??= []).add(from);
    }
    if (via.isEmpty) return const [];
    final ranked = via.keys.toList()
      ..sort((a, b) => via[b]!.length.compareTo(via[a]!.length));
    final top = ranked.take(sectionLimits[SuggestionSection.mutual]! * 2);
    final rows = await _discoveryStore.profilesByIds(
      {...top, for (final id in top) via[id]!.first}.toList(),
    );
    final byId = {for (final r in rows) r['id'] as String: r};
    final out = <SuggestedAthlete>[];
    for (final id in top) {
      final row = byId[id];
      if (row == null) continue;
      final people = _publicAthletes([row], exclude: exclude);
      if (people.isEmpty) continue;
      final shared = via[id]!;
      final viaRow = byId[shared.first];
      final viaName = viaRow == null
          ? null
          : AthleteProfile.fromMap(viaRow).displayName?.trim();
      out.add(
        SuggestedAthlete(
          people.single,
          reason: mutualReason(
            viaName: viaName == null || viaName.isEmpty ? null : viaName,
            count: shared.length,
          ),
        ),
      );
    }
    return out;
  }

  /// "Followed by Mira" / "Followed by Mira + 2 others you follow" /
  /// "Followed by 3 people you follow".
  static String mutualReason({String? viaName, required int count}) {
    if (viaName == null) {
      return count == 1
          ? 'Followed by someone you follow'
          : 'Followed by $count people you follow';
    }
    final rest = count - 1;
    if (rest <= 0) return 'Followed by $viaName';
    return 'Followed by $viaName + $rest ${rest == 1 ? 'other' : 'others'} '
        'you follow';
  }

  /// Runners in your city (from your own profile), most active first.
  Future<List<SuggestedAthlete>> _nearby(String me, Set<String> exclude) async {
    final mine = await _discoveryStore.profilesByIds([me]);
    final city = mine.isEmpty ? null : (mine.first['city'] as String?)?.trim();
    if (city == null || city.isEmpty) return const [];
    final people = _publicAthletes(
      await _discoveryStore.inCity(
        city,
        excludeIds: exclude,
        limit: sectionLimits[SuggestionSection.nearby]!,
      ),
      exclude: exclude,
    );
    return [
      for (final a in people) SuggestedAthlete(a, reason: a.location ?? city),
    ];
  }

  /// The most active runners — the fallback section.
  Future<List<SuggestedAthlete>> _active(Set<String> exclude) async {
    final people = _publicAthletes(
      await _discoveryStore.mostActivePublic(
        excludeIds: exclude,
        limit: sectionLimits[SuggestionSection.active]!,
      ),
      exclude: exclude,
    );
    return [
      for (final a in people)
        SuggestedAthlete(
          a,
          reason: a.totalRuns > 0
              ? '${a.totalRuns} ${a.totalRuns == 1 ? 'run' : 'runs'}'
              : null,
        ),
    ];
  }

  /// Rows → athletes, dropping [exclude] and unnamed profiles. Private
  /// athletes stay (shown with a lock); the view already hides their
  /// details from non-followers.
  List<AthleteProfile> _publicAthletes(
    List<Map<String, dynamic>> rows, {
    required Set<String> exclude,
  }) => rows
      .map(AthleteProfile.fromMap)
      .where(
        (a) =>
            !exclude.contains(a.id) &&
            (a.displayName?.trim().isNotEmpty ?? false),
      )
      .toList();

  /// Whom the signed-in user follows, and who follows them, among [ids] — one
  /// query for the whole batch. Empty when signed out. Throws
  /// [SocialLoadException] on failure — a Follow button must never show
  /// "Follow" for someone already followed because the lookup failed.
  Future<AthleteRelationships> relationshipsAmong(List<String> ids) async {
    final me = _uid;
    if (me == null || ids.isEmpty) return const AthleteRelationships();
    try {
      final edges = await _discoveryStore.edgesWith(me, ids);
      final wanted = ids.toSet();
      return AthleteRelationships(
        youFollow: {
          for (final e in edges)
            if (e.follower == me &&
                wanted.contains(e.following) &&
                e.status == 'accepted')
              e.following,
        },
        youRequested: {
          for (final e in edges)
            if (e.follower == me &&
                wanted.contains(e.following) &&
                e.status == 'pending')
              e.following,
        },
        followsYou: {
          for (final e in edges)
            if (e.following == me &&
                wanted.contains(e.follower) &&
                e.status == 'accepted')
              e.follower,
        },
      );
    } catch (e) {
      debugPrint('[SocialService] relationshipsAmong error: $e');
      throw SocialLoadException(e);
    }
  }

  // ── Profile screen loads (errors are thrown, not hidden) ──────────────────

  /// Like [getAthlete], but a failed load throws [SocialLoadException], so a
  /// network error never reads as "this profile is unavailable".
  Future<AthleteProfile?> loadAthlete(String userId) async {
    try {
      final rows = await _discoveryStore.profilesByIds([userId]);
      return rows.isEmpty ? null : AthleteProfile.fromMap(rows.first);
    } catch (e) {
      debugPrint('[SocialService] loadAthlete error: $e');
      throw SocialLoadException(e);
    }
  }

  /// Like [counts], but throws instead of reporting zero.
  Future<SocialCounts> loadCounts(String userId) async {
    try {
      return await _profileStore.followCounts(userId);
    } catch (e) {
      debugPrint('[SocialService] loadCounts error: $e');
      throw SocialLoadException(e);
    }
  }

  /// "Followed by Mira + 2 others you follow" for [targetId], or null.
  /// Enrichment only: any failure gives null.
  Future<String?> followedByLine(String targetId) async {
    final me = _uid;
    if (me == null || me == targetId) return null;
    try {
      final following = await _discoveryStore.followingIds(
        me,
        limit: _followingScanLimit,
      );
      final edges = await _discoveryStore.acceptedEdgesFrom(
        following.take(_mutualViaLimit).toList(),
        limit: _mutualEdgeLimit,
      );
      final via = [
        for (final (from, to) in edges)
          if (to == targetId && following.contains(from) && from != me) from,
      ];
      if (via.isEmpty) return null;
      final rows = await _discoveryStore.profilesByIds([via.first]);
      final name = rows.isEmpty
          ? null
          : AthleteProfile.fromMap(rows.first).displayName?.trim();
      return mutualReason(
        viaName: name == null || name.isEmpty ? null : name,
        count: via.length,
      );
    } catch (e) {
      debugPrint('[SocialService] followedByLine error: $e');
      return null;
    }
  }

  // ── Block / report a person ───────────────────────────────────────────────

  /// Everyone you've blocked, for filtering lists. Empty when signed out or
  /// when it can't be read (the server still enforces the block).
  Future<Set<String>> blockedIdSet() async {
    final me = _uid;
    if (me == null) return {};
    try {
      return (await _profileStore.blockedIds(me)).toSet();
    } catch (e) {
      debugPrint('[SocialService] blockedIdSet error: $e');
      return {};
    }
  }

  /// Whether you have blocked [targetId] (false when it can't be read).
  Future<bool> isBlocked(String targetId) async {
    final me = _uid;
    if (me == null) return false;
    try {
      return (await _profileStore.blockedIds(me)).contains(targetId);
    } catch (e) {
      debugPrint('[SocialService] isBlocked error: $e');
      return false;
    }
  }

  /// The people you've blocked, newest first. Throws [SocialLoadException].
  Future<List<AthleteProfile>> blockedAthletes() async {
    final me = _uid;
    if (me == null) return [];
    try {
      final ids = await _profileStore.blockedIds(me);
      final rows = await _discoveryStore.profilesByIds(ids);
      final byId = {
        for (final r in rows) r['id'] as String: AthleteProfile.fromMap(r),
      };
      return [for (final id in ids) byId[id] ?? AthleteProfile(id: id)];
    } catch (e) {
      debugPrint('[SocialService] blockedAthletes error: $e');
      throw SocialLoadException(e);
    }
  }

  /// Blocks [targetId]: the server removes follows both ways and hides each
  /// side from the other. Returns false when it didn't happen.
  Future<bool> blockAthlete(String targetId) async {
    final me = _uid;
    if (me == null || me == targetId) return false;
    try {
      await _profileStore.block(me, targetId);
      Analytics.capture('athlete_blocked');
      return true;
    } catch (e) {
      debugPrint('[SocialService] blockAthlete error: $e');
      return false;
    }
  }

  Future<bool> unblockAthlete(String targetId) async {
    final me = _uid;
    if (me == null) return false;
    try {
      await _profileStore.unblock(me, targetId);
      Analytics.capture('athlete_unblocked');
      return true;
    } catch (e) {
      debugPrint('[SocialService] unblockAthlete error: $e');
      return false;
    }
  }

  /// Reports a person for moderators to review. Never throws.
  Future<ReportResult> reportAthlete(
    String targetId,
    ReportReason reason,
  ) async {
    if (_uid == null || _uid == targetId) return ReportResult.failed;
    try {
      await _profileStore.reportAthlete(targetId, reason.code);
      Analytics.capture(
        'athlete_reported',
        properties: {'reason': reason.code},
      );
      return ReportResult.reported;
    } on PostgrestException catch (e) {
      if (e.code == '23505') return ReportResult.alreadyReported;
      debugPrint('[SocialService] reportAthlete failed: ${e.code}');
      return ReportResult.failed;
    } catch (e) {
      debugPrint('[SocialService] reportAthlete failed: $e');
      return ReportResult.failed;
    }
  }

  /// Single athlete by id. Returns null if not found or not visible to caller.
  Future<AthleteProfile?> getAthlete(String userId) async {
    try {
      final row = await _client
          .from('public_profiles')
          .select(kPublicProfileColumns)
          .eq('id', userId)
          .maybeSingle();
      return row == null ? null : AthleteProfile.fromMap(row);
    } catch (e) {
      debugPrint('[SocialService] getAthlete error: $e');
      return null;
    }
  }

  // ── Follow / unfollow / requests ─────────────────────────────────────────

  /// Creates the single directed edge `(me → targetUserId)`. The server makes
  /// it a pending request when the target is private. Returns the resulting
  /// state, or null when the write failed.
  ///
  /// [source] says where the tap came from (e.g. the discovery section:
  /// recent, follow_back, mutual, nearby, active, search) for analytics.
  Future<FollowState?> follow(String targetUserId, {String? source}) async {
    final me = _uid;
    if (me == null || me == targetUserId) return null;
    try {
      final status = await _store.add(me, targetUserId);
      final state = followStateFromStatus(status ?? 'accepted');
      Analytics.capture(
        state == FollowState.requested
            ? 'athlete_follow_requested'
            : 'athlete_followed',
        properties: {'target': targetUserId, 'source': ?source},
      );
      return state;
    } catch (e) {
      debugPrint('[SocialService] follow error: $e');
      return null;
    }
  }

  /// Removes the `(me → targetUserId)` edge only — unfollows, or cancels a
  /// pending request.
  Future<bool> unfollow(String targetUserId) async {
    final me = _uid;
    if (me == null) return false;
    try {
      await _store.remove(me, targetUserId);
      Analytics.capture(
        'athlete_unfollowed',
        properties: {'target': targetUserId},
      );
      return true;
    } catch (e) {
      debugPrint('[SocialService] unfollow error: $e');
      return false;
    }
  }

  /// The signed-in user's edge toward [targetUserId]. Throws
  /// [SocialLoadException] on failure — a button must never show "Follow"
  /// for someone already followed because the lookup failed.
  Future<FollowState> followState(String targetUserId) async {
    final me = _uid;
    if (me == null || me == targetUserId) return FollowState.none;
    try {
      return followStateFromStatus(await _store.status(me, targetUserId));
    } catch (e) {
      debugPrint('[SocialService] followState error: $e');
      throw SocialLoadException(e);
    }
  }

  /// Whether the signed-in user has an ACCEPTED follow of [targetUserId].
  Future<bool> isFollowing(String targetUserId) async {
    try {
      return await followState(targetUserId) == FollowState.following;
    } catch (_) {
      return false;
    }
  }

  /// The IDs, out of [targetUserIds], of athletes who follow the signed-in
  /// user (accepted). Batch lookup for "Follows you" badges.
  Future<Set<String>> getFollowerIdsAmong(List<String> targetUserIds) async {
    final me = _uid;
    if (me == null || targetUserIds.isEmpty) return {};
    try {
      return await _store.followerIdsAmong(me, targetUserIds);
    } catch (e) {
      debugPrint('[SocialService] getFollowerIdsAmong error: $e');
      return {};
    }
  }

  /// The Follow button's tap, given the state it currently shows:
  /// - none → follow (or request, for a private athlete)
  /// - requested → cancel the request
  /// - following → unfollow
  ///
  /// Returns the resulting state, or null if the write failed / invalid.
  Future<FollowState?> toggleFollow(
    String targetUserId, {
    required FollowState from,
    String? source,
  }) async {
    final me = _uid;
    if (me == null || me == targetUserId) return null;
    if (from == FollowState.none) return follow(targetUserId, source: source);
    return await unfollow(targetUserId) ? FollowState.none : null;
  }

  /// Athletes with a pending request to follow the signed-in user.
  Future<List<AthleteProfile>> followRequests() async {
    final me = _uid;
    if (me == null) return [];
    try {
      final ids = await _store.pendingFollowerIds(me);
      if (ids.isEmpty) return [];
      final rows = await _peopleStore.publicProfiles(ids);
      final byId = {
        for (final r in rows) r['id'] as String: AthleteProfile.fromMap(r),
      };
      return [
        for (final id in ids)
          if (byId[id] != null) byId[id]!,
      ];
    } catch (e) {
      debugPrint('[SocialService] followRequests error: $e');
      throw SocialLoadException(e);
    }
  }

  /// Confirms [requesterId]'s request: they now follow the signed-in user.
  Future<bool> acceptRequest(String requesterId) async {
    final me = _uid;
    if (me == null) return false;
    try {
      await _store.accept(requesterId, me);
      Analytics.capture('follow_request_accepted');
      return true;
    } catch (e) {
      debugPrint('[SocialService] acceptRequest error: $e');
      return false;
    }
  }

  /// Deletes [requesterId]'s pending request — or, for an accepted follow,
  /// removes them as a follower. Only the `(requesterId → me)` edge.
  Future<bool> removeFollower(String requesterId) async {
    final me = _uid;
    if (me == null) return false;
    try {
      await _store.remove(requesterId, me);
      Analytics.capture('follower_removed');
      return true;
    } catch (e) {
      debugPrint('[SocialService] removeFollower error: $e');
      return false;
    }
  }

  /// Whether the signed-in user may see [athlete]'s runs, stats, gear and
  /// lists: themselves, a public athlete, or an accepted follow. Mirrors the
  /// server's `can_view_athlete`, which enforces it.
  bool canView(AthleteProfile athlete, FollowState state) =>
      athlete.id == _uid || athlete.isPublic || state == FollowState.following;

  // ── Counts + lists ───────────────────────────────────────────────────────

  Future<SocialCounts> counts(String userId) async {
    try {
      final rows = await _client.rpc(
        'follow_counts',
        params: {'target': userId},
      );
      final row = (rows as List).first as Map<String, dynamic>;
      return SocialCounts(
        followers: (row['followers'] as num).toInt(),
        following: (row['following'] as num).toInt(),
      );
    } catch (e) {
      // follow_counts isn't deployed yet: count the rows we can read.
      debugPrint('[SocialService] follow_counts unavailable: $e');
    }
    try {
      final followers = await _client
          .from('follows')
          .count(CountOption.exact)
          .eq('following_id', userId);
      final following = await _client
          .from('follows')
          .count(CountOption.exact)
          .eq('follower_id', userId);
      return SocialCounts(followers: followers, following: following);
    } catch (e) {
      debugPrint('[SocialService] counts error: $e');
      return SocialCounts.zero;
    }
  }

  /// Athletes who follow [userId]. Throws [SocialLoadException] on failure so
  /// callers can tell an error from a genuinely empty list.
  Future<List<AthleteProfile>> followers(String userId, {int limit = 100}) =>
      _peopleVia(userId: userId, followers: true, limit: limit);

  /// Athletes [userId] follows. Throws [SocialLoadException] on failure.
  Future<List<AthleteProfile>> following(String userId, {int limit = 100}) =>
      _peopleVia(userId: userId, followers: false, limit: limit);

  /// One page of a followers / following list, newest follow first. [hasMore]
  /// counts follow edges, so a hidden profile never ends the list early.
  /// Throws [SocialLoadException].
  Future<({List<AthleteProfile> people, bool hasMore})> peoplePage(
    String userId, {
    required bool followers,
    int offset = 0,
    int limit = peoplePageSize,
  }) async {
    try {
      final ids = await _peopleStore.relatedIds(
        userId,
        followers: followers,
        limit: limit,
        offset: offset,
      );
      if (ids.isEmpty) return (people: <AthleteProfile>[], hasMore: false);
      final rows = await _peopleStore.publicProfiles(ids);
      final byId = {
        for (final r in rows) r['id'] as String: AthleteProfile.fromMap(r),
      };
      return (
        people: [
          for (final id in ids)
            if (byId[id] != null) byId[id]!,
        ],
        hasMore: ids.length >= limit,
      );
    } catch (e) {
      debugPrint('[SocialService] peoplePage error: $e');
      throw SocialLoadException(e);
    }
  }

  static const peoplePageSize = 30;

  /// People in [userId]'s followers / following whose name matches [query],
  /// including ones not paged in yet (from the first 50 name matches).
  /// Throws [SocialLoadException].
  Future<List<AthleteProfile>> searchConnections(
    String userId, {
    required bool followers,
    required String query,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    try {
      final found = _publicAthletes(
        await _discoveryStore.searchPublic(q, excludeIds: {}, limit: 50),
        exclude: const {},
      );
      if (found.isEmpty) return [];
      final edges = await _discoveryStore.edgesWith(userId, [
        for (final a in found)
          if (a.id != userId) a.id,
      ]);
      final connected = {
        for (final e in edges)
          if (e.status == 'accepted')
            if (followers && e.following == userId)
              e.follower
            else if (!followers && e.follower == userId)
              e.following,
      };
      return [
        for (final a in found)
          if (connected.contains(a.id)) a,
      ];
    } catch (e) {
      debugPrint('[SocialService] searchConnections error: $e');
      throw SocialLoadException(e);
    }
  }

  Future<List<AthleteProfile>> _peopleVia({
    required String userId,
    required bool followers,
    required int limit,
  }) async {
    try {
      final ids = await _peopleStore.relatedIds(
        userId,
        followers: followers,
        limit: limit,
      );
      if (ids.isEmpty) return [];
      final rows = await _peopleStore.publicProfiles(ids);
      final byId = {
        for (final r in rows) r['id'] as String: AthleteProfile.fromMap(r),
      };
      // Keep the edge order; private athletes stay (shown with a lock).
      return [
        for (final id in ids)
          if (byId[id] != null) byId[id]!,
      ];
    } catch (e) {
      debugPrint('[SocialService] _peopleVia error: $e');
      throw SocialLoadException(e);
    }
  }

  // ── Activity feed ────────────────────────────────────────────────────────

  /// Runs by athletes the signed-in user follows, newest first.
  ///
  /// Keyset pagination: pass the `date` of the last row you already have as
  /// [before] to get the next page (rows strictly older than that instant).
  /// Returns `[]` when the user follows nobody, isn't signed in, or on error.
  Future<List<FeedRun>> fetchFriendsFeed({
    DateTime? before,
    int limit = 15,
  }) async {
    final me = _uid;
    if (me == null) return [];
    try {
      final followedIds = await _feedStore.followingIds(me);
      // The feed shows the athlete's own runs alongside the people they follow.
      final followed = {...followedIds, me};

      final runRows = await _feedStore.runsForUsers(
        followed.toList(),
        before: before,
        limit: limit,
      );
      if (runRows.isEmpty) return [];

      final visibleRows = runRows
          // Defence in depth: never surface a run whose author we don't follow,
          // even if the backend ever returns one.
          .where((r) => followed.contains(r['user_id'] as String))
          .toList();
      return await _toFeedRuns(visibleRows, me);
    } catch (e) {
      // Thrown (not []) so the Feed can tell "couldn't load" from "empty".
      debugPrint('[SocialService] fetchFriendsFeed error: $e');
      throw SocialLoadException(e);
    }
  }

  /// Joins `runs` rows with authors, photos, comment and cheer counts.
  Future<List<FeedRun>> _toFeedRuns(
    List<Map<String, dynamic>> visibleRows,
    String me,
  ) async {
    if (visibleRows.isEmpty) return [];
    final authorIds = visibleRows
        .map((r) => r['user_id'] as String)
        .toSet()
        .toList();
    final runIds = visibleRows.map((r) => (r['id'] as num).toInt()).toList();
    // Author names/avatars are enrichment only: if the lookup fails, still
    // show the runs (FeedRun falls back to "Runner" with no avatar).
    Map<String, Map<String, dynamic>> profiles;
    try {
      profiles = await _feedStore.profilesByIds(authorIds);
    } catch (e) {
      debugPrint('[SocialService] fetchFriendsFeed profiles error: $e');
      profiles = const {};
    }
    // Photos are enrichment and load alongside the counts (not after).
    Future<Map<int, List<RunPhoto>>> loadPhotos() async {
      try {
        return await _loadRunPhotos(runIds);
      } catch (e) {
        debugPrint('[SocialService] fetchFriendsFeed photos error: $e');
        return const {};
      }
    }

    final photosFuture = loadPhotos();
    final reactorsFuture = recentReactorsFor(runIds);
    final commentCounts = await _feedStore.commentCountsFor(runIds);
    final reactionCounts = await _feedStore.reactionCountsFor(runIds);
    final reactedIds = await _feedStore.reactedRunIdsFor(me, runIds);
    final photos = await photosFuture;
    final reactors = await reactorsFuture;

    return visibleRows.map((r) {
      final id = (r['id'] as num).toInt();
      return FeedRun.fromRows(
        r,
        profiles[r['user_id'] as String],
        commentCount: commentCounts[id] ?? 0,
        reactionCount: reactionCounts[id] ?? 0,
        viewerReacted: reactedIds.contains(id),
        photos: photos[id] ?? const [],
        recentReactors: reactors[id] ?? const [],
      );
    }).toList();
  }

  /// One page of [userId]'s activities for their profile (keyset: pass the
  /// last row's date as [before]). Only runs the viewer may see. Throws
  /// [SocialLoadException] on failure.
  Future<List<FeedRun>> fetchAthleteRuns(
    String userId, {
    DateTime? before,
    int limit = 10,
  }) async {
    final me = _uid;
    if (me == null) return [];
    try {
      final rows = await _profileStore.runsOf(
        userId,
        before: before,
        limit: limit,
      );
      return await _toFeedRuns(rows, me);
    } catch (e) {
      debugPrint('[SocialService] fetchAthleteRuns error: $e');
      throw SocialLoadException(e);
    }
  }

  /// The faces for "Mira and 2 others cheered": per run, up to [perRun]
  /// people who cheered most recently, never the viewer (shown as "You").
  /// Enrichment only — any failure returns an empty map. Profiles come from
  /// the `public_profiles` view.
  Future<Map<int, List<AthleteProfile>>> recentReactorsFor(
    List<int> runIds, {
    int perRun = 3,
  }) async {
    if (runIds.isEmpty) return const {};
    try {
      final me = _uid;
      final rows = await _client
          .from('activity_reactions')
          .select('run_id, user_id, created_at')
          .inFilter('run_id', runIds)
          .order('created_at', ascending: false);
      final ids = <int, List<String>>{};
      for (final r in (rows as List).cast<Map<String, dynamic>>()) {
        final uid = r['user_id'] as String;
        if (uid == me) continue;
        final list = ids.putIfAbsent((r['run_id'] as num).toInt(), () => []);
        if (list.length < perRun && !list.contains(uid)) list.add(uid);
      }
      final profiles = await profilesFor(
        ids.values.expand((l) => l).toSet().toList(),
      );
      return {
        for (final e in ids.entries)
          e.key: [
            for (final uid in e.value)
              if (profiles[uid] != null) profiles[uid]!,
          ],
      };
    } catch (e) {
      debugPrint('[SocialService] recentReactorsFor error: $e');
      return const {};
    }
  }

  /// Everyone who cheered [runId], newest first — the "Cheers" list. The
  /// viewer is included (shown as themselves). Throws [SocialLoadException]
  /// so the sheet can say it couldn't load.
  Future<List<AthleteProfile>> reactorsOf(int runId) async {
    try {
      final rows = await _client
          .from('activity_reactions')
          .select('user_id, created_at')
          .eq('run_id', runId)
          .order('created_at', ascending: false);
      final ids = [
        for (final r in (rows as List).cast<Map<String, dynamic>>())
          r['user_id'] as String,
      ];
      final profiles = await profilesFor(ids);
      return [for (final id in ids) profiles[id] ?? AthleteProfile(id: id)];
    } catch (e) {
      debugPrint('[SocialService] reactorsOf error: $e');
      throw SocialLoadException(e);
    }
  }

  /// Reports someone else's run (a feed activity) for moderators to review.
  /// Never throws. The database rejects reports on your own runs and on runs
  /// you can't see.
  Future<ReportResult> reportRun(int runId, ReportReason reason) async {
    if (_uid == null) return ReportResult.failed;
    try {
      await _client.from('content_reports').insert({
        'target_type': 'run',
        'target_run_id': runId,
        'reason': reason.code,
      });
      return ReportResult.reported;
    } on PostgrestException catch (e) {
      if (e.code == '23505') return ReportResult.alreadyReported;
      debugPrint('[SocialService] reportRun failed: ${e.code} ${e.message}');
      return ReportResult.failed;
    } catch (e) {
      debugPrint('[SocialService] reportRun failed: $e');
      return ReportResult.failed;
    }
  }

  // ── Comments ─────────────────────────────────────────────────────────────

  /// All comments on [runId], oldest first, each carrying the commenter's
  /// display name + avatar. Throws [SocialLoadException] on failure, so the
  /// sheet can tell "no comments" from "couldn't load".
  Future<List<ActivityComment>> loadComments(int runId) async {
    try {
      final rows = await _client
          .from('activity_comments')
          .select('id, run_id, user_id, comment, created_at')
          .eq('run_id', runId)
          .order('created_at', ascending: true);
      final list = (rows as List).cast<Map<String, dynamic>>();
      if (list.isEmpty) return [];
      final ids = list.map((r) => r['user_id'] as String).toSet().toList();
      final profiles = await _feedStore.profilesByIds(ids);
      return list
          .map((r) => ActivityComment.fromRows(r, profiles[r['user_id']]))
          .toList();
    } catch (e) {
      debugPrint('[SocialService] loadComments error: $e');
      throw SocialLoadException(e);
    }
  }

  /// Like [loadComments], but `[]` on error or when the run isn't visible.
  Future<List<ActivityComment>> fetchComments(int runId) async {
    try {
      return await loadComments(runId);
    } on SocialLoadException {
      return [];
    }
  }

  /// Reports someone else's comment for moderators to review. Never throws.
  /// The database rejects reports on your own comments and ones you can't see.
  Future<ReportResult> reportComment(
    String commentId,
    ReportReason reason,
  ) async {
    if (_uid == null) return ReportResult.failed;
    try {
      await _client.from('content_reports').insert({
        'target_type': 'comment',
        'target_id': commentId,
        'reason': reason.code,
      });
      Analytics.capture(
        'comment_reported',
        properties: {'reason': reason.code},
      );
      return ReportResult.reported;
    } on PostgrestException catch (e) {
      if (e.code == '23505') return ReportResult.alreadyReported;
      debugPrint('[SocialService] reportComment failed: ${e.code}');
      return ReportResult.failed;
    } catch (e) {
      debugPrint('[SocialService] reportComment failed: $e');
      return ReportResult.failed;
    }
  }

  /// Inserts a comment as the signed-in user and returns the created row
  /// (with commenter identity filled in), or `null` on failure / empty text.
  Future<ActivityComment?> postComment(int runId, String comment) async {
    final text = comment.trim();
    if (text.isEmpty) return null;
    try {
      final me = _uid;
      if (me == null) return null;
      final row = await _client
          .from('activity_comments')
          .insert({'run_id': runId, 'user_id': me, 'comment': text})
          .select('id, run_id, user_id, comment, created_at')
          .single();
      final profiles = await _feedStore.profilesByIds([me]);
      Analytics.capture('run_commented', properties: {'run_id': runId});
      return ActivityComment.fromRows(row, profiles[me]);
    } catch (e) {
      debugPrint('[SocialService] postComment error: $e');
      return null;
    }
  }

  /// Deletes [commentId] — the RLS policy only allows deleting your own, so
  /// this is a no-op (returns false) against anyone else's comment.
  Future<bool> deleteComment(String commentId) async {
    try {
      final me = _uid;
      if (me == null) return false;
      await _client
          .from('activity_comments')
          .delete()
          .eq('id', commentId)
          .eq('user_id', me);
      Analytics.capture(
        'comment_deleted',
        properties: {'comment_id': commentId},
      );
      return true;
    } catch (e) {
      debugPrint('[SocialService] deleteComment error: $e');
      return false;
    }
  }

  // ── Reactions ("cheers") ─────────────────────────────────────────────────

  /// Toggles the signed-in user's reaction on [runId]. Pass the UI's current
  /// (pre-toggle) state as [currentlyReacted]. Returns the resulting state
  /// (`true` = now reacted) on success, or `null` on failure — the caller
  /// should roll its optimistic update back on `null`.
  Future<bool?> toggleReaction(
    int runId, {
    required bool currentlyReacted,
  }) async {
    try {
      final me = _uid;
      if (me == null) return null;
      if (currentlyReacted) {
        await _client
            .from('activity_reactions')
            .delete()
            .eq('run_id', runId)
            .eq('user_id', me);
        Analytics.capture('run_unreacted', properties: {'run_id': runId});
        return false;
      }
      await _client
          .from('activity_reactions')
          .upsert(
            {'run_id': runId, 'user_id': me},
            onConflict: 'run_id,user_id',
            ignoreDuplicates: true,
          );
      Analytics.capture('run_reacted', properties: {'run_id': runId});
      return true;
    } catch (e) {
      debugPrint('[SocialService] toggleReaction error: $e');
      return null;
    }
  }

  /// Live reaction count for one run — used when a card/screen doesn't already
  /// carry a batch-loaded count.
  Future<int> reactionCount(int runId) async {
    try {
      return await _client
          .from('activity_reactions')
          .count(CountOption.exact)
          .eq('run_id', runId);
    } catch (e) {
      debugPrint('[SocialService] reactionCount error: $e');
      return 0;
    }
  }

  /// Whether the signed-in user has already reacted to [runId].
  Future<bool> hasReacted(int runId) async {
    try {
      final me = _uid;
      if (me == null) return false;
      final row = await _client
          .from('activity_reactions')
          .select('id')
          .eq('run_id', runId)
          .eq('user_id', me)
          .maybeSingle();
      return row != null;
    } catch (e) {
      debugPrint('[SocialService] hasReacted error: $e');
      return false;
    }
  }
}
