import 'dart:convert';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:tandem/room_client.dart';
import 'package:tandem/room_state.dart';
import 'package:tandem/stretches.dart';
import 'package:tandem/strokes.dart';

/// The version every Harness tab states; the fake server's `welcome` states
/// it too (005 FR-36).
const tabVersion = 'v1';
const welcome = '{"type":"welcome","color":2,"version":"$tabVersion"}';
const full = '{"type":"full"}';
const ping = '{"type":"ping"}';
String welcomeColor(int c) =>
    '{"type":"welcome","color":$c,"version":"$tabVersion"}';
String cursor(int c, double x, double y) =>
    '{"type":"cursor","color":$c,"x":$x,"y":$y}';

// Server stroke messages (spec 002 plan: Protocol).
String sStart(int n, int c, num w, List<num> p) => jsonEncode({
  'type': 'start',
  'stroke': n,
  'color': c,
  'width': w,
  'points': p,
});
String sPoints(int n, List<num> p) =>
    jsonEncode({'type': 'points', 'stroke': n, 'points': p});
String sEnd(int n) => '{"type":"end","stroke":$n}';
String sAccepted(int n) => '{"type":"accepted","stroke":$n}';
const sRefused = '{"type":"refused"}';

// Keyed joins (004 plan: Protocol): `welcome` names the room life; `ready`
// ends the board, with the stroke the server cut and its applied points.
String welcomeIn(int life, [int color = 2]) =>
    '{"type":"welcome","color":$color,"life":$life,"version":"$tabVersion"}';
String ready([int? stroke, int? count]) =>
    jsonEncode({'type': 'ready', 'stroke': ?stroke, 'count': ?count});

// Saved boards (006 plan: Protocol): `welcome` also says whether saving fails
// and names the room's latest reading; `ready` says which of the tab's starts
// were saved when the room was brought back.
String welcomeSaved(int life, int wake, {bool unsaved = false}) => jsonEncode({
  'type': 'welcome',
  'color': 2,
  'life': life,
  'version': tabVersion,
  'wake': wake,
  'unsaved': unsaved,
});
String readySaved({int? cut, int? count, int? first, List<int>? saved}) =>
    jsonEncode({
      'type': 'ready',
      'stroke': ?cut,
      'count': ?count,
      'first': ?first,
      'saved': ?saved,
    });
const savingFails = '{"type":"saving","unsaved":true}';
const savingWorks = '{"type":"saving","unsaved":false}';
const unreadable = '{"type":"unreadable"}';

// Client stroke messages as they reach the wire.
String cStart(num x, num y, {int color = 2, double width = 4}) =>
    '{"color":$color,"points":[${x.toDouble()},${y.toDouble()}],'
    '"type":"start","width":$width}';
String cPoints(List<num> p) =>
    '{"points":[${p.map((v) => v.toDouble()).join(',')}],"type":"points"}';
const cEnd = '{"type":"end"}';
// Spec 005 FR-22: a whole removal per identity, "" in parts.
String cErase(List<int> ns) =>
    '{"parts":[${ns.map((_) => '""').join(',')}],'
    '"strokes":[${ns.join(',')}],"type":"erase"}';

/// Strokes as comparable values: [number, local, color, width, points, done].
List<List<Object?>> view(Board b) => [
  for (final s in b.strokes)
    [s.number, s.local, s.color, s.width, s.points, s.done],
];

/// One join attempt seen by the fake server: the `connect` arguments, when it
/// started, its socket, what reached the server side on it, and whether the
/// client closed it.
class Attempt {
  Attempt(this.conn, this.seen, this.wake, this.atMs);
  final int conn, seen, wake, atMs;
  final controller = StreamChannelController<dynamic>();
  final sent = <String>[];
  var closed = false;
}

/// The server can't be reached: the socket fails at once (004 FR-5).
void unreachable(Attempt a) => a.controller.foreign.sink
  ..addError('unreachable')
  ..close();

/// Keeps the current connection alive (a ping every 20 s) for [ms].
void stay(Harness h, int ms) {
  for (var left = ms; left > 0; left -= 20000) {
    h.receive(ping);
    h.elapseMs(min(20000, left));
  }
}

/// A RoomClient whose `connect` gives one fake socket per attempt, under
/// fake time (004 plan D8). [sent] records what reached the server side on
/// any attempt, with the fake time it arrived; [onConnect], if set, acts on
/// each new attempt (for example [unreachable]).
class Harness {
  Harness(this.async, {this.onConnect}) {
    client = RoomClient(_connect, now, tabVersion);
    async.flushMicrotasks();
  }

  final FakeAsync async;
  void Function(Attempt)? onConnect;
  final attempts = <Attempt>[];
  final sent = <(int, String)>[];
  late final RoomClient client;
  var _clockCalls = 0;

  StreamChannel<dynamic> _connect(int conn, int seen, int wake) {
    final a = Attempt(conn, seen, wake, async.elapsed.inMilliseconds);
    attempts.add(a);
    a.controller.foreign.stream.listen((m) {
      a.sent.add(m as String);
      sent.add((now(), m));
    }, onDone: () => a.closed = true);
    onConnect?.call(a);
    return a.controller.local;
  }

  int now() {
    // A timer that keeps re-arming at the same instant would hang elapse();
    // fail instead.
    if (++_clockCalls > 20000) fail('RoomClient never settles');
    return async.elapsed.inMilliseconds;
  }

  /// The current (last) attempt's socket.
  StreamChannelController<dynamic> get controller =>
      attempts.last.controller;
  bool get closed => attempts.last.closed;
  List<int> get startsMs => [for (final a in attempts) a.atMs];

  Status get status => client.state.value.status;
  Board get board => client.board.value;
  List<String> get sentMessages => [for (final (_, m) in sent) m];

  void receive(Object raw) => receiveOn(attempts.last, raw);

  void receiveOn(Attempt a, Object raw) {
    a.controller.foreign.sink.add(raw);
    async.flushMicrotasks();
  }

  /// The current connection drops (an error on the socket).
  void lose() {
    controller.foreign.sink.addError('reset');
    async.flushMicrotasks();
  }

  // Records compare maps by identity, so check the fields one by one.
  void expectState(Status status, Map<int, Offset> cursors) {
    expect(client.state.value.status, status);
    expect(client.state.value.cursors, cursors);
  }

  void elapseMs(int ms) => async.elapse(Duration(milliseconds: ms));
}

/// A [Harness] on a computer that sleeps: its clock moves on by [sleptMs]
/// while no timer runs.
class SleepyHarness extends Harness {
  SleepyHarness(super.async);
  var sleptMs = 0;

  @override
  int now() => super.now() + sleptMs;
}

void main() {
  test('welcome -> Connected, nothing sent (FR-6)', () {
    fakeAsync((async) {
      final h = Harness(async);
      expect(h.status, Status.connecting);
      h.receive(welcome);
      expect(h.status, Status.connected);
      expect(h.sent, isEmpty);
      expect(h.closed, isFalse);
    });
  });

  test('full -> room-full, channel closed, no more attempts (FR-4, FR-20; 004 '
      'FR-5, FR-6)', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(full);
      expect(h.status, Status.roomFull);
      expect(h.closed, isTrue);
      h.elapseMs(3600000);
      expect(h.status, Status.roomFull);
      expect(h.attempts, hasLength(1));
      expect(h.sent, isEmpty);
    });
  });

  group('attempts and retrying (004)', () {
    /// Every status the client shows from now on.
    List<Status> statuses(Harness h) {
      final seen = <Status>[];
      h.client.state.addListener(() => seen.add(h.status));
      return seen;
    }

    for (final (String name, void Function(Attempt) fail) in [
      ('error', unreachable),
      ('done', (Attempt a) => a.controller.foreign.sink.close()),
    ]) {
      test('a first join failing by $name keeps Connecting, closes its '
          'channel and retries 1 s later; still trying after 1 hour, at FR-2 '
          'pace, never another status, no startup deadline (FR-5, FR-6, Q1, '
          'Q19)', () {
        fakeAsync((async) {
          final h = Harness(async, onConnect: fail);
          final shown = statuses(h);
          expect(h.status, Status.connecting);
          expect(h.startsMs, [0]);
          expect(h.attempts.single.closed, isTrue);
          h.elapseMs(999);
          expect(h.startsMs, [0]);
          h.elapseMs(1);
          expect(h.startsMs, [0, 1000]);
          h.elapseMs(3600000 - 1000);
          // The run started with the first attempt: 1 s apart while the
          // previous attempt started less than 5 minutes into it, then 60 s.
          expect(h.startsMs, [
            for (var t = 0; t <= 300000; t += 1000) t,
            for (var t = 360000; t <= 3600000; t += 60000) t,
          ]);
          expect(h.attempts.every((a) => a.closed), isTrue);
          expect(shown, isEmpty);
          expect(h.status, Status.connecting);
          expect(h.sent, isEmpty);
          // The server is back: the next attempt gets in.
          h.onConnect = null;
          h.elapseMs(60000);
          h.receive(welcome);
          expect(h.status, Status.connected);
          expect(shown, [Status.connected]);
        });
      });
    }

    test('an attempt with no admission fails at exactly 10 s, its channel '
        'closed, and the next starts at once (Definitions: join attempt, '
        'FR-2)', () {
      fakeAsync((async) {
        final h = Harness(async);
        h.elapseMs(9999);
        expect(h.startsMs, [0]);
        expect(h.closed, isFalse);
        h.elapseMs(1);
        expect(h.startsMs, [0, 10000]);
        expect(h.attempts.first.closed, isTrue);
        expect(h.closed, isFalse);
        expect(h.status, Status.connecting);
        h.elapseMs(10000);
        expect(h.startsMs, [0, 10000, 20000]);
      });
    });

    test('a failed attempt\'s late welcome, full or ping is ignored, before '
        'or after the next attempt starts, and nothing is sent on it (Q33)', () {
      fakeAsync((async) {
        // Failed by an error: no current attempt until t = 1000.
        final h = Harness(
          async,
          onConnect: (a) => a.controller.foreign.sink.addError('reset'),
        );
        h.onConnect = null;
        final first = h.attempts.first;
        h.elapseMs(500);
        h.receiveOn(first, full);
        h.receiveOn(first, welcome);
        h.receiveOn(first, ping);
        expect(h.status, Status.connecting);
        h.elapseMs(500);
        expect(h.startsMs, [0, 1000]);
        // Timed out: the next attempt has started.
        h.elapseMs(10000);
        expect(h.startsMs, [0, 1000, 11000]);
        final second = h.attempts[1];
        h.receiveOn(second, full);
        h.receiveOn(second, welcome);
        h.receiveOn(second, ping);
        expect(h.status, Status.connecting);
        expect(h.attempts, hasLength(3));
        h.receive(welcomeColor(7));
        expect(h.status, Status.connected);
        expect(h.board.color, 7);
        // Late answers after the admission change nothing either.
        h.receiveOn(first, full);
        h.receiveOn(second, welcomeColor(3));
        h.client.pointer(const Offset(1, 1));
        h.receive(ping);
        expect((h.status, h.board.color), (Status.connected, 7));
        expect(first.sent, isEmpty);
        expect(second.sent, isEmpty);
        expect(h.attempts.last.sent, [
          '{"type":"cursor","x":1.0,"y":1.0}',
          '{"type":"pong"}',
        ]);
        expect(first.closed && second.closed, isTrue);
      });
    });

    for (final failed in [1, 3]) {
      test('full on the current attempt while Connecting, after $failed failed '
          'attempts -> room-full, channel closed, no more attempts (FR-5, '
          'Q28)', () {
        fakeAsync((async) {
          final h = Harness(async, onConnect: unreachable);
          h.elapseMs(1000 * (failed - 1));
          expect(h.attempts, hasLength(failed));
          h.onConnect = null;
          h.elapseMs(1000);
          h.receive(full);
          expect(h.status, Status.roomFull);
          expect(h.closed, isTrue);
          h.elapseMs(3600000);
          expect(h.attempts, hasLength(failed + 1));
          expect(h.status, Status.roomFull);
        });
      });
    }

    test('full while Reconnecting -> still Reconnecting, that attempt closed, '
        'the next >= 1 s after it started (FR-4)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.elapseMs(1000);
        h.lose();
        expect(h.startsMs, [0, 1000]);
        h.elapseMs(200);
        h.receive(full);
        expect(h.status, Status.reconnecting);
        expect(h.closed, isTrue);
        h.elapseMs(799);
        expect(h.startsMs, [0, 1000]);
        h.elapseMs(1);
        expect(h.startsMs, [0, 1000, 2000]);
        h.receive(welcome);
        expect(h.status, Status.connected);
      });
    });

    test('loss -> Reconnecting at once, cursors hidden, channel closed, next '
        'attempt at once; then >= 1 s apart, then 60 s apart after the run\'s '
        'first 5 minutes (FR-1, FR-2)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.receive(cursor(4, 10, 20));
        h.elapseMs(1000);
        h.onConnect = unreachable;
        h.lose();
        h.expectState(Status.reconnecting, {});
        expect(h.attempts.first.closed, isTrue);
        h.elapseMs(500000);
        expect(h.startsMs, [
          0,
          for (var t = 1000; t <= 301000; t += 1000) t,
          361000,
          421000,
          481000,
        ]);
        expect(h.status, Status.reconnecting);
      });
    });

    test('the run is kept across a readmission lost within 5 minutes: after '
        'the run\'s first 5 minutes the next attempt waits 60 s from the '
        'previous start (FR-2, Q24)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.onConnect = unreachable;
        h.lose(); // run starts at 0
        h.elapseMs(419999);
        h.onConnect = null;
        h.elapseMs(1); // attempt at 420000
        expect(h.startsMs.last, 420000);
        h.receive(welcome);
        h.elapseMs(10000);
        h.lose(); // Connected 10 s: the same run, in its slow phase
        expect(h.startsMs.last, 420000);
        h.elapseMs(49999);
        expect(h.startsMs.last, 420000);
        h.elapseMs(1);
        expect(h.startsMs.last, 480000);

        // Connected 299,999 ms: the same run; an attempt failing at once
        // then waits 60 s.
        h.receive(welcome);
        stay(h, 299999);
        h.onConnect = unreachable;
        expect(h.status, Status.connected);
        h.lose(); // at 779999
        expect(h.startsMs.last, 779999);
        h.elapseMs(59999);
        expect(h.startsMs.last, 779999);
        h.elapseMs(1);
        expect(h.startsMs.last, 839999);
      });
    });

    test('the run starts over after 5 minutes Connected (FR-2, Q24)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.onConnect = unreachable;
        h.lose(); // run starts at 0
        h.elapseMs(419999);
        h.onConnect = null;
        h.elapseMs(1);
        h.receive(welcome); // admitted at 420000 (attempt started then)
        expect(h.startsMs.last, 420000);
        stay(h, 300000);
        expect(h.status, Status.connected);
        h.onConnect = unreachable;
        h.lose(); // at 720000: a new run
        expect(h.startsMs.last, 720000);
        h.elapseMs(1000);
        expect(h.startsMs.last, 721000);
      });
    });

    test('the run that started with a failed first join goes on through the '
        'first admission (Definitions: retry run)', () {
      fakeAsync((async) {
        final h = Harness(async, onConnect: unreachable);
        h.elapseMs(359999);
        h.onConnect = null;
        h.elapseMs(1); // attempt at 360000, in the slow phase
        expect(h.startsMs.last, 360000);
        h.receive(welcome);
        h.elapseMs(10000);
        h.onConnect = unreachable;
        h.lose();
        expect(h.startsMs.last, 360000);
        h.elapseMs(50000);
        expect(h.startsMs.last, 420000);
      });
    });

    test('connect gets conn 0, 1, 2 … and the answers seen so far (FR-22; plan '
        'D1)', () {
      fakeAsync((async) {
        final h = Harness(async);
        h.elapseMs(10000); // conn 0 timed out
        h.receive(welcome); // conn 1
        h.client.strokeDown(const Offset(1, 1));
        h.client.strokeUp(null);
        h.receive(sAccepted(0));
        h.elapseMs(100);
        h.client.strokeDown(const Offset(2, 2));
        h.client.strokeUp(null);
        h.receive(sAccepted(1));
        h.elapseMs(100);
        h.onConnect = unreachable;
        h.lose(); // at 10200; attempts at 11000 and 12000
        h.elapseMs(2000);
        expect([for (final a in h.attempts) (a.conn, a.seen)], [
          (0, 0),
          (1, 0),
          (2, 2),
          (3, 2),
        ]);
      });
    });
  });

  test('loss while Connected -> Reconnecting, cursors hidden, a pending '
      'cursor update never sent (FR-21; 004 FR-1, FR-10)', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(welcome);
      h.receive(cursor(1, 5, 6));
      h.client.pointer(const Offset(1, 1));
      h.elapseMs(10);
      h.client.pointer(const Offset(2, 2)); // pending until t = 50
      h.lose();
      h.expectState(Status.reconnecting, {});
      expect(h.attempts.first.closed, isTrue);
      h.elapseMs(1000);
      expect(h.startsMs, [0, 1000]);
      expect(h.sent, hasLength(1));
    });
  });

  test('no cursor sends while Reconnecting and none queued; after readmission '
      "the next pointer movement is sent 50 ms after the tab's last cursor send "
      '(004 FR-10; 001 FR-8)', () {
    fakeAsync((async) {
      final h = Harness(async)..receive(welcome);
      h.elapseMs(1000);
      h.client.pointer(const Offset(1, 1)); // sent at 1000
      h.elapseMs(10);
      h.client.pointer(const Offset(2, 2)); // pending until 1050
      h.lose(); // at 1010; the next attempt at once
      h.client.pointer(const Offset(3, 3));
      h.elapseMs(5);
      h.client.pointer(null);
      h.elapseMs(5);
      h.receive(welcome); // readmitted at 1020
      expect(h.sentMessages, ['{"type":"cursor","x":1.0,"y":1.0}']);
      h.client.pointer(const Offset(4, 4));
      h.elapseMs(1000);
      expect(h.sent, [
        (1000, '{"type":"cursor","x":1.0,"y":1.0}'),
        (1050, '{"type":"cursor","x":4.0,"y":4.0}'),
      ]);
    });
  });

  test('a cursor update pending at a loss is never sent; a pointer movement '
      "50 ms or more after the tab's last cursor send goes at once after "
      'readmission (004 FR-10; 001 FR-8)', () {
    fakeAsync((async) {
      final h = Harness(async)..receive(welcome);
      h.elapseMs(1000);
      h.client.pointer(const Offset(1, 1)); // sent at 1000
      h.elapseMs(10);
      h.client.pointer(const Offset(2, 2)); // pending until 1050
      h.lose(); // at 1010; the next attempt at once
      h.elapseMs(10);
      h.receive(welcome); // readmitted at 1020
      h.elapseMs(40); // past 1050, when the pending update was due
      expect(h.sentMessages, ['{"type":"cursor","x":1.0,"y":1.0}']);
      h.client.pointer(const Offset(4, 4)); // at 1060
      async.flushMicrotasks();
      expect(h.sent.last, (1060, '{"type":"cursor","x":4.0,"y":4.0}'));
      h.elapseMs(1000);
      expect(h.sent, hasLength(2));
    });
  });

  test('25 s of silence right after welcome -> Reconnecting (FR-21; 004 '
      'FR-1)', () {
    fakeAsync((async) {
      final h = Harness(async)..receive(welcome);
      h.elapseMs(24999);
      expect(h.status, Status.connected);
      h.elapseMs(1);
      expect(h.status, Status.reconnecting);
      expect(h.startsMs, [0, 25000]);
    });
  });

  test('the attempt timeout does nothing once Connected', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(welcome);
      h.elapseMs(9000);
      h.receive(ping);
      h.elapseMs(2000); // past the attempt's 10 s
      expect(h.status, Status.connected);
      expect(h.closed, isFalse);
      expect(h.attempts, hasLength(1));
    });
  });

  test('25 s without messages -> Reconnecting, cursors hidden, closed, next '
      'attempt at once; every message restarts the watchdog (FR-21; 004 '
      'FR-1)', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(welcome);
      h.elapseMs(1000);
      h.receive(cursor(4, 10, 20));
      expect(h.client.state.value.cursors, {4: const Offset(10, 20)});
      h.elapseMs(24999);
      expect(h.status, Status.connected);
      h.receive(ping);
      h.elapseMs(24999);
      expect(h.status, Status.connected);
      expect(h.client.state.value.cursors, {4: const Offset(10, 20)});
      h.elapseMs(1);
      h.expectState(Status.reconnecting, {});
      expect(h.attempts.first.closed, isTrue);
      expect(h.startsMs, [0, 50999]);
    });
  });

  test('ping -> exactly {"type":"pong"} (FR-15, FR-21)', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(welcome);
      h.receive(ping);
      expect(h.sentMessages, ['{"type":"pong"}']);
    });
  });

  test('pointer messages on the wire are exactly {type,x,y} and {type} (no '
      'null keys, the server rejects extra keys)', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(welcome);
      h.client.pointer(const Offset(10.5, 20));
      h.elapseMs(50);
      h.client.pointer(null);
      async.flushMicrotasks();
      expect(h.sentMessages, [
        '{"type":"cursor","x":10.5,"y":20.0}',
        '{"type":"hide"}',
      ]);
    });
  });

  test('pointer updates never < 50 ms apart on the wire and the last one is '
      'always sent within 50 ms (FR-8, FR-19)', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(welcome);
      // Bursts of moves every 7 ms, pauses, a stop right after a send, a leave.
      final events = <(int, Offset?)>[];
      for (var t = 0; t < 400; t += 7) {
        events.add((t, Offset(t.toDouble(), 1)));
      }
      events
        ..add((500, const Offset(1, 2)))
        ..add((550, const Offset(3, 4)))
        ..add((551, const Offset(5, 6)))
        ..add((700, null));
      var t = 0;
      for (final (at, pos) in events) {
        h.elapseMs(at - t);
        t = at;
        h.client.pointer(pos);
      }
      h.elapseMs(1000);
      for (var i = 1; i < h.sent.length; i++) {
        expect(h.sent[i].$1 - h.sent[i - 1].$1, greaterThanOrEqualTo(50));
      }
      expect(h.sent.map((s) => s.$1), containsAllInOrder([500, 550, 600, 700]));
      expect(h.sent[h.sent.length - 2], (
        600,
        '{"type":"cursor","x":5.0,"y":6.0}',
      ));
      expect(h.sent.last, (700, '{"type":"hide"}'));
    });
  });

  test('nothing is sent unless Connected', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.client.pointer(const Offset(1, 1));
      h.receive(ping);
      h.elapseMs(100);
      h.client.pointer(null);
      h.elapseMs(100);
      expect(h.sent, isEmpty);
      h.receive(full);
      h.client.pointer(const Offset(2, 2));
      h.elapseMs(100);
      expect(h.sent, isEmpty);
    });
  });

  test('messages that cannot be parsed are ignored', () {
    fakeAsync((async) {
      final h = Harness(async);
      for (final raw in <Object>[
        'not json',
        '[1]',
        '{"type":"leave"}',
        '{"color":1}',
        '{"type":"cursor","color":"x","x":1,"y":2}',
        <int>[1, 2, 3],
      ]) {
        h.receive(raw);
      }
      expect(h.status, Status.connecting);
      h.receive(welcome);
      h.receive('{"type":"nope"}');
      h.receive(cursor(1, 1, 2));
      h.expectState(Status.connected, {1: const Offset(1, 2)});
    });
  });

  group('drawing (spec 002)', () {
    /// Every stroke and selection call, with time passing between them.
    void tryDraw(Harness h) {
      h.client.selectColor(5);
      h.client.selectWidth(8);
      h.client.strokeDown(const Offset(1, 1));
      h.elapseMs(20);
      h.client.strokeMove(const Offset(5, 5));
      h.elapseMs(20);
      h.client.strokeUp(const Offset(9, 9));
      h.elapseMs(1000);
    }

    test('the board is empty until admission; welcome selects the own color '
        'and Medium (FR-8, FR-12)', () {
      fakeAsync((async) {
        for (final c in [2, 7]) {
          final h = Harness(async);
          expect(h.board.strokes, isEmpty);
          h.receive(sStart(0, 1, 4, [1, 1])); // not admitted yet: ignored
          expect(h.board.strokes, isEmpty);
          h.receive(welcomeColor(c));
          expect((h.board.color, h.board.width), (c, 4.0));
          expect(h.board.strokes, isEmpty);
          expect(h.board.notice, isFalse);
        }
      });
    });

    test('stroke and selection calls do nothing while Connecting or room-full '
        '(FR-5; 004 FR-9)', () {
      fakeAsync((async) {
        final connecting = Harness(async);
        tryDraw(connecting);
        expect(connecting.status, Status.connecting);
        expect(view(connecting.board), isEmpty);
        expect(connecting.sent, isEmpty);

        // Still Connecting after failed attempts (004 FR-5).
        final retrying = Harness(async, onConnect: unreachable);
        retrying.elapseMs(5000);
        tryDraw(retrying);
        expect(retrying.status, Status.connecting);
        expect(view(retrying.board), isEmpty);
        expect((retrying.board.color, retrying.board.width), (0, 4.0));

        final roomFull = Harness(async)..receive(full);
        tryDraw(roomFull);
        expect(view(roomFull.board), isEmpty);
        expect(roomFull.sent, isEmpty);
      });
    });

    test('drawing, erasing and selections work while Reconnecting, send '
        'nothing then, and are kept on readmission; the color is not reset to '
        'the new cursor color (004 FR-7, FR-11)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.receive(sStart(0, 4, 2, [10, 10]));
        h.receive(sEnd(0));
        h.receive(sStart(1, 5, 2, [100, 100]));
        h.receive(sEnd(1));
        h.elapseMs(1000);
        h.lose();
        expect(h.status, Status.reconnecting);
        tryDraw(h); // color 5, width 8, a stroke (1,1) (5,5) (9,9)
        h.client.toggleEraser();
        h.client.selectEraserSize(24);
        h.client.strokeDown(const Offset(100, 100)); // erases stroke 1
        h.client.strokeUp(null);
        final drawn = [
          [
            0,
            null,
            4,
            2.0,
            [10.0, 10.0],
            true,
          ],
          [
            null,
            0,
            5,
            8.0,
            [1.0, 1.0, 5.0, 5.0, 9.0, 9.0],
            true,
          ],
        ];
        expect(view(h.board), drawn);
        expect(
          (
            h.board.color,
            h.board.width,
            h.board.tool == Tool.erase,
            h.board.eraser,
          ),
          (5, 8.0, true, 24.0),
        );
        expect(h.sent, isEmpty);
        expect(h.status, Status.reconnecting);

        h.receive(welcomeColor(7));
        expect(h.status, Status.connected);
        expect(view(h.board), drawn);
        expect(
          (
            h.board.color,
            h.board.width,
            h.board.tool == Tool.erase,
            h.board.eraser,
          ),
          (5, 8.0, true, 24.0),
        );
      });
    });

    test('a drawn stroke shows at once and reaches the wire as start, points '
        '(<= 10 each), end, >= 50 ms apart (FR-1, FR-2, FR-15, FR-16)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.client.pointer(const Offset(10, 20));
        h.client.strokeDown(const Offset(10, 20));
        async.flushMicrotasks();
        // Cursor and stroke sends are spaced independently.
        expect(h.sent, [
          (0, '{"type":"cursor","x":10.0,"y":20.0}'),
          (0, '{"color":2,"points":[10.0,20.0],"type":"start","width":4.0}'),
        ]);
        expect(view(h.board), [
          [
            null,
            0,
            2,
            4.0,
            [10.0, 20.0],
            false,
          ],
        ]);
        for (var k = 1; k <= 25; k++) {
          h.elapseMs(16);
          h.client.strokeMove(Offset(10.0 + k, 20.04));
          // On the board at once, before any reply (FR-2, P2).
          expect(h.board.strokes.single.points, hasLength(2 * (k + 1)));
          expect(h.board.strokes.single.points.sublist(2 * k), [
            10.0 + k,
            20.0,
          ]);
        }
        h.elapseMs(4); // t = 404
        h.client.strokeUp(const Offset(50.06, 30));
        final drawn = h.board.strokes.single;
        expect(drawn.done, isTrue);
        expect(drawn.points.sublist(drawn.points.length - 2), [50.1, 30.0]);
        h.elapseMs(1000);

        final strokeSends = h.sent.skip(1).toList();
        for (var i = 1; i < strokeSends.length; i++) {
          expect(
            strokeSends[i].$1 - strokeSends[i - 1].$1,
            greaterThanOrEqualTo(50),
          );
        }
        final msgs = [
          for (final (_, m) in strokeSends)
            jsonDecode(m) as Map<String, dynamic>,
        ];
        expect(msgs.last, {'type': 'end'});
        final sentPoints = <num>[];
        for (final m in msgs.sublist(1, msgs.length - 1)) {
          expect(m.keys, unorderedEquals(['type', 'points']));
          expect(m['type'], 'points');
          expect((m['points'] as List).length, inInclusiveRange(2, 20));
          sentPoints.addAll((m['points'] as List).cast<num>());
        }
        expect(sentPoints, drawn.points.sublist(2)); // none lost, in order
        expect(strokeSends.every((s) => s.$2.length <= 1024), isTrue);
        expect(
          strokeSends.firstWhere((s) => s.$1 >= 404).$1,
          lessThanOrEqualTo(454),
        );
      });
    });

    test('a selection applies to the next stroke only (FR-9, FR-13)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.client.strokeDown(const Offset(1, 1));
        h.client.selectColor(5);
        h.client.selectWidth(8);
        expect((h.board.color, h.board.width), (5, 8.0));
        h.elapseMs(20);
        h.client.strokeUp(null);
        h.elapseMs(100);
        h.client.strokeDown(const Offset(3, 3));
        async.flushMicrotasks();
        expect(view(h.board), [
          [
            null,
            0,
            2,
            4.0,
            [1.0, 1.0],
            true,
          ],
          [
            null,
            1,
            5,
            8.0,
            [3.0, 3.0],
            false,
          ],
        ]);
        expect(h.sentMessages, [
          '{"color":2,"points":[1.0,1.0],"type":"start","width":4.0}',
          '{"type":"end"}',
          '{"color":5,"points":[3.0,3.0],"type":"start","width":8.0}',
        ]);
      });
    });

    test('server stroke messages update the board: the board on join, live '
        'strokes, accepted (FR-17, FR-19)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.receive(sStart(0, 4, 2, [1, 2, 3, 4]));
        h.receive(sEnd(0));
        h.receive(sStart(1, 5, 8, [5, 6]));
        expect(view(h.board), [
          [
            0,
            null,
            4,
            2.0,
            [1.0, 2.0, 3.0, 4.0],
            true,
          ],
          [
            1,
            null,
            5,
            8.0,
            [5.0, 6.0],
            false,
          ],
        ]);
        h.receive(sPoints(1, [7, 8]));
        h.receive(sEnd(1));
        h.client.strokeDown(const Offset(9, 9));
        h.receive(sStart(2, 6, 4, [0, 0]));
        h.receive(sAccepted(3));
        h.client.strokeMove(const Offset(10, 10));
        h.elapseMs(20);
        h.client.strokeMove(const Offset(11, 11));
        expect(view(h.board), [
          [
            0,
            null,
            4,
            2.0,
            [1.0, 2.0, 3.0, 4.0],
            true,
          ],
          [
            1,
            null,
            5,
            8.0,
            [5.0, 6.0, 7.0, 8.0],
            true,
          ],
          [
            2,
            null,
            6,
            4.0,
            [0.0, 0.0],
            false,
          ],
          [
            3,
            0,
            2,
            4.0,
            [9.0, 9.0, 11.0, 11.0],
            false,
          ],
        ]);
      });
    });

    test('refused removes the own stroke, even ended, and shows the notice at '
        'once (FR-24)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.receive(sStart(0, 4, 2, [1, 2]));
        h.receive(sEnd(0));
        h.client.strokeDown(const Offset(1, 1));
        h.client.strokeUp(null);
        h.elapseMs(100);
        expect(h.board.notice, isFalse);
        h.receive(sRefused);
        expect(view(h.board), [
          [
            0,
            null,
            4,
            2.0,
            [1.0, 2.0],
            true,
          ],
        ]);
        expect(h.board.notice, isTrue);

        // A refused stroke in progress: removed, and the drag draws nothing.
        h.client.strokeDown(const Offset(2, 2));
        h.receive(sRefused);
        h.elapseMs(20);
        h.client.strokeMove(const Offset(3, 3));
        h.client.strokeUp(const Offset(4, 4));
        h.elapseMs(1000);
        expect(view(h.board), hasLength(1));
        expect(h.sentMessages, hasLength(3)); // start, end, start
      });
    });

    for (final (String name, void Function(Harness) end) in [
      ('error', (Harness h) => h.controller.foreign.sink.addError('reset')),
      // The server closing the socket, as FR-27 does.
      ('server close', (Harness h) => h.controller.foreign.sink.close()),
    ]) {
      test('$name mid-stroke -> Reconnecting at once; the stroke goes on and '
          'ends by release, every stroke stays, nothing is sent while '
          'Reconnecting (FR-27; 004 FR-1, FR-7, FR-8, FR-21)', () {
        fakeAsync((async) {
          final h = Harness(async)..receive(welcome);
          h.receive(sStart(0, 4, 2, [1, 2]));
          h.receive(sEnd(0));
          h.client.strokeDown(const Offset(1, 1)); // start out at t = 0
          h.elapseMs(16);
          h.client.strokeMove(const Offset(2, 2)); // queued until t = 50
          h.elapseMs(4);
          end(h);
          async.flushMicrotasks();
          expect(h.status, Status.reconnecting);
          expect(h.attempts.first.closed, isTrue);
          expect(h.board.drawing, 0);
          expect(view(h.board).last, [
            null,
            0,
            2,
            4.0,
            [1.0, 1.0, 2.0, 2.0],
            false,
          ]);
          h.elapseMs(16);
          h.client.strokeMove(const Offset(3, 3));
          h.elapseMs(16);
          h.client.strokeUp(const Offset(4, 4));
          h.client.strokeDown(const Offset(5, 5)); // a new stroke
          h.client.strokeUp(null);
          expect(view(h.board), [
            [
              0,
              null,
              4,
              2.0,
              [1.0, 2.0],
              true,
            ],
            [
              null,
              0,
              2,
              4.0,
              [1.0, 1.0, 2.0, 2.0, 3.0, 3.0, 4.0, 4.0],
              true,
            ],
            [
              null,
              1,
              2,
              4.0,
              [5.0, 5.0],
              true,
            ],
          ]);
          h.elapseMs(60000);
          expect(h.status, Status.reconnecting);
          expect(h.sentMessages, [
            '{"color":2,"points":[1.0,1.0],"type":"start","width":4.0}',
          ]);
        });
      });
    }
  });

  group('erasing (spec 003)', () {
    String sErase(List<int> ns) => jsonEncode({
      'type': 'erase',
      'strokes': ns,
      'parts': [for (final _ in ns) ''],
    });

    /// Two finished server strokes: 0 at (10, 10), 1 at (100, 100).
    Harness twoStrokes(FakeAsync async) {
      final h = Harness(async)..receive(welcome);
      h.receive(sStart(0, 4, 2, [10, 10]));
      h.receive(sEnd(0));
      h.receive(sStart(1, 5, 2, [100, 100]));
      h.receive(sEnd(1));
      return h;
    }

    test('admission selects drawing and Medium; the eraser control toggles, '
        'the size controls select (FR-2, FR-3, FR-4, FR-24)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        expect((h.board.tool == Tool.erase, h.board.eraser), (false, 12.0));
        h.client.toggleEraser();
        expect(h.board.tool == Tool.erase, isTrue);
        h.client.selectEraserSize(24);
        expect((h.board.tool == Tool.erase, h.board.eraser), (true, 24.0));
        h.client.toggleEraser();
        expect((h.board.tool == Tool.erase, h.board.eraser), (false, 24.0));
        h.client.toggleEraser();
        h.client.selectColor(3);
        expect((h.board.tool == Tool.erase, h.board.color), (false, 3));
        expect(h.sent, isEmpty);
      });
    });

    test('eraser calls do nothing while Connecting (FR-11; 004 FR-9); while '
        'Reconnecting they work and a press erases, sending nothing (004 '
        'FR-7)', () {
      fakeAsync((async) {
        final connecting = Harness(async);
        connecting.client.toggleEraser();
        connecting.client.selectEraserSize(4);
        expect(
          (connecting.board.tool == Tool.erase, connecting.board.eraser),
          (false, 12.0),
        );

        final lost = twoStrokes(async)..client.toggleEraser();
        lost.lose();
        lost.client.toggleEraser();
        lost.client.selectEraserSize(4);
        expect(
          (lost.board.tool == Tool.erase, lost.board.eraser),
          (false, 4.0),
        );
        lost.client.toggleEraser();
        lost.client.strokeDown(const Offset(10, 10));
        lost.client.strokeMove(const Offset(100, 100));
        lost.client.strokeUp(const Offset(100, 100));
        lost.elapseMs(1000);
        expect(lost.board.strokes, isEmpty);
        expect(lost.board.erase, isNull);
        expect(lost.status, Status.reconnecting);
        expect(lost.sent, isEmpty);
      });
    });

    test('an erase press removes the stroke at once and the wire gets exactly '
        '{"parts":[""],"strokes":[n],"type":"erase"}; a press on empty area sends nothing '
        '(FR-7, FR-8, FR-12, FR-14)', () {
      fakeAsync((async) {
        final h = twoStrokes(async)..client.toggleEraser();
        h.client.strokeDown(const Offset(50, 50)); // touches nothing
        h.client.strokeUp(const Offset(50, 50));
        h.elapseMs(1000);
        expect(h.board.strokes, hasLength(2));
        expect(h.sent, isEmpty);

        h.client.strokeDown(const Offset(11, 11));
        expect(view(h.board), [
          [
            1,
            null,
            5,
            2.0,
            [100.0, 100.0],
            true,
          ],
        ]);
        async.flushMicrotasks();
        expect(h.sent, [(1000, '{"parts":[""],"strokes":[0],"type":"erase"}')]);
        h.elapseMs(10);
        h.client.strokeMove(const Offset(100, 101));
        expect(h.board.strokes, isEmpty);
        h.client.strokeUp(const Offset(100, 101));
        expect(h.board.erase, isNull);
        h.elapseMs(1000);
        expect(h.sent.last, (1050, '{"parts":[""],"strokes":[1],"type":"erase"}'));
        expect(h.sent, hasLength(2));
      });
    });

    test('an own stroke erased before accepted: erase only after accepted, a '
        'stroke started meanwhile after it (FR-13, FR-30)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.client.strokeDown(const Offset(1, 1)); // start at t = 0
        h.client.strokeUp(null); // end at t = 50
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(1, 1));
        h.client.strokeUp(null);
        expect(h.board.strokes, isEmpty);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(30, 30)); // held behind the removal
        h.client.strokeUp(null);
        h.elapseMs(3000);
        expect(h.sentMessages, [
          '{"color":2,"points":[1.0,1.0],"type":"start","width":4.0}',
          '{"type":"end"}',
        ]);
        h.receive(sAccepted(7));
        h.elapseMs(1000);
        expect(h.sent.sublist(2), [
          (3000, '{"parts":[""],"strokes":[7],"type":"erase"}'),
          (3050, '{"color":2,"points":[30.0,30.0],"type":"start","width":4.0}'),
          (3100, '{"type":"end"}'),
        ]);
        expect(h.board.strokes.single.local, 1);
        h.receive(sAccepted(8));
        expect(h.board.strokes.single.number, 8);
        h.elapseMs(10000); // every start answered: no FR-32 expiry
        expect(h.status, Status.connected);
      });
    });

    test('accepted before the own stroke end is sent: the erase goes after the '
        'end (FR-13)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.client.strokeDown(const Offset(1, 1)); // start at t = 0
        h.elapseMs(10);
        h.client.strokeUp(null); // end waits until t = 50
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(1, 1));
        h.client.strokeUp(null);
        h.receive(sAccepted(0));
        h.elapseMs(1000);
        expect(h.sent, [
          (0, '{"color":2,"points":[1.0,1.0],"type":"start","width":4.0}'),
          (50, '{"type":"end"}'),
          (100, '{"parts":[""],"strokes":[0],"type":"erase"}'),
        ]);
      });
    });

    test('refused for an erased own stroke: no erase, the notice shows, the '
        'held stroke goes at once (FR-13, FR-30)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.client.strokeDown(const Offset(1, 1));
        h.client.strokeUp(null);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(1, 1));
        h.client.strokeUp(null);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(30, 30));
        h.client.strokeUp(null);
        h.elapseMs(1000);
        h.receive(sRefused);
        expect(h.board.notice, isTrue);
        h.elapseMs(1000);
        expect(h.sent.sublist(2), [
          (1000, '{"color":2,"points":[30.0,30.0],"type":"start","width":4.0}'),
          (1050, '{"type":"end"}'),
        ]);
        expect(h.sentMessages.where((m) => m.contains('erase')), isEmpty);
      });
    });

    test('an own stroke erased while held behind a pending removal is never '
        'sent, points and end included, nor its removal (004 FR-24, Q26)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.client.strokeDown(const Offset(1, 1)); // start at t = 0
        h.client.strokeUp(null); // end at t = 50
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(1, 1)); // held removal
        h.client.strokeUp(null);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(30, 30)); // held behind it
        h.elapseMs(20);
        h.client.strokeMove(const Offset(31, 31));
        h.client.strokeUp(const Offset(32, 32));
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(31, 31)); // erases it, unsent
        h.client.strokeUp(null);
        expect(h.board.strokes, isEmpty);
        h.elapseMs(1000);
        h.receive(sAccepted(7));
        h.elapseMs(1000);
        expect(h.sentMessages, [
          '{"color":2,"points":[1.0,1.0],"type":"start","width":4.0}',
          '{"type":"end"}',
          '{"parts":[""],"strokes":[7],"type":"erase"}',
        ]);
      });
    });

    test('no answer 5 s after the start of an erased own stroke -> '
        'Reconnecting at once, cursors hidden, closed, next attempt at once; '
        'the stroke in progress goes on; the held stroke not sent (FR-32; '
        '004 FR-1, FR-8)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.receive(cursor(4, 10, 20));
        h.client.strokeDown(const Offset(1, 1)); // start at t = 0
        h.client.strokeUp(null);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(1, 1));
        h.client.strokeUp(null);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(30, 30));
        h.elapseMs(2000);
        h.receive(ping); // the watchdog is not what ends it
        h.elapseMs(2999);
        h.client.strokeMove(const Offset(31, 31));
        expect(h.status, Status.connected);
        h.elapseMs(1);
        h.expectState(Status.reconnecting, {});
        expect(h.attempts.first.closed, isTrue);
        expect(h.startsMs, [0, 5000]);
        expect(h.board.drawing, 1);
        expect(h.board.strokes.single.local, 1); // kept on the own board
        expect(h.board.strokes.single.done, isFalse);
        h.elapseMs(60000);
        expect(h.sentMessages, [
          '{"color":2,"points":[1.0,1.0],"type":"start","width":4.0}',
          '{"type":"end"}',
          '{"type":"pong"}',
        ]);
      });
    });

    test('a server erase removes the strokes from the board (FR-14)', () {
      fakeAsync((async) {
        final h = twoStrokes(async);
        h.receive(sErase([0, 9]));
        expect(view(h.board), [
          [
            1,
            null,
            5,
            2.0,
            [100.0, 100.0],
            true,
          ],
        ]);
      });
    });

    test('an erase in progress survives the loss and goes on erasing while '
        'Reconnecting, sending nothing then (004 FR-7, FR-8)', () {
      fakeAsync((async) {
        final h = twoStrokes(async)..client.toggleEraser();
        h.client.strokeDown(const Offset(10, 10)); // erase [0] at t = 0
        h.elapseMs(10);
        h.lose();
        expect(h.status, Status.reconnecting);
        expect(h.board.erase, isNotNull);
        expect(h.board.strokes.single.number, 1);
        h.client.strokeMove(const Offset(100, 100)); // erases [1]
        expect(h.board.strokes, isEmpty);
        h.client.strokeUp(const Offset(100, 100));
        expect(h.board.erase, isNull);
        h.elapseMs(60000);
        expect(h.sentMessages, ['{"parts":[""],"strokes":[0],"type":"erase"}']);
      });
    });

    test('005: an Eraser cut goes on the wire as {strokes, parts}; what a '
        'drag erases of the stroke before the next send goes as one removal '
        '(005 FR-1, FR-13, FR-22)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcome);
        h.receive(sStart(0, 4, 4, [0, 100]));
        h.receive(sPoints(0, [1000, 100]));
        h.receive(sEnd(0));
        h.client.toggleEraser(); // the Eraser, Medium: c = 12 + 4 / 2
        h.client.strokeDown(const Offset(500, 100));
        async.flushMicrotasks();
        expect(h.sent, [
          (0, '{"parts":["486:____8"],"strokes":[0],"type":"erase"}'),
        ]);
        h.elapseMs(10);
        h.client.strokeMove(const Offset(520, 100));
        h.elapseMs(10);
        h.client.strokeMove(const Offset(540, 100));
        h.client.strokeUp(const Offset(540, 100));
        expect(h.board.strokes.single.parts, [486, 554]);
        h.elapseMs(1000);
        expect(h.sent, [
          (0, '{"parts":["486:____8"],"strokes":[0],"type":"erase"}'),
          (
            50,
            '{"parts":["${encodeRuns([514, 554])}"],"strokes":[0],'
                '"type":"erase"}',
          ),
        ]);
      });
    });
  });

  group('sending across losses and readmissions (004 T7)', () {
    test('005 FR-16, FR-18: at a loss the strokes the server may have cut '
        'are marked; parts erased while Reconnecting go out only after '
        'ready, a stroke in doubt shown unrounded until then and rounded '
        'after (gaps only widen)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.receive(sStart(0, 4, 4, [0, 100]));
        h.receive(sPoints(0, [1000, 100]));
        h.receive(sEnd(0));
        h.client.strokeDown(Offset.zero); // start sent at 0
        h.elapseMs(16);
        h.client.strokeMove(const Offset(1000, 0)); // due at 50
        h.client.strokeUp(null); // the end due at 100
        h.receive(sAccepted(1));
        h.elapseMs(60); // 76: the point sent, the end not
        expect(h.sentMessages, [
          cStart(0, 0),
          cPoints([1000, 0]),
        ]);
        expect(h.board.unsure, isEmpty);
        h.lose();
        expect(h.status, Status.reconnecting);
        expect(h.board.unsure, {0});
        h.client.toggleEraser(); // the Eraser, Medium: c = 12 + 4 / 2
        h.client.strokeDown(const Offset(500.5, 100)); // another's: rounded
        h.client.strokeUp(null);
        h.client.strokeDown(const Offset(300.5, 0)); // own, in doubt: exact
        h.client.strokeUp(null);
        expect(
          [
            for (final s in h.board.strokes) [s.number, s.parts, s.exact],
          ],
          [
            [
              0,
              [486, 515],
              null,
            ],
            [
              1,
              <int>[],
              [(from: 286.5, to: 314.5)],
            ],
          ],
        );
        h.elapseMs(2000);
        expect(h.sentMessages, hasLength(2)); // nothing while Reconnecting
        h.receive(welcomeIn(1));
        h.receive(sStart(0, 4, 4, [0, 100]));
        h.receive(sPoints(0, [1000, 100]));
        h.receive(sEnd(0));
        h.receive(sStart(1, 2, 4, [0, 0]));
        h.receive(sPoints(1, [1000, 0]));
        h.receive(sEnd(1));
        expect(h.sentMessages, hasLength(2)); // nor during the download
        h.receive(ready(1, 2)); // ended at its last point: not cut
        h.elapseMs(1000);
        expect(h.sentMessages.sublist(2), [
          '{"parts":["${encodeRuns([486, 515])}","${encodeRuns([286, 315])}"],'
              '"strokes":[0,1],"type":"erase"}',
        ]);
        expect(
          [
            for (final s in h.board.strokes) [s.number, s.parts, s.exact],
          ],
          [
            [
              0,
              [486, 515],
              null,
            ],
            [
              1,
              [286, 315],
              null,
            ],
          ],
        );
        expect(h.board.unsure, isEmpty);
      });
    });

    test('changes made while Reconnecting and during the download go out only '
        'after ready, the first at once and then every 50 ms in order; nothing '
        'of the visible board vanishes during the download (004 FR-12, FR-15; '
        'D7)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.receive(sStart(0, 4, 2, [10, 10]));
        h.receive(sEnd(0));
        h.receive(sStart(9, 5, 2, [100, 100])); // erased by someone meanwhile
        h.receive(sEnd(9));
        h.elapseMs(1000);
        h.lose(); // at 1000; the next attempt at once
        expect(h.attempts, hasLength(2));
        h.client.strokeDown(const Offset(1, 1));
        h.elapseMs(20);
        h.client.strokeMove(const Offset(2, 2));
        h.client.strokeUp(null);
        h.elapseMs(1000); // 2020
        h.receive(welcomeIn(1, 7)); // readmitted: the download starts
        final kept = view(h.board);
        expect(kept, [
          [
            0,
            null,
            4,
            2.0,
            [10.0, 10.0],
            true,
          ],
          [
            9,
            null,
            5,
            2.0,
            [100.0, 100.0],
            true,
          ],
          [
            null,
            0,
            2,
            4.0,
            [1.0, 1.0, 2.0, 2.0],
            true,
          ],
        ]);
        h.receive(sStart(0, 4, 2, [10, 10]));
        h.receive(sEnd(0));
        h.receive(sStart(1, 6, 2, [50, 50])); // drawn by someone meanwhile
        h.receive(sEnd(1));
        expect(view(h.board), kept); // built aside: nothing shown or gone yet
        h.client.strokeDown(const Offset(5, 5)); // during the download
        h.client.strokeUp(null);
        expect(view(h.board), [
          ...kept,
          [
            null,
            1,
            2,
            4.0,
            [5.0, 5.0],
            true,
          ],
        ]);
        h.elapseMs(1000); // 3020
        expect(h.sent, isEmpty);
        expect(h.status, Status.connected);
        h.receive(ready());
        h.elapseMs(1000);
        expect(h.sent, [
          (3020, cStart(1, 1)),
          (3070, cPoints([2, 2])),
          (3120, cEnd),
          (3170, cStart(5, 5)),
          (3220, cEnd),
        ]);
        expect(view(h.board), [
          [
            0,
            null,
            4,
            2.0,
            [10.0, 10.0],
            true,
          ],
          [
            1,
            null,
            6,
            2.0,
            [50.0, 50.0],
            true,
          ],
          [
            null,
            0,
            2,
            4.0,
            [1.0, 1.0, 2.0, 2.0],
            true,
          ],
          [
            null,
            1,
            2,
            4.0,
            [5.0, 5.0],
            true,
          ],
        ]);
        expect(h.board.color, 2);
      });
    });

    /// Server strokes 5 at (100, 100) and 6 at (200, 200); an own stroke at
    /// (1, 1) (start at 0, end at 50) and erases of 5 (at 100) and 6 (at
    /// 150), all in flight when the connection is lost at 1000; readmitted
    /// in the same room life at once.
    Harness inFlightThenLost(FakeAsync async) {
      final h = Harness(async)..receive(welcomeIn(1));
      h.receive(sStart(5, 4, 2, [100, 100]));
      h.receive(sEnd(5));
      h.receive(sStart(6, 4, 2, [200, 200]));
      h.receive(sEnd(6));
      h.client.strokeDown(const Offset(1, 1));
      h.client.strokeUp(null);
      h.client.toggleEraser();
      h.client.strokeDown(const Offset(100, 100));
      h.client.strokeUp(null);
      h.elapseMs(100);
      h.client.strokeDown(const Offset(200, 200));
      h.client.strokeUp(null);
      h.client.toggleEraser();
      h.elapseMs(900);
      expect(h.sent, [
        (0, cStart(1, 1)),
        (50, cEnd),
        (100, cErase([5])),
        (150, cErase([6])),
      ]);
      h.lose();
      h.receive(welcomeIn(1));
      return h;
    }

    test('in-flight changes of the lost connection are resent after ready '
        'when the replay and the board show them not applied (004 FR-12, '
        'FR-13; D6)', () {
      fakeAsync((async) {
        final h = inFlightThenLost(async);
        h.receive(sStart(5, 4, 2, [100, 100]));
        h.receive(sEnd(5));
        h.receive(sStart(6, 4, 2, [200, 200]));
        h.receive(sEnd(6));
        h.receive(ready());
        h.elapseMs(1000);
        expect(h.sent.sublist(4), [
          (1000, cStart(1, 1)),
          (1050, cEnd),
          (1100, cErase([5, 6])),
        ]);
        // The own stroke shows; the strokes its removals name stay hidden.
        expect(view(h.board), [
          [
            null,
            0,
            2,
            4.0,
            [1.0, 1.0],
            true,
          ],
        ]);
      });
    });

    test('in-flight changes the replay and the board show applied are not '
        'resent (004 FR-13; Definitions: applied)', () {
      fakeAsync((async) {
        final h = inFlightThenLost(async);
        h.receive(sAccepted(7)); // replayed
        h.receive(sStart(6, 4, 2, [200, 200])); // 5 is gone: erased
        h.receive(sEnd(6));
        h.receive(sStart(7, 2, 4, [1, 1]));
        h.receive(sEnd(7));
        h.receive(ready());
        h.elapseMs(1000);
        expect(h.sent.sublist(4), [(1000, cErase([6]))]);
        expect(view(h.board), [
          [
            7,
            null,
            2,
            4.0,
            [1.0, 1.0],
            true,
          ],
        ]);
      });
    });

    test('a cut stroke\'s second part goes on the wire as a new start at the '
        'last applied point, right before its first point and ahead of an '
        'erase made after it; two strokes on the board from ready (004 '
        'FR-12, FR-14)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.receive(sStart(0, 4, 2, [100, 100]));
        h.receive(sEnd(0));
        h.client.strokeDown(const Offset(1, 1)); // start at 0
        h.elapseMs(16);
        h.client.strokeMove(const Offset(2, 2)); // sent at 50
        h.elapseMs(50);
        h.client.strokeMove(const Offset(3, 3)); // due at 100
        h.receive(sAccepted(1));
        h.elapseMs(4);
        expect(h.sentMessages, [cStart(1, 1), cPoints([2, 2])]);
        h.lose(); // at 70; the next attempt at 1000
        h.elapseMs(16);
        h.client.strokeMove(const Offset(4, 4));
        h.client.strokeUp(null);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(100, 100)); // erases stroke 0
        h.client.strokeUp(null);
        h.elapseMs(914); // 1000
        expect(h.attempts, hasLength(2));
        h.receive(welcomeIn(1));
        h.receive(sStart(0, 4, 2, [100, 100]));
        h.receive(sEnd(0));
        // The server applied the first two points and ended the stroke.
        h.receive(sStart(1, 2, 4, [1, 1]));
        h.receive(sPoints(1, [2, 2]));
        h.receive(sEnd(1));
        // One stroke on the drawer's board until ready.
        expect(view(h.board), [
          [
            1,
            0,
            2,
            4.0,
            [1.0, 1.0, 2.0, 2.0, 3.0, 3.0, 4.0, 4.0],
            true,
          ],
        ]);
        h.receive(ready(1, 2));
        h.elapseMs(1000);
        expect(h.sent.sublist(2), [
          (1000, cStart(2, 2)),
          (1050, cPoints([3, 3, 4, 4])),
          (1100, cEnd),
          (1150, cErase([0])),
        ]);
        expect(view(h.board), [
          [
            1,
            null,
            2,
            4.0,
            [1.0, 1.0, 2.0, 2.0],
            true,
          ],
          [
            null,
            1,
            2,
            4.0,
            [2.0, 2.0, 3.0, 3.0, 4.0, 4.0],
            true,
          ],
        ]);
      });
    });

    test('a cut stroke whose first part someone erased meanwhile: its second '
        'part is still sent from ready\'s count (004 FR-14; D5)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.client.strokeDown(const Offset(1, 1)); // start at 0
        h.elapseMs(16);
        h.client.strokeMove(const Offset(2, 2)); // sent at 50
        h.elapseMs(50);
        h.client.strokeMove(const Offset(3, 3)); // due at 100
        h.receive(sAccepted(0));
        h.elapseMs(4);
        h.lose(); // at 70
        h.client.strokeUp(null);
        h.elapseMs(930);
        h.receive(welcomeIn(1));
        h.receive(ready(0, 2)); // stroke 0 is no longer on the room's board
        h.elapseMs(1000);
        expect(h.attempts.last.sent, [cStart(2, 2), cPoints([3, 3]), cEnd]);
        expect(view(h.board), [
          [
            null,
            1,
            2,
            4.0,
            [2.0, 2.0, 3.0, 3.0],
            true,
          ],
        ]);
      });
    });

    test('after a readmission into a new room life, that life is the tab\'s: '
        'the next readmission into it is in the same life (004 FR-13, '
        'FR-17)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.elapseMs(1000);
        h.lose();
        h.receive(welcomeIn(2));
        h.receive(ready());
        h.client.strokeDown(const Offset(1, 1)); // start at 1000
        h.elapseMs(16);
        h.client.strokeMove(const Offset(2, 2)); // sent at 1050
        h.client.strokeUp(null); // end at 1100
        h.receive(sAccepted(0));
        h.elapseMs(984); // 2000
        h.lose();
        h.receive(welcomeIn(2));
        h.receive(sStart(0, 2, 4, [1, 1, 2, 2]));
        h.receive(sEnd(0));
        h.receive(ready());
        h.elapseMs(1000);
        expect(h.attempts.last.sent, isEmpty); // all applied: nothing resent
        expect([for (final s in h.board.strokes) s.number], [0]);
      });
    });

    test('a stroke in progress across a readmission continues as the second '
        'part and ends at 500 points across both parts (004 FR-8, FR-14)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        var x = 0;
        void move() {
          h.elapseMs(16);
          h.client.strokeMove(Offset((++x).toDouble(), 0));
        }

        h.client.strokeDown(Offset.zero); // start at 0
        h.elapseMs(1);
        h.onConnect = unreachable;
        h.lose(); // at 1: only the start reached the server
        for (var i = 0; i < 100; i++) {
          move();
        }
        h.onConnect = null;
        h.elapseMs(2000 - 1601); // the attempt at 2000 stays
        expect(h.startsMs.last, 2000);
        h.receive(welcomeIn(1));
        h.receive(sAccepted(0)); // replayed
        h.receive(sStart(0, 2, 4, [0, 0]));
        h.receive(sEnd(0));
        for (var i = 0; i < 50; i++) {
          move(); // during the download
        }
        expect(h.board.strokes.single.points, hasLength(2 * 151));
        h.receive(ready(0, 1));
        expect(h.board.strokes, hasLength(2));
        expect(h.board.drawing, 1);
        for (var i = 0; i < 349; i++) {
          move(); // the 500th point across both parts ends it
        }
        expect(h.board.drawing, isNull);
        move(); // draws nothing more
        h.client.strokeUp(null);
        h.elapseMs(5000);
        final second = h.board.strokes.last;
        expect((second.number, second.local, second.done), (null, 1, true));
        expect(second.points, [
          for (var k = 0; k < 500; k++) ...[k.toDouble(), 0.0],
        ]);
        final wire = h.sentMessages.sublist(1);
        expect(wire.first, cStart(0, 0));
        expect(wire.last, cEnd);
        expect(
          [
            for (final m in wire.sublist(1, wire.length - 1))
              ...(jsonDecode(m)['points'] as List),
          ],
          [
            for (var k = 1; k < 500; k++) ...[k.toDouble(), 0.0],
          ],
        );
      });
    });

    test('replayed accepted and refused are applied before the board, then '
        'counted in seen (004 FR-13, FR-16; D4)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.client.strokeDown(const Offset(1, 1)); // start at 0, end at 50
        h.client.strokeUp(null);
        h.elapseMs(100);
        h.client.strokeDown(const Offset(5, 5)); // start at 100, end at 150
        h.client.strokeUp(null);
        h.elapseMs(900);
        h.lose(); // at 1000
        h.receive(welcomeIn(1));
        h.receive(sAccepted(3));
        h.receive(sRefused);
        expect(view(h.board), [
          [
            3,
            0,
            2,
            4.0,
            [1.0, 1.0],
            true,
          ],
        ]);
        expect(h.board.notice, isTrue);
        h.receive(sStart(3, 2, 4, [1, 1]));
        h.receive(sEnd(3));
        h.receive(ready());
        h.elapseMs(1000);
        expect(h.sent, hasLength(4)); // nothing resent
        expect(view(h.board), [
          [
            3,
            null,
            2,
            4.0,
            [1.0, 1.0],
            true,
          ],
        ]);
        h.lose();
        expect((h.attempts.last.conn, h.attempts.last.seen), (2, 2));
      });
    });

    test('a new room life: own strokes not fully applied are sent whole, '
        'numbers cleared, every removal dropped, fully applied ones gone (004 '
        'FR-17 to FR-19)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.receive(sStart(0, 4, 2, [100, 100]));
        h.receive(sEnd(0));
        h.client.strokeDown(const Offset(1, 1)); // A: start 0, end 50
        h.client.strokeUp(null);
        h.receive(sAccepted(1));
        h.elapseMs(100);
        h.client.strokeDown(const Offset(5, 5)); // B: start 100
        h.elapseMs(20);
        h.client.strokeMove(const Offset(6, 6)); // points 150
        h.client.strokeUp(null); // end 200
        h.elapseMs(100);
        h.receive(sAccepted(2)); // B's points and end still in flight
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(100, 100)); // erase [0] at 220
        h.client.strokeUp(null);
        h.client.toggleEraser();
        h.elapseMs(780);
        expect(h.sent, hasLength(6));
        h.lose(); // at 1000
        h.client.strokeDown(const Offset(10, 10)); // C, while Reconnecting
        h.client.strokeUp(null);
        h.receive(welcomeIn(2)); // a new room life
        h.receive(sStart(0, 9, 2, [50, 50]));
        h.receive(sEnd(0));
        h.receive(ready());
        h.elapseMs(1000);
        expect(h.sent.sublist(6), [
          (1000, cStart(5, 5)),
          (1050, cPoints([6, 6])),
          (1100, cEnd),
          (1150, cStart(10, 10)),
          (1200, cEnd),
        ]);
        expect(view(h.board), [
          [
            0,
            null,
            9,
            2.0,
            [50.0, 50.0],
            true,
          ],
          [
            null,
            1,
            2,
            4.0,
            [5.0, 5.0, 6.0, 6.0],
            true,
          ],
          [
            null,
            2,
            2,
            4.0,
            [10.0, 10.0],
            true,
          ],
        ]);
      });
    });

    test('the same room life is kept from the first admission: a readmission '
        'into it splits rather than resends whole (004 FR-14, FR-17)', () {
      fakeAsync((async) {
        for (final (int life, bool same) in [(1, true), (2, false)]) {
          final h = Harness(async)..receive(welcomeIn(1));
          h.client.strokeDown(const Offset(1, 1)); // start at 0
          h.elapseMs(16);
          h.client.strokeMove(const Offset(2, 2)); // due at 50
          h.receive(sAccepted(0));
          h.elapseMs(1000);
          h.lose();
          h.receive(welcomeIn(life));
          if (same) {
            h.receive(sStart(0, 2, 4, [1, 1]));
            h.receive(sEnd(0));
          }
          h.receive(ready(same ? 0 : null, same ? 1 : null));
          h.elapseMs(1000);
          // Same life: the second part from the applied point (1, 1); a new
          // life: the stroke whole. The same messages either way.
          expect(h.attempts.last.sent, [cStart(1, 1), cPoints([2, 2])]);
          expect(
            [for (final s in h.board.strokes) s.number],
            same ? [0, null] : [null],
          );
        }
      });
    });

    test('a server-ended connection (002 FR-27) is a loss: what it carried is '
        'resent after readmission (004 FR-21)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.client.strokeDown(const Offset(1, 1));
        h.elapseMs(16);
        h.client.strokeMove(const Offset(2, 2));
        h.client.strokeUp(null);
        h.elapseMs(984);
        expect(h.sentMessages, [cStart(1, 1), cPoints([2, 2]), cEnd]);
        h.controller.foreign.sink.close(); // the server ends it, at 1000
        async.flushMicrotasks();
        expect(h.status, Status.reconnecting);
        h.receive(welcomeIn(1));
        h.receive(ready());
        h.elapseMs(1000);
        expect(h.attempts.last.sent, [cStart(1, 1), cPoints([2, 2]), cEnd]);
        expect(h.sent.sublist(3).map((s) => s.$1), [1000, 1050, 1100]);
      });
    });

    test('hasUnsent: false with nothing or only in-flight changes; true with '
        'queued or held ones while Connected, and with changes while '
        'Reconnecting, those in flight at the loss included (004 FR-20, '
        'Q29, Q31)', () {
      fakeAsync((async) {
        final h = Harness(async);
        expect(h.client.hasUnsent, isFalse);
        h.receive(welcomeIn(1));
        expect(h.client.hasUnsent, isFalse);
        h.client.strokeDown(const Offset(1, 1)); // start in flight at 0
        expect(h.client.hasUnsent, isFalse);
        h.elapseMs(16);
        h.client.strokeMove(const Offset(2, 2)); // queued until 50
        expect(h.client.hasUnsent, isTrue);
        h.elapseMs(34);
        expect(h.client.hasUnsent, isFalse);
        h.client.strokeUp(null); // end queued until 100
        expect(h.client.hasUnsent, isTrue);
        h.elapseMs(50);
        expect(h.client.hasUnsent, isFalse);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(1, 1)); // held removal
        h.client.strokeUp(null);
        h.elapseMs(1000);
        expect(h.client.hasUnsent, isTrue);
        h.receive(sAccepted(0)); // released and sent at once
        expect(h.sentMessages.last, cErase([0]));
        expect(h.client.hasUnsent, isFalse);
        h.lose(); // the points, end and erase in flight are unsent again
        expect(h.status, Status.reconnecting);
        expect(h.client.hasUnsent, isTrue);
      });
    });

    test('nothing is pumped during the download: a held removal whose 5 s '
        'clock ran before the loss ends nothing, and its unknown stroke is '
        'dropped at ready (T6 interim items 1 to 3; 003 FR-32; 004 FR-12, '
        'FR-23, FR-24)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.client.strokeDown(const Offset(1, 1)); // start 0, end 50
        h.client.strokeUp(null);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(1, 1)); // removal held
        h.client.strokeUp(null);
        h.client.toggleEraser();
        h.elapseMs(1000);
        h.lose(); // at 1000
        h.receive(welcomeIn(1));
        h.elapseMs(6000);
        h.receive(ping);
        h.client.strokeDown(const Offset(5, 5)); // at 7000, during download
        h.client.strokeUp(null);
        expect(h.status, Status.connected);
        expect(h.attempts, hasLength(2));
        expect(h.attempts.last.sent, ['{"type":"pong"}']);
        h.receive(ready()); // no replay: the start was never applied
        h.elapseMs(10000);
        h.receive(ping);
        expect(h.status, Status.connected);
        expect(h.attempts.last.sent, [
          '{"type":"pong"}',
          cStart(5, 5),
          cEnd,
          '{"type":"pong"}',
        ]);
        expect(view(h.board), [
          [
            null,
            1,
            2,
            4.0,
            [5.0, 5.0],
            true,
          ],
        ]);
      });
    });

    test('an erase in progress at the loss goes on after ready without a new '
        'press: the next moves remove what they touch and send the removals '
        '50 ms apart (004 FR-8, FR-12, FR-18)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        void others(List<int> ns) {
          for (final n in ns) {
            h.receive(sStart(n, 4, 2, [100 * (n + 1), 100]));
            h.receive(sEnd(n));
          }
        }

        others([0, 1, 2, 3]);
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(100, 100)); // erases 0, sent at 0
        h.elapseMs(1000);
        h.lose();
        h.receive(welcomeIn(1));
        others([1, 2, 3]);
        h.receive(ready());
        expect([for (final s in h.board.strokes) s.number], [1, 2, 3]);
        expect(h.attempts.last.sent, isEmpty);

        h.client.strokeMove(const Offset(200, 100)); // at 1000
        expect([for (final s in h.board.strokes) s.number], [2, 3]);
        h.elapseMs(16);
        h.client.strokeMove(const Offset(300, 100)); // at 1016, due at 1050
        expect([for (final s in h.board.strokes) s.number], [3]);
        h.client.strokeUp(null);
        h.client.strokeMove(const Offset(400, 100)); // erases nothing more
        h.elapseMs(1000);
        expect(h.sent, [
          (0, cErase([0])),
          (1000, cErase([1])),
          (1050, cErase([2])),
        ]);
        expect([for (final s in h.board.strokes) s.number], [3]);
      });
    });

    test('an erase in progress across a readmission into a new room life '
        'removes the new life\'s strokes it touches, by their identities; a '
        'removal made in the ended life is never sent (004 FR-8, FR-19)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        for (final (n, x) in [(0, 100), (1, 200)]) {
          h.receive(sStart(n, 4, 2, [x, 100]));
          h.receive(sEnd(n));
        }
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(100, 100)); // erases 0, sent at 0
        h.elapseMs(1000);
        h.lose();
        h.client.strokeMove(const Offset(200, 100)); // erases 1, unsent
        expect(h.board.strokes, isEmpty);
        expect(h.client.hasUnsent, isTrue);
        h.receive(welcomeIn(2));
        // The new life's stroke 1 is another one, out of the eraser's way.
        for (final (n, y) in [(0, 400), (1, 500), (2, 100)]) {
          h.receive(sStart(n, 6, 2, [300, y]));
          h.receive(sEnd(n));
        }
        h.receive(ready());
        h.elapseMs(1000);
        expect(h.attempts.last.sent, isEmpty);
        expect(h.client.hasUnsent, isFalse);

        h.client.strokeMove(const Offset(300, 100)); // at 2000
        h.elapseMs(1000);
        expect(h.sent, [(0, cErase([0])), (2000, cErase([2]))]);
        expect([for (final s in h.board.strokes) s.number], [0, 1]);
      });
    });

    test('a loss during the download: the next readmission downloads the '
        'room\'s board anew and merges only that (004 D7)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeIn(1));
        h.client.strokeDown(const Offset(1, 1));
        h.client.strokeUp(null);
        h.elapseMs(1000);
        h.lose();
        h.receive(welcomeIn(1));
        h.receive(sStart(4, 6, 2, [70, 70]));
        h.elapseMs(1000);
        h.lose(); // mid-download
        expect(h.status, Status.reconnecting);
        h.receive(welcomeIn(1));
        h.receive(ready());
        h.elapseMs(1000);
        expect(h.board.strokes.map((s) => s.number), [null]);
        expect(h.attempts.last.sent, [cStart(1, 1), cEnd]);
      });
    });

    for (final (String name, int life) in [
      ('the same room life', 1),
      ('a new room life', 2),
    ]) {
      test('a stroke send, the loss and ready within 50 ms, $name: the next '
          'stroke send is 50 ms after that one, then every 50 ms; at once '
          'when 50 ms have passed (004 FR-12)', () {
        fakeAsync((async) {
          for (final (int readyAt, int first) in [
            (5056, 5100),
            (5099, 5100),
            (5100, 5100),
            (5130, 5130),
          ]) {
            final t0 = async.elapsed.inMilliseconds;
            final h = Harness(async)..receive(welcomeIn(1));
            h.elapseMs(5000);
            h.client.strokeDown(const Offset(1, 1)); // start at 5000
            h.client.strokeUp(null); // end at 5050: nothing left queued
            h.elapseMs(51);
            h.lose(); // at 5051; the next attempt at once
            h.receive(welcomeIn(life));
            h.client.strokeDown(const Offset(5, 5)); // during the download
            h.client.strokeUp(null);
            h.elapseMs(readyAt - 5051);
            h.receive(ready()); // the first stroke was never applied
            h.elapseMs(1000);
            expect(
              [for (final (at, m) in h.sent) (at - t0, m)],
              [
                (5000, cStart(1, 1)),
                (5050, cEnd),
                (first, cStart(1, 1)),
                (first + 50, cEnd),
                (first + 100, cStart(5, 5)),
                (first + 150, cEnd),
              ],
              reason: 'ready at $readyAt',
            );
          }
        });
      });
    }

    /// An own stroke through (1, 1) and (2, 2), both applied as stroke 0,
    /// then lost at 70 and drawn on through (3, 3) … (14, 14) and ended while
    /// Reconnecting, and another own stroke at (50, 50) after it; the next
    /// attempt is at 1000.
    Harness cutThenDrawn(FakeAsync async) {
      final h = Harness(async)..receive(welcomeIn(1));
      h.client.strokeDown(const Offset(1, 1)); // start at 0
      h.elapseMs(16);
      h.client.strokeMove(const Offset(2, 2)); // sent at 50
      h.receive(sAccepted(0));
      h.elapseMs(54);
      h.lose(); // at 70
      for (var i = 3; i <= 14; i++) {
        h.elapseMs(16);
        h.client.strokeMove(Offset(i.toDouble(), i.toDouble()));
      }
      h.client.strokeUp(null);
      h.client.strokeDown(const Offset(50, 50));
      h.client.strokeUp(null);
      h.elapseMs(930 - 12 * 16); // 1000
      expect(h.attempts, hasLength(2));
      return h;
    }

    test('the start of a cut stroke\'s second part refused after ready, with '
        'points of it still queued: only that part leaves the board, the '
        'notice shows, nothing more of it is sent; the next stroke is (004 '
        'FR-16, FR-14, Q16)', () {
      fakeAsync((async) {
        final h = cutThenDrawn(async);
        h.receive(welcomeIn(1));
        h.receive(sStart(0, 2, 4, [1, 1, 2, 2]));
        h.receive(sEnd(0));
        h.receive(ready(0, 2));
        h.elapseMs(60); // 1060: its last two points and its end are queued
        final sent = [
          (1000, cStart(2, 2)),
          (
            1050,
            cPoints([
              for (var i = 3; i <= 12; i++) ...[i, i],
            ]),
          ),
        ];
        expect(h.sent.sublist(2), sent);
        final first = [
          0,
          null,
          2,
          4.0,
          [1.0, 1.0, 2.0, 2.0],
          true,
        ];
        final next = [
          null,
          1,
          2,
          4.0,
          [50.0, 50.0],
          true,
        ];
        expect(view(h.board), [
          first,
          [
            null,
            2,
            2,
            4.0,
            [
              for (var i = 2; i <= 14; i++) ...[i.toDouble(), i.toDouble()],
            ],
            true,
          ],
          next,
        ]);
        expect(h.board.notice, isFalse);
        h.receive(sRefused);
        expect(view(h.board), [first, next]);
        expect(h.board.notice, isTrue);
        h.elapseMs(1000);
        expect(h.sent.sublist(2), [
          ...sent,
          (1100, cStart(50, 50)),
          (1150, cEnd),
        ]);
        expect(view(h.board), [first, next]);
      });
    });

    test('an own stroke sent whole into a new room life, its start refused '
        'with points and its end still queued: it leaves the board, the new '
        'life\'s strokes stay, the notice shows, nothing more of it is sent; '
        'the next stroke is (004 FR-16, FR-17)', () {
      fakeAsync((async) {
        final h = cutThenDrawn(async);
        h.receive(welcomeIn(2));
        h.receive(sStart(0, 9, 2, [70, 70])); // another's, the same number
        h.receive(sEnd(0));
        h.receive(ready());
        h.elapseMs(60); // 1060: its last three points and its end are queued
        final sent = [
          (1000, cStart(1, 1)),
          (
            1050,
            cPoints([
              for (var i = 2; i <= 11; i++) ...[i, i],
            ]),
          ),
        ];
        expect(h.sent.sublist(2), sent);
        final others = [
          0,
          null,
          9,
          2.0,
          [70.0, 70.0],
          true,
        ];
        final next = [
          null,
          1,
          2,
          4.0,
          [50.0, 50.0],
          true,
        ];
        expect(view(h.board), [
          others,
          [
            null,
            0,
            2,
            4.0,
            [
              for (var i = 1; i <= 14; i++) ...[i.toDouble(), i.toDouble()],
            ],
            true,
          ],
          next,
        ]);
        expect(h.board.notice, isFalse);
        h.receive(sRefused);
        expect(view(h.board), [others, next]);
        expect(h.board.notice, isTrue);
        h.elapseMs(1000);
        expect(h.sent.sublist(2), [
          ...sent,
          (1100, cStart(50, 50)),
          (1150, cEnd),
        ]);
        expect(view(h.board), [others, next]);
      });
    });
  });

  group('versions and the updated message (005 T7)', () {
    const outdated = '{"type":"outdated","version":"v2"}';

    /// Every status the client shows from now on.
    List<Status> statuses(Harness h) {
      final seen = <Status>[];
      h.client.state.addListener(() => seen.add(h.status));
      return seen;
    }

    /// The server refuses the upgrade, as a page sees an HTTP 400: an error,
    /// then done, before any message (plan D10, Q34).
    void refusedUpgrade(Attempt a) => a.controller.foreign.sink
      ..addError('HTTP 400')
      ..close();

    /// Every control and the board, as a participant would try them.
    void tryEverything(Harness h) {
      h.client.selectColor(5);
      h.client.selectWidth(8);
      h.client.toggleEraser();
      h.client.toggleStrokeEraser();
      h.client.selectEraserSize(24);
      h.client.pointer(const Offset(3, 3));
      h.client.strokeDown(const Offset(10, 10));
      h.elapseMs(20);
      h.client.strokeMove(const Offset(100, 100));
      h.elapseMs(20);
      h.client.strokeUp(const Offset(100, 100));
      h.client.pointer(null);
      h.elapseMs(1000);
    }

    /// Admitted into life 1 with another's stroke 0 from (10, 10) to
    /// (100, 100), a cursor shown, the own stroke 1 drawn and fully sent, and
    /// the notice shown for an own stroke refused; then the connection is
    /// lost at 2000 and the next attempt starts at once.
    Harness reconnecting(FakeAsync async) {
      final h = Harness(async)..receive(welcomeIn(1));
      h.receive(sStart(0, 4, 2, [10, 10, 100, 100]));
      h.receive(sEnd(0));
      h.receive(cursor(3, 5, 5));
      h.client.strokeDown(const Offset(1, 300)); // start at 0
      h.client.strokeUp(null); // end at 50
      h.receive(sAccepted(1));
      h.elapseMs(100);
      h.client.strokeDown(const Offset(1, 500)); // start at 100
      h.client.strokeUp(null); // end at 150
      h.elapseMs(100);
      h.receive(sRefused);
      expect(h.board.notice, isTrue);
      h.elapseMs(1800);
      expect(h.sentMessages, [
        cStart(1, 300),
        cEnd,
        cStart(1, 500),
        cEnd,
      ]);
      h.lose();
      expect(h.status, Status.reconnecting);
      expect(h.attempts, hasLength(2));
      return h;
    }

    for (final failed in [0, 2]) {
      test('outdated on the current attempt while Connecting, after $failed '
          'failed attempts -> updated, channel closed, no more attempts in '
          '1 hour, nothing sent, every input ignored (FR-33)', () {
        fakeAsync((async) {
          final h = Harness(async, onConnect: failed > 0 ? unreachable : null);
          if (failed > 0) {
            h.elapseMs(1000 * (failed - 1));
            h.onConnect = null;
            h.elapseMs(1000);
          }
          expect(h.attempts, hasLength(failed + 1));
          expect(h.closed, isFalse);
          final shown = statuses(h);
          final before = h.board;
          h.receive(outdated);
          expect(h.status, Status.updated);
          expect(h.client.state.value.cursors, isEmpty);
          expect(shown, [Status.updated]);
          expect(h.closed, isTrue);
          tryEverything(h);
          h.elapseMs(3600000);
          expect(h.attempts, hasLength(failed + 1));
          expect(h.board, same(before));
          expect(h.sent, isEmpty);
          expect(shown, [Status.updated]);
          expect(h.client.hasUnsent, isFalse); // never admitted
        });
      });
    }

    for (final erasing in [false, true]) {
      test('outdated on the current attempt while Reconnecting, with a '
          '${erasing ? 'Stroke eraser erase' : 'stroke'} in progress and the '
          'notice shown -> updated, the board kept as it was (notice '
          'included), cursors hidden, the ${erasing ? 'erase' : 'stroke'} '
          'goes no further, no more attempts, nothing sent (FR-33)', () {
        fakeAsync((async) {
          final h = reconnecting(async);
          if (erasing) {
            h.client.toggleStrokeEraser();
            h.client.strokeDown(const Offset(400, 400)); // nothing there
            h.elapseMs(20);
            h.client.strokeMove(const Offset(300, 300));
          } else {
            h.client.strokeDown(const Offset(400, 400));
            h.elapseMs(20);
            h.client.strokeMove(const Offset(410, 410));
          }
          expect(erasing ? h.board.erase : h.board.drawing, isNotNull);
          final sentBefore = h.sent.length;
          final shown = statuses(h);
          final before = h.board;
          h.receive(outdated);
          expect(h.status, Status.updated);
          expect(h.client.state.value.cursors, isEmpty);
          expect(h.closed, isTrue);
          // The erase would reach stroke 0, the stroke would grow.
          h.client.strokeMove(const Offset(55, 55));
          h.elapseMs(20);
          h.client.strokeUp(const Offset(55, 55));
          tryEverything(h);
          h.elapseMs(3600000);
          expect(h.board, same(before));
          // Kept as it was: a press to draw hides it (spec 002), an erase
          // that removes nothing does not.
          expect(h.board.notice, erasing);
          expect(h.board.strokes, hasLength(erasing ? 2 : 3));
          expect(h.attempts, hasLength(2));
          expect(h.sent, hasLength(sentBefore));
          expect(shown, [Status.updated]);
        });
      });
    }

    test('a late outdated of an attempt already over is ignored: the tab '
        'keeps its status and keeps trying (FR-33; 004 Q33)', () {
      fakeAsync((async) {
        final h = Harness(async);
        final first = h.attempts.first;
        h.elapseMs(10000); // timed out: the second attempt starts
        expect(h.startsMs, [0, 10000]);
        h.receiveOn(first, outdated);
        expect(h.status, Status.connecting);
        h.elapseMs(10000);
        expect(h.startsMs, [0, 10000, 20000]);

        final r = reconnecting(async);
        final failed = r.attempts.last;
        r.elapseMs(10000); // timed out
        expect(r.attempts, hasLength(3));
        r.receiveOn(failed, outdated);
        expect(r.status, Status.reconnecting);
        r.receive(welcomeIn(1));
        r.receive(ready());
        expect(r.status, Status.connected);
      });
    });

    for (final (String name, String bad) in [
      ('no version (spec 004)', '{"type":"welcome","color":7,"life":1}'),
      (
        'another version',
        '{"type":"welcome","color":7,"life":1,"version":"v2"}',
      ),
    ]) {
      test('a welcome stating $name while Connecting -> channel closed at '
          'once, nothing sent or applied, never Connected, then updated '
          '(FR-36)', () {
        fakeAsync((async) {
          final h = Harness(async);
          final shown = statuses(h);
          final before = h.board;
          h.receive(bad);
          expect(h.closed, isTrue);
          expect(shown, [Status.updated]);
          h.receive(sStart(0, 4, 2, [10, 10]));
          h.receive(ping);
          h.receive(ready());
          tryEverything(h);
          h.elapseMs(3600000);
          expect(h.board, same(before));
          expect((h.board.color, h.board.tool), (0, Tool.draw));
          expect(h.attempts, hasLength(1));
          expect(h.sent, isEmpty);
          expect(shown, [Status.updated]);
        });
      });

      test('a welcome stating $name while Reconnecting with unsent strokes '
          'and removals -> channel closed at once, nothing sent on it (no '
          'pong, cursor or change), nothing applied (board, color, tool), '
          'never Connected, then updated (FR-36, FR-35)', () {
        fakeAsync((async) {
          final h = reconnecting(async);
          h.client.toggleStrokeEraser();
          h.client.strokeDown(const Offset(55, 55)); // removes stroke 0
          h.client.strokeUp(null);
          h.client.toggleStrokeEraser();
          h.client.strokeDown(const Offset(200, 200)); // an unsent stroke
          h.client.strokeUp(null);
          expect(h.client.hasUnsent, isTrue);
          final shown = statuses(h);
          final before = h.board;
          final sentBefore = h.sent.length;
          final attempt = h.attempts.last;
          h.receive(bad);
          expect(attempt.closed, isTrue);
          expect(shown, [Status.updated]);
          h.receiveOn(attempt, ping);
          h.receiveOn(attempt, sStart(0, 9, 2, [70, 70]));
          h.receiveOn(attempt, sEnd(0));
          h.receiveOn(attempt, ready());
          tryEverything(h);
          h.elapseMs(3600000);
          expect(attempt.sent, isEmpty);
          expect(h.sent, hasLength(sentBefore));
          expect(h.board, same(before));
          expect((h.board.color, h.board.tool), (2, Tool.draw));
          expect(h.attempts, hasLength(2));
          expect(shown, [Status.updated]);
          expect(h.client.hasUnsent, isTrue); // the stroke drawn meanwhile
        });
      });
    }

    test('a refused upgrade (an error, then done) while Connecting and while '
        'Reconnecting keeps the status and trying at 004 FR-2\'s pace, never '
        'updated or room-full; the next admission stating the tab\'s version '
        'is a first admission or a readmission (FR-36, Q34)', () {
      fakeAsync((async) {
        final c = Harness(async, onConnect: refusedUpgrade);
        final cShown = statuses(c);
        c.elapseMs(120000);
        expect(c.startsMs, [for (var t = 0; t <= 120000; t += 1000) t]);
        expect(cShown, isEmpty);
        expect(c.status, Status.connecting);
        expect(c.sent, isEmpty);
        c.onConnect = null;
        c.elapseMs(1000);
        c.receive(welcomeColor(7));
        expect(cShown, [Status.connected]);
        expect((c.board.color, c.board.tool), (7, Tool.draw));

        final r = Harness(async)..receive(welcomeIn(1));
        r.elapseMs(1000);
        r.onConnect = refusedUpgrade;
        r.lose(); // at 1000
        r.client.strokeDown(const Offset(5, 5)); // unsent until readmitted
        r.client.strokeUp(null);
        r.client.toggleStrokeEraser();
        final rShown = statuses(r);
        r.elapseMs(120000);
        expect(rShown, isEmpty);
        expect(r.status, Status.reconnecting);
        expect(r.attempts.length, greaterThan(100));
        expect(r.sent, isEmpty);
        r.onConnect = null;
        r.elapseMs(1000);
        r.receive(welcomeIn(1));
        r.receive(ready());
        r.elapseMs(1000);
        expect(rShown, [Status.connected]);
        expect(r.attempts.last.sent, [cStart(5, 5), cEnd]);
        expect(r.board.tool, Tool.strokeErase); // a readmission (FR-27)
      });
    });

    group('hasUnsent while updated: own strokes unsentWhole would send '
        '(FR-33; Definitions: unsent changes of a tab showing the updated '
        'message)', () {
      test('a stroke drawn before the deploy, its end in flight at the '
          'loss -> asks', () {
        fakeAsync((async) {
          final h = Harness(async)..receive(welcomeIn(1));
          h.client.strokeDown(const Offset(1, 1)); // start at 0
          h.client.strokeUp(null); // end at 50
          h.receive(sAccepted(0));
          h.elapseMs(1000);
          h.lose(); // the end in flight: not known applied
          h.receive(outdated);
          expect(h.status, Status.updated);
          expect(h.client.hasUnsent, isTrue);
        });
      });

      for (final partly in [false, true]) {
        test('a stroke drawn after the deploy (while Reconnecting)'
            '${partly ? ', partly erased with the Eraser' : ''} -> '
            'asks', () {
          fakeAsync((async) {
            final h = reconnecting(async);
            h.client.strokeDown(const Offset(200, 200));
            h.elapseMs(20);
            h.client.strokeMove(const Offset(400, 200));
            h.client.strokeUp(null);
            if (partly) {
              h.client.toggleEraser();
              h.client.strokeDown(const Offset(300, 200));
              h.client.strokeUp(null);
              expect(h.board.strokes.last.parts, isNotEmpty);
            }
            h.receive(outdated);
            expect(h.client.hasUnsent, isTrue);
          });
        });
      }

      test('a stroke drawn after the deploy and erased completely, removals '
          'of others\' strokes and own strokes fully applied -> does not '
          'ask', () {
        fakeAsync((async) {
          final h = Harness(async)..receive(welcomeIn(1));
          h.receive(sStart(0, 4, 2, [10, 10, 100, 100]));
          h.receive(sEnd(0));
          h.client.strokeDown(const Offset(1, 300)); // A: start 0, end 50
          h.client.strokeUp(null);
          h.receive(sAccepted(1));
          h.elapseMs(100);
          h.client.strokeDown(const Offset(1, 400)); // B: start 100
          h.client.strokeUp(null);
          h.receive(sAccepted(2)); // A's end known applied
          h.elapseMs(1000);
          h.client.toggleStrokeEraser();
          h.client.strokeDown(const Offset(1, 400)); // B erased whole
          h.client.strokeUp(null);
          h.elapseMs(1000);
          h.lose();
          h.client.strokeDown(const Offset(55, 55)); // another's
          h.client.strokeUp(null);
          h.client.toggleStrokeEraser();
          h.client.strokeDown(const Offset(200, 200)); // C, after the deploy
          h.client.strokeUp(null);
          h.client.toggleStrokeEraser();
          h.client.strokeDown(const Offset(200, 200)); // C erased whole
          h.client.strokeUp(null);
          expect(h.client.hasUnsent, isTrue); // the removals are unsent
          h.receive(outdated);
          expect(h.status, Status.updated);
          expect(h.client.hasUnsent, isFalse);
        });
      });
    });

    group('the Stroke eraser control (FR-27)', () {
      test('toggles; switching between erasers never passes through '
          'drawing; a color selects drawing; ignored while Connecting', () {
        fakeAsync((async) {
          final connecting = Harness(async);
          connecting.client.toggleStrokeEraser();
          expect(connecting.board.tool, Tool.draw);

          final h = Harness(async)..receive(welcome);
          final tools = <Tool>[];
          h.client.board.addListener(() => tools.add(h.board.tool));
          h.client.toggleStrokeEraser();
          h.client.toggleEraser();
          h.client.toggleStrokeEraser();
          h.client.toggleStrokeEraser();
          h.client.toggleStrokeEraser();
          h.client.selectColor(3);
          expect(tools, [
            Tool.strokeErase,
            Tool.erase,
            Tool.strokeErase,
            Tool.draw,
            Tool.strokeErase,
            Tool.draw,
          ]);
          expect(h.sent, isEmpty);
        });
      });

      test('a press with the Stroke eraser removes the whole stroke and '
          'sends a whole removal (FR-28)', () {
        fakeAsync((async) {
          final h = Harness(async)..receive(welcome);
          h.receive(sStart(0, 4, 4, [0, 100, 1000, 100]));
          h.receive(sEnd(0));
          h.client.toggleStrokeEraser();
          h.client.strokeDown(const Offset(500, 100));
          h.client.strokeUp(null);
          async.flushMicrotasks();
          expect(h.board.strokes, isEmpty);
          expect(h.sentMessages, [cErase([0])]);
        });
      });

      for (final newLife in [false, true]) {
        test('kept on a readmission (${newLife ? 'new' : 'same'} room '
            'life) with its size; drawing and Medium on a first '
            'admission', () {
          fakeAsync((async) {
            final h = Harness(async)..receive(welcomeIn(1));
            expect((h.board.tool, h.board.eraser), (Tool.draw, 12.0));
            h.client.toggleStrokeEraser();
            h.client.selectEraserSize(24);
            h.elapseMs(1000);
            h.lose();
            h.receive(welcomeIn(newLife ? 2 : 1));
            h.receive(ready());
            expect(h.status, Status.connected);
            expect((h.board.tool, h.board.eraser), (Tool.strokeErase, 24.0));
          });
        });
      }
    });
  });

  group('saved boards (006 T5)', () {
    const outdated = '{"type":"outdated","version":"v2"}';
    const none = (unsaved: false, cantLoad: false);
    const notSaved = (unsaved: true, cantLoad: false);

    /// Every value of the third notifier from now on.
    List<Notices> notices(Harness h) {
      final seen = <Notices>[];
      h.client.notices.addListener(() => seen.add(h.client.notices.value));
      return seen;
    }

    /// Draws a one-point stroke at ([at], [at]) and ends it.
    void dot(Harness h, double at) {
      h.client.strokeDown(Offset(at, at));
      h.client.strokeUp(null);
    }

    /// The room's board as downloaded: finished one-point strokes, number ->
    /// position.
    void download(Harness h, Map<int, double> strokes) {
      for (final MapEntry(key: n, value: at) in strokes.entries) {
        h.receive(sStart(n, 2, 4, [at, at]));
        h.receive(sEnd(n));
      }
    }

    /// Loses the connection and waits for the next attempt to be open.
    void loseAndRetry(Harness h) {
      final before = h.attempts.length;
      h.lose();
      h.elapseMs(1000);
      expect(h.attempts, hasLength(before + 1));
      expect(h.status, Status.reconnecting);
    }

    /// The own strokes' positions on the board, in order.
    List<double> shown(Harness h) => [
      for (final s in h.board.strokes) s.points.first,
    ];

    test('the join sends wake 0 until the first admission, then that of the '
        'last full connection, unchanged by failed attempts and by a '
        'readmission cut off before ready; 0 from a server that sends none '
        '(FR-31)', () {
      fakeAsync((async) {
        final h = Harness(async, onConnect: unreachable);
        h.elapseMs(2000);
        h.onConnect = null;
        h.elapseMs(1000);
        expect([for (final a in h.attempts) a.wake], [0, 0, 0, 0]);
        h.receive(welcomeSaved(1, 11));
        h.elapseMs(1000);
        h.lose(); // before the first admission's `ready`: a full one already
        expect(h.attempts.last.wake, 11);
        h.receive(full);
        h.elapseMs(1000);
        expect(h.attempts.last.wake, 11);
        h.receive(welcomeSaved(1, 12));
        h.elapseMs(1000);
        loseAndRetry(h); // cut off before `ready`
        expect(h.attempts.last.wake, 11);
        h.receive(welcomeSaved(2, 13)); // also into a new room life
        h.elapseMs(1000);
        loseAndRetry(h);
        expect(h.attempts.last.wake, 11);
        h.receive(welcomeSaved(1, 14));
        h.receive(readySaved(first: 0, saved: []));
        h.elapseMs(1000);
        loseAndRetry(h);
        expect(h.attempts.last.wake, 14);

        final old = Harness(async)..receive(welcomeIn(1));
        old.elapseMs(1000);
        loseAndRetry(old);
        expect(old.attempts.last.wake, 0);
        old.receive(welcomeIn(1));
        old.receive(ready());
        old.elapseMs(1000);
        loseAndRetry(old);
        expect(old.attempts.last.wake, 0);
        expect(old.client.notices.value, none);
      });
    });

    test('the not-saved notice: from welcome and saving while Connected, kept '
        'while Reconnecting, set again at the readmission, also by a saving '
        'during the download (FR-19, FR-26)', () {
      fakeAsync((async) {
        final joined = Harness(async);
        expect(joined.client.notices.value, none);
        joined.receive(welcomeSaved(1, 11, unsaved: true));
        expect(joined.client.notices.value, notSaved);

        final h = Harness(async)..receive(welcomeSaved(1, 11));
        final seen = notices(h);
        expect(h.client.notices.value, none);
        h.receive(savingFails);
        expect(seen, [notSaved]);
        h.receive(savingWorks);
        expect(seen, [notSaved, none]);
        h.receive(savingFails);
        h.elapseMs(1000);
        h.lose();
        h.receive(full); // attempts that fail change nothing
        h.elapseMs(15000);
        expect(h.status, Status.reconnecting);
        expect(seen, [notSaved, none, notSaved]);
        h.receive(welcomeSaved(1, 11)); // saved again meanwhile
        expect(h.client.notices.value, none);
        h.receive(readySaved());
        h.elapseMs(1000);
        loseAndRetry(h);
        expect(h.client.notices.value, none);
        h.receive(welcomeSaved(1, 11, unsaved: true)); // fails meanwhile
        expect(h.client.notices.value, notSaved);
        h.receive(savingWorks); // before `ready`
        expect(h.client.notices.value, none);
        h.receive(savingFails);
        h.receive(readySaved());
        expect(h.client.notices.value, notSaved);
        expect(h.status, Status.connected);
        expect(h.sent, isEmpty);
      });
    });

    for (final (String name, String refusal) in [
      ('outdated', outdated),
      ('a welcome of another version', '{"type":"welcome","version":"v2"}'),
    ]) {
      test('the updated message hides both notices: $name (FR-21, FR-26)', () {
        fakeAsync((async) {
          final h = Harness(async)..receive(welcomeSaved(1, 11, unsaved: true));
          h.elapseMs(1000);
          h.lose();
          h.receive(unreadable);
          expect(h.client.notices.value, (unsaved: true, cantLoad: true));
          h.elapseMs(1000);
          h.receive(refusal);
          expect(h.status, Status.updated);
          expect(h.client.notices.value, none);
        });
      });
    }

    for (final reconnecting in [false, true]) {
      final status = reconnecting ? Status.reconnecting : Status.connecting;
      final name = reconnecting
          ? 'Reconnecting with unsent changes'
          : 'Connecting';
      final hidden = reconnecting ? notSaved : none;
      final both = (unsaved: reconnecting, cantLoad: true);

      /// A tab with an attempt open; Reconnecting, with the not-saved notice
      /// at the loss and a stroke at 5 drawn since.
      Harness trying(FakeAsync async) {
        final h = Harness(async);
        if (reconnecting) {
          h.receive(welcomeSaved(1, 11, unsaved: true));
          h.elapseMs(1000);
          h.lose();
          dot(h, 5);
        }
        expect(h.status, status);
        return h;
      }

      test('unreadable for a tab $name: the message with the status, which '
          'stays, through each further attempt answered the same; '
          '${reconnecting ? 'drawing and erasing go on' : 'nothing is drawn'} '
          '(FR-21, FR-27)', () {
        fakeAsync((async) {
          final h = trying(async);
          final statuses = <Status>[];
          h.client.state.addListener(() => statuses.add(h.status));
          final seen = notices(h);
          final before = h.board;
          final tried = h.attempts.length;
          h.receive(unreadable);
          expect(seen, [both]);
          expect(h.closed, isTrue);
          h.elapseMs(999);
          expect(h.attempts, hasLength(tried)); // spec 004 FR-2's pace
          h.elapseMs(1);
          expect(h.attempts, hasLength(tried + 1));
          h.elapseMs(5000); // the next attempt unanswered so far
          h.receive(unreadable);
          h.elapseMs(1000);
          expect(seen, [both]); // never hidden nor shown again
          expect(statuses, isEmpty);

          dot(h, 90);
          h.client.toggleStrokeEraser();
          h.client.strokeDown(const Offset(5, 5));
          h.client.strokeUp(null);
          h.elapseMs(500);
          if (reconnecting) {
            expect(shown(h), [90]);
            expect(h.client.hasUnsent, isTrue);
          } else {
            expect(h.board, same(before));
            expect(h.client.hasUnsent, isFalse);
          }
          expect(h.sent, isEmpty);
        });
      });

      for (final (String how, Status then, void Function(Harness) end) in [
        (
          'full',
          reconnecting ? status : Status.roomFull,
          (h) {
            h.receive(full);
          },
        ),
        ('unreachable', status, (h) => h.lose()),
        (
          'closed with no answer',
          status,
          (h) {
            h.controller.foreign.sink.close();
            h.async.flushMicrotasks();
          },
        ),
        ('no answer in 10 s', status, (h) => h.elapseMs(10000)),
      ]) {
        test('the can\'t-load message of a tab $name goes at once when the '
            'next attempt ends otherwise: $how (FR-21)', () {
          fakeAsync((async) {
            final h = trying(async)..receive(unreadable);
            h.elapseMs(1000);
            expect(h.client.notices.value, both);
            end(h);
            expect(h.client.notices.value, hidden);
            expect(h.status, then);
            if (then == Status.roomFull) return;
            // A later attempt answered so shows it again.
            h.elapseMs(1000);
            h.receive(unreadable);
            expect(h.client.notices.value, both);
          });
        });
      }

      test('the can\'t-load message of a tab $name goes when it is admitted, '
          'without a reload; '
          '${reconnecting ? 'its unsent changes are sent' : 'it can draw'} '
          '(FR-20, FR-21, FR-27)', () {
        fakeAsync((async) {
          final h = trying(async)..receive(unreadable);
          h.elapseMs(1000);
          h.receive(welcomeSaved(1, 12));
          expect(h.status, Status.connected);
          expect(h.client.notices.value, none);
          download(h, {0: 1});
          h.receive(readySaved());
          if (!reconnecting) dot(h, 5);
          h.elapseMs(1000);
          expect(h.attempts.last.sent, [cStart(5, 5), cEnd]);
          expect(shown(h), [1, 5]);
          expect(h.client.notices.value, none);
        });
      });

      test('a late unreadable, of an attempt already over, is ignored by a tab '
          '$name (FR-21; 004 Q33)', () {
        fakeAsync((async) {
          final h = trying(async);
          final seen = notices(h);
          final over = h.attempts.last;
          h.elapseMs(10000); // timed out: the next one starts
          h.receiveOn(over, unreadable);
          expect(seen, isEmpty);
          expect(h.closed, isFalse);
          h.receive(welcomeSaved(1, 12, unsaved: reconnecting));
          h.receive(readySaved());
          h.receiveOn(over, unreadable);
          h.receive(unreadable); // the attempt ended when it was admitted
          expect(seen, isEmpty);
          expect(h.status, Status.connected);
        });
      });
    }

    test('G2: outdated after a deploy, with a finished stroke, a removal and a '
        'stroke in progress unsent: none of them is ever sent (FR-14)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeSaved(1, 11));
        download(h, {0: 100});
        h.client.strokeDown(const Offset(1, 1)); // in progress at the loss
        h.receive(sAccepted(1));
        h.elapseMs(1000);
        expect(h.sentMessages, [cStart(1, 1)]);
        h.lose();
        h.client.strokeMove(const Offset(2, 2));
        h.client.strokeUp(null);
        h.client.toggleStrokeEraser();
        h.client.strokeDown(const Offset(100, 100));
        h.client.strokeUp(null);
        h.client.toggleStrokeEraser();
        h.client.strokeDown(const Offset(50, 50));
        expect(h.client.hasUnsent, isTrue);
        h.receive(outdated);
        expect(h.status, Status.updated);
        h.client.strokeMove(const Offset(60, 60));
        h.client.strokeUp(null);
        h.elapseMs(3600000);
        expect(h.sentMessages, [cStart(1, 1)]);
        expect(h.attempts, hasLength(2));
        expect(h.client.hasUnsent, isTrue); // the browser asks
      });
    });

    for (final notice in [false, true]) {
      test('the leave confirmation, ${notice ? 'with' : 'without'} the notice '
          'at the loss: asks for a change sent and not known applied, until '
          'the readmission if it is lost, until it is sent if it is sent '
          'again (FR-34)', () {
        fakeAsync((async) {
          final h = Harness(async)
            ..receive(welcomeSaved(1, 11, unsaved: notice));
          dot(h, 1);
          h.receive(sAccepted(0));
          h.elapseMs(1000);
          expect(h.client.hasUnsent, isFalse); // in flight, Connected
          h.lose();
          expect(h.client.hasUnsent, isTrue);
          h.receive(welcomeSaved(1, 12));
          expect(h.client.hasUnsent, isTrue);
          h.receive(readySaved(first: 0, saved: [-1]));
          // The start goes at once, the end 50 ms later.
          expect(h.client.hasUnsent, !notice);
          expect(shown(h), notice ? isEmpty : [1]);
          h.elapseMs(50);
          expect(h.client.hasUnsent, isFalse);
          expect(h.attempts.last.sent, notice ? isEmpty : [cStart(1, 1), cEnd]);
        });
      });

      test('the leave confirmation, ${notice ? 'with' : 'without'} the notice '
          'at the loss: doesn\'t ask while Reconnecting when every change is '
          'known applied (FR-34)', () {
        fakeAsync((async) {
          final h = Harness(async)
            ..receive(welcomeSaved(1, 11, unsaved: notice));
          dot(h, 1);
          h.receive(sAccepted(0));
          h.elapseMs(100);
          h.client.strokeDown(const Offset(3, 3)); // still pressed
          h.receive(sAccepted(1)); // so the end of the first was applied
          h.elapseMs(900);
          h.lose();
          expect(h.client.hasUnsent, isFalse);
          h.elapseMs(5000);
          expect(h.client.hasUnsent, isFalse);
        });
      });
    }

    test('Gap 1: after a ready whose record is ahead of the tab, the next join '
        'sends seen = first + saved.length and the new wake, and a new stroke '
        'gets its own identity; cut off before ready, the old seen and wake '
        '(FR-22, FR-31)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeSaved(1, 11));
        dot(h, 1);
        dot(h, 3);
        h.elapseMs(1000); // both sent whole, neither start answered
        expect(h.sent, hasLength(4));
        h.lose();
        expect((h.attempts.last.seen, h.attempts.last.wake), (0, 11));
        h.receive(welcomeSaved(1, 12));
        download(h, {5: 1, 6: 3});
        h.elapseMs(1000);
        loseAndRetry(h); // before `ready`
        expect((h.attempts.last.seen, h.attempts.last.wake), (0, 11));
        h.receive(welcomeSaved(1, 12));
        download(h, {5: 1, 6: 3});
        h.receive(readySaved(first: 0, saved: [5, 6]));
        dot(h, 8);
        h.elapseMs(1000);
        expect(h.attempts.last.sent, [cStart(8, 8), cEnd]);
        h.lose();
        expect((h.attempts.last.seen, h.attempts.last.wake), (2, 12));
        h.receive(welcomeSaved(1, 12));
        h.receive(sAccepted(7)); // the replay from start number 2
        download(h, {5: 1, 6: 3, 7: 8});
        h.receive(readySaved());
        h.elapseMs(1000);
        expect(h.attempts.last.sent, isEmpty);
        expect(
          [for (final s in h.board.strokes) (s.number, s.points.first)],
          [(5, 1.0), (6, 3.0), (7, 8.0)],
        );
        h.lose();
        expect((h.attempts.last.seen, h.attempts.last.wake), (3, 12));
      });
    });

    test('brought back with no record (first left out): a stroke on the board '
        'is not sent again, one that is not is, and seen stays (FR-22, FR-23, '
        'FR-31)', () {
      fakeAsync((async) {
        for (final kept in [true, false]) {
          final h = Harness(async)..receive(welcomeSaved(1, 11));
          dot(h, 1);
          h.receive(sAccepted(0));
          h.elapseMs(1000);
          h.lose();
          h.receive(welcomeSaved(1, 12));
          if (kept) download(h, {0: 1});
          h.receive(readySaved());
          h.elapseMs(1000);
          expect(h.attempts.last.sent, kept ? isEmpty : [cStart(1, 1), cEnd]);
          expect(shown(h), [1]);
          h.lose();
          expect(h.attempts.last.seen, 1);
        }
      });
    });

    test('brought back with a record that lists no start: still a record, so a '
        'start below its first counts as saved (FR-22)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeSaved(1, 11));
        dot(h, 1);
        h.receive(sAccepted(0));
        h.elapseMs(1000);
        h.lose();
        h.receive(welcomeSaved(1, 12)); // the stroke erased by someone since
        h.receive(readySaved(first: 1, saved: []));
        h.elapseMs(1000);
        expect(h.attempts.last.sent, isEmpty);
        expect(h.board.strokes, isEmpty);
        h.lose();
        expect(h.attempts.last.seen, 1);
      });
    });

    test('brought back: a cut stroke whose end was sent keeps its first part; '
        'the rest is sent without the notice at the loss and lost with it, '
        'and nothing is lost in a room that stayed alive (FR-23: S4)', () {
      fakeAsync((async) {
        for (final (int wake, bool notice) in [
          (12, false),
          (12, true),
          (11, true),
        ]) {
          final h = Harness(async)
            ..receive(welcomeSaved(1, 11, unsaved: notice));
          h.client.strokeDown(const Offset(1, 1));
          h.receive(sAccepted(0));
          h.elapseMs(50);
          h.client.strokeMove(const Offset(2, 2));
          h.client.strokeUp(null);
          h.elapseMs(1000);
          expect(h.sent, hasLength(3));
          h.lose();
          h.receive(welcomeSaved(1, wake));
          download(h, {0: 1});
          h.receive(
            wake == 11
                ? readySaved(cut: 0, count: 1)
                : readySaved(cut: 0, count: 1, first: 0, saved: [0]),
          );
          h.elapseMs(1000);
          final lost = notice && wake == 12;
          expect(
            h.attempts.last.sent,
            lost
                ? isEmpty
                : [
                    cStart(1, 1),
                    cPoints([2, 2]),
                    cEnd,
                  ],
          );
          expect(h.board.strokes, hasLength(lost ? 1 : 2));
        }
      });
    });

    for (final first in [false, true]) {
      for (final second in [false, true]) {
        for (final known in [false, true]) {
          for (final (String into, int life, int wake, int last) in [
            ('its own room life', 1, 12, 1),
            ('a new room life, then the same', 2, 21, 2),
            ('a new room life, then another', 2, 21, 3),
          ]) {
            test('G8: a second loss before ready, in $into; the notice at the '
                'first loss: $first, at the second: $second; '
                '${known ? 'an earlier stroke known applied' : 'none known '
                          'applied'} -> as the first loss says (FR-23, '
                'FR-34)', () {
              fakeAsync((async) {
                final h = Harness(async)..receive(welcomeSaved(1, 11));
                if (known) {
                  dot(h, 1);
                  h.receive(sAccepted(0));
                  h.elapseMs(100);
                }
                final n = known ? 1 : 0;
                dot(h, 3); // its end sent, not known applied: S3 or S5
                h.receive(sAccepted(n));
                h.elapseMs(100);
                if (first) h.receive(savingFails);
                h.elapseMs(1000);
                h.lose();
                dot(h, 5); // not sent: S1
                h.receive(welcomeSaved(life, wake, unsaved: second));
                if (life == 1 && known) download(h, {0: 1});
                h.elapseMs(1000);
                expect(h.client.notices.value.unsaved, second);
                loseAndRetry(h);
                expect(h.client.notices.value.unsaved, second); // FR-26
                expect(h.attempts.last.wake, 11);
                expect(h.attempts.last.seen, n + 1);
                expect(h.client.hasUnsent, isTrue);
                h.receive(welcomeSaved(last, last == 3 ? 31 : wake));
                if (last == 1) {
                  if (known) download(h, {0: 1});
                  h.receive(readySaved(first: 0, saved: [if (known) 0, -1]));
                } else {
                  h.receive(readySaved());
                }
                h.elapseMs(1000);
                expect(h.attempts.last.sent, [
                  if (!first) ...[cStart(3, 3), cEnd],
                  cStart(5, 5),
                  cEnd,
                ]);
                expect(shown(h), [if (known && last == 1) 1, if (!first) 3, 5]);
                expect(h.client.hasUnsent, isFalse);
              });
            });
          }
        }
      }
    }

    test('each loss of a full connection sets the notice at the loss anew '
        '(FR-23, Definitions)', () {
      fakeAsync((async) {
        for (final (bool before, bool now) in [(true, false), (false, true)]) {
          final h = Harness(async)
            ..receive(welcomeSaved(1, 11, unsaved: before));
          h.elapseMs(1000);
          h.lose();
          h.receive(welcomeSaved(1, 12, unsaved: now));
          h.receive(readySaved());
          dot(h, 1); // its end sent, not known applied
          h.elapseMs(1000);
          h.lose();
          h.receive(welcomeSaved(1, 13));
          h.receive(readySaved(first: 0, saved: [-1]));
          h.elapseMs(1000);
          expect(h.attempts.last.sent, now ? isEmpty : [cStart(1, 1), cEnd]);
        }
      });
    });

    test('G10: readmitted on day 29 into its room life and on day 31 into a '
        'new one, none of the strokes known applied is sent, and the same with '
        'no time in between: no clock is read for it (FR-31)', () {
      fakeAsync((async) {
        const day = 24 * 3600 * 1000;
        for (final (int away, int then) in [(29 * day, 2 * day), (0, 0)]) {
          final h = SleepyHarness(async)..receive(welcomeSaved(1, 11));
          dot(h, 1);
          h.receive(sAccepted(0));
          h.elapseMs(100);
          dot(h, 3);
          h.receive(sAccepted(1));
          h.elapseMs(1000);
          h.sleptMs += away;
          loseAndRetry(h);
          h.receive(welcomeSaved(1, 12));
          download(h, {0: 1, 1: 3});
          h.receive(readySaved(first: 0, saved: [0, 1]));
          h.elapseMs(1000);
          expect(shown(h), [1, 3]);
          h.sleptMs += then;
          loseAndRetry(h);
          expect(h.client.hasUnsent, isFalse);
          h.receive(welcomeSaved(2, 21));
          h.receive(readySaved());
          h.elapseMs(1000);
          expect(h.board.strokes, isEmpty);
          expect(h.sent, hasLength(4)); // the two strokes, once
        }
      });
    });

    for (final notice in [false, true]) {
      for (final (String then, int life, List<int>? saved) in [
        ('brought back with the first saved', 1, [0, -1]),
        ('brought back with neither saved', 1, [-1, -1]),
        ('a new room life', 2, null),
      ]) {
        test('Q36: an answer replayed in a readmission cut short counts for '
            'its own start only, ${notice ? 'with' : 'without'} the notice at '
            'the first loss; then $then (FR-23, FR-34)', () {
          fakeAsync((async) {
            final h = Harness(async)..receive(welcomeSaved(1, 11));
            dot(h, 1); // A
            h.receive(sAccepted(0));
            h.elapseMs(100);
            h.client.strokeDown(const Offset(3, 3)); // B, still pressed
            h.elapseMs(1000);
            expect(h.sentMessages, [cStart(1, 1), cEnd, cStart(3, 3)]);
            if (notice) h.receive(savingFails);
            h.lose();
            expect(h.attempts.last.seen, 1);
            // The same reading of the room, whose saves fail by now.
            h.receive(welcomeSaved(1, 11, unsaved: true));
            h.receive(sAccepted(1));
            h.elapseMs(1000);
            expect(h.client.hasUnsent, isTrue);
            loseAndRetry(h);
            expect((h.attempts.last.seen, h.attempts.last.wake), (2, 11));
            expect(h.client.hasUnsent, isTrue); // because of A
            h.receive(welcomeSaved(life, 12));
            final kept = saved?.first == 0;
            if (kept) download(h, {0: 1});
            h.receive(
              readySaved(first: saved == null ? null : 0, saved: saved),
            );
            h.elapseMs(1000);
            expect(h.attempts.last.sent, [
              if (!kept && !notice) ...[cStart(1, 1), cEnd],
              cStart(3, 3),
            ]);
            expect(shown(h), [if (kept || !notice) 1, 3]);
            h.client.strokeUp(null);
            h.elapseMs(1000);
            expect(h.attempts.last.sent.last, cEnd);
            expect(h.client.hasUnsent, isFalse);
          });
        });
      }
    }

    test('N3: with a start alone sent, its press still held, the browser asks '
        'before its answer is replayed and not after, also after the second '
        'loss (FR-34)', () {
      fakeAsync((async) {
        final h = Harness(async)..receive(welcomeSaved(1, 11));
        h.client.strokeDown(const Offset(3, 3));
        h.elapseMs(1000);
        h.lose();
        expect(h.client.hasUnsent, isTrue);
        h.receive(welcomeSaved(1, 11, unsaved: true));
        expect(h.client.hasUnsent, isTrue);
        h.receive(sAccepted(0));
        expect(h.client.hasUnsent, isFalse);
        loseAndRetry(h);
        expect(h.client.hasUnsent, isFalse);
      });
    });
  });
}
