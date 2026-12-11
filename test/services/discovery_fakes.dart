/// In-memory follow graph + public profiles for athlete-discovery tests.
/// One [DiscoveryWorld] backs both the [FollowStore] (writes) and the
/// [DiscoveryStore] (reads), so a follow is visible to the next read.
library;

import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/services/social_service.dart';

class DiscoveryWorld {
  /// `public_profiles`-shaped rows by id.
  final Map<String, Map<String, dynamic>> profiles = {};

  /// (follower, following) edges — accepted follows.
  final Set<(String, String)> edges = {};

  /// (follower, following) pending requests to private athletes.
  final Set<(String, String)> pending = {};

  void addProfile(
    String id,
    String? name, {
    int runs = 0,
    bool isPublic = true,
    String? city,
  }) => profiles[id] = {
    'id': id,
    'display_name': name,
    'is_public': isPublic,
    'total_runs': runs,
    'city': ?city,
  };

  void follow(String follower, String following) =>
      edges.add((follower, following));

  /// What the server does on insert: a private target gets a request.
  String insertFollow(String follower, String following) {
    final private = profiles[following]?['is_public'] == false;
    if (edges.contains((follower, following))) return 'accepted';
    if (private) {
      pending.add((follower, following));
      return 'pending';
    }
    edges.add((follower, following));
    return 'accepted';
  }
}

class FakeFollowStore implements FollowStore {
  FakeFollowStore(this.world);
  final DiscoveryWorld world;

  /// When set, every write throws (network / RLS failure).
  bool failWrites = false;
  int writes = 0;

  @override
  Future<String?> status(String followerId, String followingId) async =>
      world.edges.contains((followerId, followingId))
      ? 'accepted'
      : world.pending.contains((followerId, followingId))
      ? 'pending'
      : null;

  @override
  Future<String?> add(String followerId, String followingId) async {
    writes++;
    if (failWrites) throw Exception('insert rejected');
    return world.insertFollow(followerId, followingId);
  }

  @override
  Future<void> remove(String followerId, String followingId) async {
    writes++;
    if (failWrites) throw Exception('delete rejected');
    world.edges.remove((followerId, followingId));
    world.pending.remove((followerId, followingId));
  }

  @override
  Future<void> accept(String followerId, String followingId) async {
    writes++;
    if (failWrites) throw Exception('update rejected');
    if (world.pending.remove((followerId, followingId))) {
      world.edges.add((followerId, followingId));
    }
  }

  @override
  Future<List<String>> pendingFollowerIds(String meId) async => [
    for (final (f, t) in world.pending)
      if (t == meId) f,
  ];

  @override
  Future<Set<String>> followerIdsAmong(
    String meId,
    List<String> candidateFollowerIds,
  ) async => {
    for (final (f, t) in world.edges)
      if (t == meId && candidateFollowerIds.contains(f)) f,
  };
}

/// `public_profiles` reads over the same world (follow-request lists).
class FakePeopleStore implements PeopleStore {
  FakePeopleStore(this.world);
  final DiscoveryWorld world;

  @override
  Future<List<String>> relatedIds(
    String userId, {
    required bool followers,
    required int limit,
    int offset = 0,
  }) async => [
    for (final (f, t) in world.edges)
      if (followers ? t == userId : f == userId) followers ? f : t,
  ].skip(offset).take(limit).toList();

  @override
  Future<List<Map<String, dynamic>>> publicProfiles(List<String> ids) async => [
    for (final id in ids)
      if (world.profiles[id] != null) world.profiles[id]!,
  ];
}

class FakeDiscoveryStore implements DiscoveryStore {
  FakeDiscoveryStore(this.world);
  final DiscoveryWorld world;

  bool failSearch = false;
  bool failSuggest = false;
  bool failEdges = false;

  /// Fails only the friends-of-friends / city reads (one section).
  bool failMutual = false;
  bool failNearby = false;

  int searchCalls = 0;
  int suggestCalls = 0;
  int edgeCalls = 0;
  int followingCalls = 0;

  /// Like `public_profiles`: every named athlete, private ones included.
  Iterable<Map<String, dynamic>> _visible(Set<String> exclude) => world
      .profiles
      .values
      .where((p) => p['display_name'] != null && !exclude.contains(p['id']));

  @override
  Future<List<Map<String, dynamic>>> searchPublic(
    String query, {
    required Set<String> excludeIds,
    required int limit,
  }) async {
    searchCalls++;
    if (failSearch) throw Exception('search failed');
    final q = query.toLowerCase();
    return _visible(excludeIds)
        .where((p) => (p['display_name'] as String).toLowerCase().contains(q))
        .take(limit)
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> mostActivePublic({
    required Set<String> excludeIds,
    required int limit,
  }) async {
    suggestCalls++;
    if (failSuggest) throw Exception('suggest failed');
    final rows = _visible(excludeIds).toList()
      ..sort(
        (a, b) => (b['total_runs'] as int).compareTo(a['total_runs'] as int),
      );
    return rows.take(limit).toList();
  }

  @override
  Future<Set<String>> followingIds(String me, {required int limit}) async {
    followingCalls++;
    if (failSuggest) throw Exception('suggest failed');
    // Pending requests too: never suggest someone you've already requested.
    return {
      for (final (f, t) in world.edges)
        if (f == me) t,
      for (final (f, t) in world.pending)
        if (f == me) t,
    }.take(limit).toSet();
  }

  @override
  Future<List<({String follower, String following, String status})>> edgesWith(
    String me,
    List<String> ids,
  ) async {
    edgeCalls++;
    if (failEdges) throw Exception('edges failed');
    bool near(String f, String t) =>
        (f == me && ids.contains(t)) || (t == me && ids.contains(f));
    return [
      for (final (f, t) in world.edges)
        if (near(f, t)) (follower: f, following: t, status: 'accepted'),
      for (final (f, t) in world.pending)
        if (near(f, t)) (follower: f, following: t, status: 'pending'),
    ];
  }

  @override
  Future<Set<String>> followerIds(String me, {required int limit}) async => {
    for (final (f, t) in world.edges)
      if (t == me) f,
  }.take(limit).toSet();

  @override
  Future<List<(String, String)>> acceptedEdgesFrom(
    List<String> followerIds, {
    required int limit,
  }) async {
    if (failMutual) throw Exception('mutual failed');
    return [
      for (final e in world.edges)
        if (followerIds.contains(e.$1)) e,
    ].take(limit).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> profilesByIds(List<String> ids) async => [
    for (final id in ids)
      if (world.profiles[id] != null) world.profiles[id]!,
  ];

  @override
  Future<List<Map<String, dynamic>>> inCity(
    String city, {
    required Set<String> excludeIds,
    required int limit,
  }) async {
    if (failNearby) throw Exception('nearby failed');
    final rows =
        _visible(excludeIds)
            .where(
              (p) =>
                  (p['city'] as String?)?.toLowerCase() == city.toLowerCase(),
            )
            .toList()
          ..sort(
            (a, b) =>
                (b['total_runs'] as int).compareTo(a['total_runs'] as int),
          );
    return rows.take(limit).toList();
  }
}

/// Counts, one athlete's runs and the block list over the same world.
class FakeProfileStore implements ProfileStore {
  FakeProfileStore(this.world);
  final DiscoveryWorld world;

  /// (blocker, blocked).
  final List<(String, String)> blocks = [];
  final List<Map<String, dynamic>> runs = [];
  final List<(String, String)> reports = [];

  bool failCounts = false;
  bool failRuns = false;
  bool failBlock = false;

  @override
  Future<SocialCounts> followCounts(String userId) async {
    if (failCounts) throw Exception('counts failed');
    return SocialCounts(
      followers: world.edges.where((e) => e.$2 == userId).length,
      following: world.edges.where((e) => e.$1 == userId).length,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> runsOf(
    String userId, {
    DateTime? before,
    required int limit,
  }) async {
    if (failRuns) throw Exception('runs failed');
    return runs
        .where(
          (r) =>
              r['user_id'] == userId &&
              (before == null ||
                  DateTime.parse(r['date'] as String).isBefore(before)),
        )
        .take(limit)
        .toList();
  }

  @override
  Future<List<String>> blockedIds(String me) async => [
    for (final (a, b) in blocks.reversed)
      if (a == me) b,
  ];

  @override
  Future<void> block(String me, String targetId) async {
    if (failBlock) throw Exception('block failed');
    blocks.add((me, targetId));
    world.edges
      ..remove((me, targetId))
      ..remove((targetId, me));
  }

  @override
  Future<void> unblock(String me, String targetId) async {
    if (failBlock) throw Exception('unblock failed');
    blocks.remove((me, targetId));
  }

  @override
  Future<void> reportAthlete(String targetId, String reason) async =>
      reports.add((targetId, reason));
}
