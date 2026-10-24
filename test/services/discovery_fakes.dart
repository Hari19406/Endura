/// In-memory follow graph + public profiles for athlete-discovery tests.
/// One [DiscoveryWorld] backs both the [FollowStore] (writes) and the
/// [DiscoveryStore] (reads), so a follow is visible to the next read.
library;

import 'package:run_app/services/social_service.dart';

class DiscoveryWorld {
  /// `public_profiles`-shaped rows by id.
  final Map<String, Map<String, dynamic>> profiles = {};

  /// (follower, following) edges.
  final Set<(String, String)> edges = {};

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
}

class FakeFollowStore implements FollowStore {
  FakeFollowStore(this.world);
  final DiscoveryWorld world;

  /// When set, every write throws (network / RLS failure).
  bool failWrites = false;
  int writes = 0;

  @override
  Future<bool> exists(String followerId, String followingId) async =>
      world.edges.contains((followerId, followingId));

  @override
  Future<void> add(String followerId, String followingId) async {
    writes++;
    if (failWrites) throw Exception('insert rejected');
    world.follow(followerId, followingId);
  }

  @override
  Future<void> remove(String followerId, String followingId) async {
    writes++;
    if (failWrites) throw Exception('delete rejected');
    world.edges.remove((followerId, followingId));
  }

  @override
  Future<Set<String>> followerIdsAmong(
    String meId,
    List<String> candidateFollowerIds,
  ) async => {
    for (final (f, t) in world.edges)
      if (t == meId && candidateFollowerIds.contains(f)) f,
  };
}

class FakeDiscoveryStore implements DiscoveryStore {
  FakeDiscoveryStore(this.world);
  final DiscoveryWorld world;

  bool failSearch = false;
  bool failSuggest = false;
  bool failEdges = false;

  int searchCalls = 0;
  int suggestCalls = 0;
  int edgeCalls = 0;
  int followingCalls = 0;

  Iterable<Map<String, dynamic>> _visible(Set<String> exclude) =>
      world.profiles.values.where(
        (p) =>
            p['is_public'] == true &&
            p['display_name'] != null &&
            !exclude.contains(p['id']),
      );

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
    return {
      for (final (f, t) in world.edges)
        if (f == me) t,
    }.take(limit).toSet();
  }

  @override
  Future<List<({String follower, String following})>> edgesWith(
    String me,
    List<String> ids,
  ) async {
    edgeCalls++;
    if (failEdges) throw Exception('edges failed');
    return [
      for (final (f, t) in world.edges)
        if ((f == me && ids.contains(t)) || (t == me && ids.contains(f)))
          (follower: f, following: t),
    ];
  }
}
