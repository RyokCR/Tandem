import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:tandem/room_client.dart';
import 'package:tandem/room_state.dart';

const welcome = '{"type":"welcome","color":2}';
const full = '{"type":"full"}';
const ping = '{"type":"ping"}';
String cursor(int c, double x, double y) =>
    '{"type":"cursor","color":$c,"x":$x,"y":$y}';

/// A RoomClient over a fake socket under fake time. [sent] records what
/// reached the server side, with the fake time it arrived.
class Harness {
  Harness(this.async, {Duration deadline = const Duration(seconds: 10)}) {
    controller.foreign.stream.listen(
      (m) => sent.add((now(), m as String)),
      onDone: () => closed = true,
    );
    client = RoomClient(controller.local, deadline, now);
    async.flushMicrotasks();
  }

  final FakeAsync async;
  final controller = StreamChannelController<dynamic>();
  final sent = <(int, String)>[];
  var closed = false;
  late final RoomClient client;
  var _clockCalls = 0;

  int now() {
    // A timer that keeps re-arming at the same instant would hang elapse();
    // fail instead.
    if (++_clockCalls > 10000) fail('RoomClient never settles');
    return async.elapsed.inMilliseconds;
  }

  Status get status => client.state.value.status;
  List<String> get sentMessages => [for (final (_, m) in sent) m];

  void receive(Object raw) {
    controller.foreign.sink.add(raw);
    async.flushMicrotasks();
  }

  // Records compare maps by identity, so check the fields one by one.
  void expectState(Status status, Map<int, Offset> cursors) {
    expect(client.state.value.status, status);
    expect(client.state.value.cursors, cursors);
  }

  void elapseMs(int ms) => async.elapse(Duration(milliseconds: ms));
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

  test('full -> room-full, channel closed, never Disconnected after (FR-4, '
      'FR-20)', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(full);
      expect(h.status, Status.roomFull);
      expect(h.closed, isTrue);
      h.elapseMs(60000);
      expect(h.status, Status.roomFull);
      expect(h.sent, isEmpty);
    });
  });

  for (final (String name, void Function(Harness) end) in [
    ('error', (Harness h) => h.controller.foreign.sink.addError('refused')),
    ('done', (Harness h) => h.controller.foreign.sink.close()),
  ]) {
    test('stream $name while Connecting -> Disconnected at once, closed, no '
        'retry (FR-7, Q14)', () {
      fakeAsync((async) {
        final h = Harness(async);
        end(h);
        async.flushMicrotasks();
        expect(h.status, Status.disconnected);
        expect(h.closed, isTrue);
        h.elapseMs(60000);
        expect(h.status, Status.disconnected);
        expect(h.sent, isEmpty);
      });
    });
  }

  test('stream error while Connected -> Disconnected, cursors cleared, '
      'pending update dropped (FR-21)', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(welcome);
      h.receive(cursor(1, 5, 6));
      h.client.pointer(const Offset(1, 1));
      h.elapseMs(10);
      h.client.pointer(const Offset(2, 2)); // pending until t = 50
      h.controller.foreign.sink.addError('reset');
      async.flushMicrotasks();
      h.expectState(Status.disconnected, {});
      expect(h.closed, isTrue);
      h.elapseMs(1000);
      expect(h.sent, hasLength(1));
    });
  });

  test('no welcome by the deadline -> Disconnected and closed; a late welcome '
      'is ignored and nothing is sent (FR-7)', () {
    fakeAsync((async) {
      final h = Harness(async, deadline: const Duration(milliseconds: 7000));
      h.elapseMs(6999);
      expect(h.status, Status.connecting);
      h.elapseMs(1);
      expect(h.status, Status.disconnected);
      expect(h.closed, isTrue);
      h.receive(welcome);
      h.receive(ping);
      h.client.pointer(const Offset(3, 4));
      h.elapseMs(1000);
      expect(h.status, Status.disconnected);
      expect(h.sent, isEmpty);
    });
  });

  test('deadline already passed (<= 0) -> Disconnected at once (FR-7)', () {
    fakeAsync((async) {
      for (final d in [Duration.zero, const Duration(milliseconds: -5)]) {
        final h = Harness(async, deadline: d);
        expect(h.status, Status.disconnected);
        expect(h.closed, isTrue);
      }
    });
  });

  test('the deadline does nothing once Connected', () {
    fakeAsync((async) {
      final h = Harness(async);
      h.receive(welcome);
      h.elapseMs(9000);
      h.receive(ping);
      h.elapseMs(2000); // past the 10 s deadline
      expect(h.status, Status.connected);
      expect(h.closed, isFalse);
    });
  });

  test('25 s without messages -> Disconnected, cursors cleared, closed; every '
      'message restarts the watchdog (FR-21)', () {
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
      h.expectState(Status.disconnected, {});
      expect(h.closed, isTrue);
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
}
