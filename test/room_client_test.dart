import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:tandem/room_client.dart';
import 'package:tandem/room_state.dart';
import 'package:tandem/strokes.dart';

const welcome = '{"type":"welcome","color":2}';
const full = '{"type":"full"}';
const ping = '{"type":"ping"}';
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

/// Strokes as comparable values: [number, local, color, width, points, done].
List<List<Object?>> view(Board b) => [
  for (final s in b.strokes)
    [s.number, s.local, s.color, s.width, s.points, s.done],
];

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
  Board get board => client.board.value;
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
          h.receive('{"type":"welcome","color":$c}');
          expect((h.board.color, h.board.width), (c, 4.0));
          expect(h.board.strokes, isEmpty);
          expect(h.board.notice, isFalse);
        }
      });
    });

    test('stroke and selection calls do nothing unless Connected (FR-5)', () {
      fakeAsync((async) {
        final connecting = Harness(async);
        tryDraw(connecting);
        expect(connecting.status, Status.connecting);
        expect(view(connecting.board), isEmpty);
        expect(connecting.sent, isEmpty);

        final roomFull = Harness(async)..receive(full);
        tryDraw(roomFull);
        expect(view(roomFull.board), isEmpty);
        expect(roomFull.sent, isEmpty);

        final lost = Harness(async)..receive(welcome);
        lost.controller.foreign.sink.addError('reset');
        async.flushMicrotasks();
        tryDraw(lost);
        expect(lost.status, Status.disconnected);
        expect(view(lost.board), isEmpty);
        expect((lost.board.color, lost.board.width), (2, 4.0));
        expect(lost.sent, isEmpty);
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
      test('$name mid-stroke -> Disconnected at once, the stroke ends, every '
          'stroke stays, nothing more is sent (FR-3, FR-6, FR-27)', () {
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
          expect(h.status, Status.disconnected);
          expect(h.closed, isTrue);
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
              [1.0, 1.0, 2.0, 2.0],
              true,
            ],
          ]);
          expect(h.board.drawing, isNull);
          h.client.strokeMove(const Offset(3, 3));
          h.client.strokeDown(const Offset(4, 4));
          h.elapseMs(60000);
          expect(view(h.board), hasLength(2));
          expect(h.sentMessages, [
            '{"color":2,"points":[1.0,1.0],"type":"start","width":4.0}',
          ]);
        });
      });
    }
  });
}
