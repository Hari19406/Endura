/// SerialRefresh — Home's reload gate: no overlapping loads, no dropped
/// refresh requests, no retry loop.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/utils/refreshable.dart';

/// A load whose completion each test controls.
class _Loads {
  int started = 0;
  int running = 0;
  int maxConcurrent = 0;
  final _gates = <Completer<void>>[];

  Future<void> call() {
    started++;
    running++;
    if (running > maxConcurrent) maxConcurrent = running;
    final c = Completer<void>();
    _gates.add(c);
    return c.future.whenComplete(() => running--);
  }

  /// Finish the oldest unfinished load, optionally with an error.
  Future<void> finishNext({Object? error}) async {
    final c = _gates.removeAt(0);
    error == null ? c.complete() : c.completeError(error);
    await pumpEventQueue();
  }
}

void main() {
  test('a single request runs one load', () async {
    final loads = _Loads();
    final gate = SerialRefresh(loads.call);
    final done = gate.request();
    await pumpEventQueue();
    expect(loads.started, 1);
    expect(gate.isRunning, isTrue);
    await loads.finishNext();
    await done;
    expect(gate.isRunning, isFalse);
    expect(loads.started, 1);
  });

  test('a request during an active load triggers exactly one more load '
      'after the first finishes', () async {
    final loads = _Loads();
    final gate = SerialRefresh(loads.call);
    final first = gate.request();
    await pumpEventQueue();

    final second = gate.request(); // e.g. run completed mid-load
    await pumpEventQueue();
    expect(loads.started, 1, reason: 'no overlap');

    await loads.finishNext();
    expect(loads.started, 2, reason: 'pending refresh processed');

    await loads.finishNext();
    await Future.wait([first, second]);
    expect(loads.started, 2);
    expect(gate.isRunning, isFalse);
  });

  test('many requests during one load coalesce and never overlap', () async {
    final loads = _Loads();
    final gate = SerialRefresh(loads.call);
    gate.request();
    await pumpEventQueue();
    for (var i = 0; i < 5; i++) {
      gate.request();
    }
    await loads.finishNext();
    await loads.finishNext();
    expect(loads.started, 2);
    expect(loads.maxConcurrent, 1);
    expect(gate.isRunning, isFalse);
  });

  test('no retry loop: without new requests nothing more runs', () async {
    final loads = _Loads();
    final gate = SerialRefresh(loads.call);
    gate.request();
    await pumpEventQueue();
    await loads.finishNext();
    await pumpEventQueue();
    expect(loads.started, 1);
    expect(gate.isRunning, isFalse);
  });

  test('a request made synchronously inside the load is queued, '
      'not run concurrently', () async {
    late SerialRefresh gate;
    var started = 0;
    var running = 0;
    var maxConcurrent = 0;
    final gates = <Completer<void>>[];
    gate = SerialRefresh(() {
      started++;
      running++;
      if (running > maxConcurrent) maxConcurrent = running;
      if (started == 1) gate.request(); // re-entrant, before any await
      final c = Completer<void>();
      gates.add(c);
      return c.future.whenComplete(() => running--);
    });
    gate.request();
    await pumpEventQueue();
    expect(started, 1);
    gates.removeAt(0).complete();
    await pumpEventQueue();
    expect(started, 2);
    gates.removeAt(0).complete();
    await pumpEventQueue();
    expect(maxConcurrent, 1);
    expect(gate.isRunning, isFalse);
  });

  test('a failing load does not wedge the gate', () async {
    final loads = _Loads();
    final gate = SerialRefresh(loads.call);
    final first = gate.request();
    await pumpEventQueue();
    gate.request();
    await loads.finishNext(error: StateError('network'));
    expect(loads.started, 2, reason: 'pending request still honoured');
    await loads.finishNext();
    await first;
    expect(gate.isRunning, isFalse);

    gate.request();
    await pumpEventQueue();
    expect(loads.started, 3, reason: 'gate usable after a failure');
    await loads.finishNext();
  });
}
