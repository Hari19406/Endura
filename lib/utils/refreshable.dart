import 'dart:async';

abstract class Refreshable {
  void loadData();
}

/// Serialises a screen's reloads so they never overlap and are never lost.
///
/// [request] starts a load when none is running. A request that arrives
/// while a load is running is recorded, and exactly one follow-up load runs
/// after the current one finishes — however many requests arrived meanwhile
/// (they coalesce). Follow-ups only happen in response to real requests, so
/// there is no retry loop. The returned future completes when the load (and
/// any follow-up it absorbed) has finished.
class SerialRefresh {
  SerialRefresh(this._load);

  final Future<void> Function() _load;

  Future<void>? _active;
  bool _pending = false;

  /// True while a load (or its follow-up) is in progress.
  bool get isRunning => _active != null;

  Future<void> request() {
    final active = _active;
    if (active != null) {
      _pending = true;
      return active;
    }
    // Mark active *before* the load starts, so a request made synchronously
    // from inside the load is queued rather than starting a second one.
    final done = Completer<void>();
    _active = done.future;
    unawaited(_drain(done));
    return done.future;
  }

  Future<void> _drain(Completer<void> done) async {
    do {
      _pending = false;
      try {
        await _load();
      } catch (_) {
        // A failed load must not wedge the gate; the caller logs its own
        // errors. A pending request still gets its follow-up.
      }
    } while (_pending);
    // Same synchronous step as the final _pending check — no window for a
    // request to slip in between and be dropped.
    _active = null;
    done.complete();
  }
}
