import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/throttle.dart';

const ThrottleState<String> idle = (lastSentMs: null, pending: null);

/// Drives [throttle] like RoomClient does: each event at its time, and a wake
/// call (event null) at every wakeAtMs before the next event. Returns the
/// sends as (time, value).
List<(int, String)> run(List<(int, String)> events) {
  var s = idle;
  int? wake;
  final sent = <(int, String)>[];
  var steps = 0;
  void step(String? e, int now) {
    // A wake that never sends would loop forever; fail instead of hanging.
    if (++steps > 10 * events.length + 10) fail('throttle never settles');
    final r = throttle(s, e, now);
    s = r.state;
    if (r.sendNow != null) sent.add((now, r.sendNow!));
    wake = r.wakeAtMs;
  }

  for (final (t, e) in events) {
    while (wake != null && wake! < t) {
      step(null, wake!);
    }
    step(e, t);
  }
  while (wake != null) {
    step(null, wake!);
  }
  return sent;
}

void main() {
  test('first event is sent at once (NFR-1, D7)', () {
    final r = throttle(idle, 'a', 1000);
    expect(r.sendNow, 'a');
    expect(r.wakeAtMs, isNull);
    expect(r.state, (lastSentMs: 1000, pending: null));
  });

  test('no event and nothing pending -> nothing sent, no wake (pointer still, '
      'FR-8)', () {
    final r = throttle(idle, null, 1000);
    expect(r.sendNow, isNull);
    expect(r.wakeAtMs, isNull);
    final after = throttle(throttle(idle, 'a', 0).state, null, 500);
    expect(after.sendNow, isNull);
    expect(after.wakeAtMs, isNull);
  });

  test('events within 50 ms are held; only the latest is sent at lastSent + 50 '
      '(FR-8, FR-19)', () {
    var r = throttle(idle, 'a', 1000);
    r = throttle(r.state, 'b', 1010);
    expect(r.sendNow, isNull);
    expect(r.wakeAtMs, 1050);
    r = throttle(r.state, 'c', 1049);
    expect(r.sendNow, isNull);
    expect(r.wakeAtMs, 1050);
    r = throttle(r.state, null, 1050);
    expect(r.sendNow, 'c');
    expect(r.wakeAtMs, isNull);
    expect(r.state, (lastSentMs: 1050, pending: null));
  });

  test('an early wake keeps waiting', () {
    var r = throttle(throttle(idle, 'a', 1000).state, 'b', 1010);
    r = throttle(r.state, null, 1049);
    expect(r.sendNow, isNull);
    expect(r.wakeAtMs, 1050);
  });

  test('an event 50 ms or more after the last send goes out at once', () {
    final s = throttle(idle, 'a', 1000).state;
    expect(throttle(s, 'b', 1050).sendNow, 'b');
    expect(throttle(s, 'b', 1049).sendNow, isNull);
  });

  test('hide waits for the spacing and replaces a pending position (FR-8, '
      'FR-12, FR-19)', () {
    expect(run([(0, 'p1'), (10, 'p2'), (20, 'hide')]), [
      (0, 'p1'),
      (50, 'hide'),
    ]);
  });

  test('fast move that stops right after a send: the final position still '
      'arrives within 50 ms (FR-19)', () {
    expect(run([(0, 'p1'), (50, 'p2'), (51, 'p3')]), [
      (0, 'p1'),
      (50, 'p2'),
      (100, 'p3'),
    ]);
  });

  test('random event streams: never two sends < 50 ms apart, the last event '
      'is always sent within 50 ms, and every send is the latest event', () {
    final random = Random(1);
    for (var round = 0; round < 200; round++) {
      final events = <(int, String)>[];
      var t = random.nextInt(1000);
      for (var i = 0; i < 1 + random.nextInt(40); i++) {
        t += 1 + random.nextInt(random.nextBool() ? 8 : 120);
        events.add((t, 'e$i'));
      }
      final sent = run(events);
      for (var i = 1; i < sent.length; i++) {
        expect(sent[i].$1 - sent[i - 1].$1, greaterThanOrEqualTo(50));
      }
      final (lastT, lastE) = events.last;
      expect(sent.last.$2, lastE);
      expect(sent.last.$1 - lastT, inInclusiveRange(0, 50));
      for (final (st, se) in sent) {
        final latest = events.lastWhere((e) => e.$1 <= st);
        expect(se, latest.$2);
      }
    }
  });
}
