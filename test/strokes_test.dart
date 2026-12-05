import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/protocol.g.dart';
import 'package:tandem/strokes.dart';

// Server messages (plan: Protocol).
Message start(int n, int color, double width, List<double> points) => Message(
  type: MessageType.START,
  stroke: n,
  color: color,
  width: width,
  points: points,
);
Message pointsMsg(int n, List<double> points) =>
    Message(type: MessageType.POINTS, stroke: n, points: points);
Message end(int n) => Message(type: MessageType.END, stroke: n);
Message accepted(int n) => Message(type: MessageType.ACCEPTED, stroke: n);
final refused = Message(type: MessageType.REFUSED);

/// What RoomClient puts on the wire (null and empty fields dropped).
List<Map<String, dynamic>> wire(List<Message> ms) => [
  for (final m in ms)
    m.toJson()..removeWhere((_, v) => v == null || v is List && v.isEmpty),
];

Map<String, dynamic> startWire(int color, double width, List<double> p) => {
  'type': 'start',
  'color': color,
  'width': width,
  'points': p,
};
Map<String, dynamic> pointsWire(List<double> p) => {
  'type': 'points',
  'points': p,
};
const endWire = {'type': 'end'};

/// Strokes as comparable values: [number, local, color, width, points, done].
List<List<Object?>> view(Board b) => [
  for (final s in b.strokes)
    [s.number, s.local, s.color, s.width, s.points, s.done],
];

/// An own stroke in progress / an own stroke ended, both unanswered.
Board pressed(Board b) => pressStroke(b, const Offset(1, 1), 0).board;
Board drawn(Board b) => releaseStroke(pressed(b), null, 0).board;

/// A board with [n] finished numbered strokes.
Board finished(int n) {
  var b = admittedBoard(0);
  for (var i = 0; i < n; i++) {
    b = applyStrokeMessage(
      applyStrokeMessage(b, start(i, 0, 4, [1, 1])),
      end(i),
    );
  }
  return b;
}

/// Test model of the Room's stroke handling (server/src/index.ts, D3): it
/// numbers starts in arrival order, answers the drawer with `accepted`,
/// forwards the stroke with its number to the others, and sends the board to
/// a joiner. Each tab's messages to and from the server wait in queues that
/// the test delivers one at a time, in the order it chooses.
class Sim {
  final boards = <int, Board>{};
  final up = <int, List<Message>>{};
  final down = <int, List<Message>>{};
  final strokes = <({int color, double width, List<double> points})>[];
  final _done = <int>{};
  final _drawing = <int, int>{};

  void join(int tab) {
    boards[tab] = admittedBoard(tab);
    up[tab] = [];
    down[tab] = [
      for (final (n, s) in strokes.indexed) ...[
        start(n, s.color, s.width, [...s.points]),
        if (_done.contains(n)) end(n),
      ],
    ];
  }

  void draw(int tab, StrokeStep Function(Board) step) {
    final r = step(boards[tab]!);
    boards[tab] = r.board;
    up[tab]!.addAll(r.send);
  }

  void serve(int tab) {
    final m = up[tab]!.removeAt(0);
    void others(Message Function() f) {
      for (final t in down.keys) {
        if (t != tab) down[t]!.add(f());
      }
    }

    switch (m.type) {
      case MessageType.START:
        final n = strokes.length;
        strokes.add((color: m.color!, width: m.width!, points: [...m.points!]));
        _drawing[tab] = n;
        down[tab]!.add(accepted(n));
        others(() => start(n, m.color!, m.width!, [...m.points!]));
      case MessageType.POINTS:
        final n = _drawing[tab]!;
        strokes[n].points.addAll(m.points!);
        others(() => pointsMsg(n, [...m.points!]));
      case MessageType.END:
        final n = _drawing.remove(tab)!;
        _done.add(n);
        others(() => end(n));
      default:
        fail('unexpected ${m.type}');
    }
  }

  void deliver(int tab) =>
      boards[tab] = applyStrokeMessage(boards[tab]!, down[tab]!.removeAt(0));

  void flush() {
    while (up.values.any((q) => q.isNotEmpty) ||
        down.values.any((q) => q.isNotEmpty)) {
      for (final t in up.keys) {
        if (up[t]!.isNotEmpty) serve(t);
      }
      for (final t in down.keys) {
        if (down[t]!.isNotEmpty) deliver(t);
      }
    }
  }

  /// Every board holds the server's strokes, numbered 0..n-1 in that order,
  /// with the same points, colors and widths (P3, FR-18).
  void expectSameBoards() {
    for (final b in boards.values) {
      expect(b.strokes.map((s) => s.number), [
        for (var n = 0; n < strokes.length; n++) n,
      ]);
      expect(
        [
          for (final s in b.strokes) [s.color, s.width, s.points, s.done],
        ],
        [
          for (final s in strokes) [s.color, s.width, s.points, true],
        ],
      );
    }
  }
}

void main() {
  test('emptyBoard and admittedBoard: no strokes; admission selects the own '
      'cursor color and Medium (FR-8, FR-12)', () {
    for (final b in [emptyBoard, admittedBoard(7)]) {
      expect(b.strokes, isEmpty);
      expect(b.drawing, isNull);
      expect(b.notice, isFalse);
    }
    final b = admittedBoard(7);
    expect(b.color, 7);
    expect(b.width, 4.0);
  });

  group('applyStrokeMessage', () {
    test('start with the next number adds that stroke as drawn so far '
        '(FR-17, FR-19)', () {
      final b = applyStrokeMessage(
        admittedBoard(0),
        start(0, 3, 8, [1, 2, 3, 4]),
      );
      expect(view(b), [
        [
          0,
          null,
          3,
          8.0,
          [1.0, 2.0, 3.0, 4.0],
          false,
        ],
      ]);
      expect(view(applyStrokeMessage(b, start(1, 5, 2, [9, 9]))).last, [
        1,
        null,
        5,
        2.0,
        [9.0, 9.0],
        false,
      ]);
    });

    test('a start with another number or missing fields changes nothing', () {
      final b = applyStrokeMessage(admittedBoard(0), start(0, 3, 4, [1, 2]));
      for (final m in [
        start(0, 3, 4, [1, 2]),
        start(2, 3, 4, [1, 2]),
        start(1, 3, 4, []),
        start(1, 3, 4, [1, 2, 3]),
        Message(type: MessageType.START, stroke: 1, color: 3, points: [1, 2]),
        Message(type: MessageType.START, stroke: 1, width: 4, points: [1, 2]),
        Message(type: MessageType.START, color: 3, width: 4, points: [1, 2]),
      ]) {
        expect(identical(applyStrokeMessage(b, m), b), isTrue);
      }
    });

    test('points append to a numbered stroke in progress, not to a finished '
        'or unknown one (FR-17)', () {
      var b = applyStrokeMessage(admittedBoard(0), start(0, 3, 4, [1, 2]));
      b = applyStrokeMessage(b, pointsMsg(0, [3, 4, 5, 6]));
      expect(view(b).single[4], [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
      expect(identical(applyStrokeMessage(b, pointsMsg(1, [7, 8])), b), isTrue);
      expect(identical(applyStrokeMessage(b, pointsMsg(0, [7])), b), isTrue);
      b = applyStrokeMessage(b, end(0));
      expect(identical(applyStrokeMessage(b, pointsMsg(0, [7, 8])), b), isTrue);
    });

    test('end finishes a numbered stroke; an unknown number changes nothing '
        '(FR-16, FR-20)', () {
      var b = applyStrokeMessage(admittedBoard(0), start(0, 3, 4, [1, 2]));
      expect(identical(applyStrokeMessage(b, end(1)), b), isTrue);
      b = applyStrokeMessage(b, end(0));
      expect(view(b).single[5], isTrue);
    });

    test('another drawer\'s start goes under the own unanswered strokes '
        '(D3, FR-18)', () {
      var b = drawn(admittedBoard(2));
      b = applyStrokeMessage(b, start(0, 5, 8, [9, 9]));
      expect(view(b), [
        [
          0,
          null,
          5,
          8.0,
          [9.0, 9.0],
          false,
        ],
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

    test('accepted numbers the oldest own unanswered stroke only when the '
        'number is the next one (D3, FR-18)', () {
      final two = drawn(drawn(admittedBoard(2)));
      final b = applyStrokeMessage(two, accepted(0));
      expect(b.strokes.map((s) => (s.number, s.local)), [(0, 0), (null, 1)]);
      expect(identical(applyStrokeMessage(two, accepted(1)), two), isTrue);
      final none = finished(1);
      expect(identical(applyStrokeMessage(none, accepted(1)), none), isTrue);
    });

    test('accepted while the own stroke is in progress: it keeps growing '
        '(FR-2)', () {
      var b = pressStroke(admittedBoard(2), const Offset(1, 1), 0).board;
      b = applyStrokeMessage(b, accepted(0));
      final r = moveStroke(b, const Offset(2, 2), 16);
      expect(wire(r.send), [
        pointsWire([2, 2]),
      ]);
      final done = releaseStroke(r.board, null, 20);
      expect(wire(done.send), [endWire]);
      expect(view(done.board), [
        [
          0,
          0,
          2,
          4.0,
          [1.0, 1.0, 2.0, 2.0],
          true,
        ],
      ]);
    });

    test('refused removes the oldest own unanswered stroke, even if ended, '
        'and shows the notice (FR-24)', () {
      var b = applyStrokeMessage(admittedBoard(2), start(0, 5, 4, [9, 9]));
      b = pressed(drawn(b));
      b = applyStrokeMessage(b, refused);
      expect(b.notice, isTrue);
      expect(b.strokes.map((s) => (s.number, s.local)), [(0, null), (null, 1)]);
      expect(b.drawing, 1);
      // Refusing the stroke in progress ends it there: the held button draws
      // nothing more (FR-28).
      b = applyStrokeMessage(b, refused);
      expect(b.strokes.map((s) => s.number), [0]);
      expect(b.drawing, isNull);
      final move = moveStroke(b, const Offset(5, 5), 100);
      expect(identical(move.board, b), isTrue);
      expect(move.send, isEmpty);
      expect(releaseStroke(b, const Offset(5, 5), 100).send, isEmpty);
    });

    test('refused with no own unanswered stroke changes nothing', () {
      final b = finished(1);
      expect(identical(applyStrokeMessage(b, refused), b), isTrue);
    });

    test('other message types change nothing', () {
      final b = drawn(finished(1));
      for (final t in [
        MessageType.WELCOME,
        MessageType.FULL,
        MessageType.CURSOR,
        MessageType.HIDE,
        MessageType.PING,
        MessageType.PONG,
      ]) {
        final m = Message(type: t, stroke: 1, color: 1, x: 1, y: 1);
        expect(identical(applyStrokeMessage(b, m), b), isTrue);
      }
    });
  });

  group('drawing', () {
    test('a press starts a stroke in the selected color and width at the '
        'position rounded to 0.1 (FR-1, FR-9, FR-13, D4)', () {
      final b = withSelection(admittedBoard(3), width: 8);
      final r = pressStroke(b, const Offset(12.34, 56.789), 1000);
      expect(wire(r.send), [
        startWire(3, 8, [12.3, 56.8]),
      ]);
      expect(view(r.board), [
        [
          null,
          0,
          3,
          8.0,
          [12.3, 56.8],
          false,
        ],
      ]);
      expect(r.board.drawing, 0);
    });

    test('a press while drawing changes nothing (a second finger)', () {
      final b = pressed(admittedBoard(0));
      final r = pressStroke(b, const Offset(5, 5), 100);
      expect(identical(r.board, b), isTrue);
      expect(r.send, isEmpty);
    });

    test('a move 15 ms after the last point is dropped, 16 ms is recorded '
        '(FR-2, Definitions: point)', () {
      var b = pressStroke(admittedBoard(0), Offset.zero, 1000).board;
      final sends = <Message>[];
      for (final (t, x) in [
        (1015, 1.0),
        (1016, 2.0),
        (1031, 3.0),
        (1032, 4.0),
      ]) {
        final r = moveStroke(b, Offset(x, x), t);
        if (t == 1015 || t == 1031) expect(identical(r.board, b), isTrue);
        b = r.board;
        sends.addAll(r.send);
      }
      expect(view(b).single[4], [0.0, 0.0, 2.0, 2.0, 4.0, 4.0]);
      expect(wire(sends), [
        pointsWire([2, 2]),
        pointsWire([4, 4]),
      ]);
    });

    test('moves are rounded to 0.1 (D4)', () {
      final b = pressStroke(admittedBoard(0), Offset.zero, 0).board;
      final r = moveStroke(b, const Offset(263.98000000000002, 0.04), 16);
      expect(view(r.board).single[4], [0.0, 0.0, 264.0, 0.0]);
      expect(wire(r.send), [
        pointsWire([264, 0]),
      ]);
    });

    test(
      'a release at a new position records it at once, then ends (FR-3)',
      () {
        final b = pressStroke(admittedBoard(0), Offset.zero, 0).board;
        final r = releaseStroke(b, const Offset(5.01, 5), 1);
        expect(wire(r.send), [
          pointsWire([5, 5]),
          endWire,
        ]);
        expect(view(r.board).single, [
          null,
          0,
          0,
          4.0,
          [0.0, 0.0, 5.0, 5.0],
          true,
        ]);
        expect(r.board.drawing, isNull);
      },
    );

    test('a release at the last point (after rounding) or off the board only '
        'ends (FR-3, Definitions: point)', () {
      final b = pressStroke(admittedBoard(0), const Offset(1, 1), 0).board;
      for (final p in [const Offset(1.04, 0.96), null]) {
        final r = releaseStroke(b, p, 100);
        expect(wire(r.send), [endWire]);
        expect(view(r.board).single[4], [1.0, 1.0]);
        expect(view(r.board).single[5], isTrue);
      }
    });

    test('a click is a stroke of one point (edge case)', () {
      final p = pressStroke(admittedBoard(4), const Offset(7, 8), 0);
      final r = releaseStroke(p.board, const Offset(7, 8), 90);
      expect(wire([...p.send, ...r.send]), [
        startWire(4, 4, [7, 8]),
        endWire,
      ]);
      expect(view(r.board), [
        [
          null,
          0,
          4,
          4.0,
          [7.0, 8.0],
          true,
        ],
      ]);
    });

    test('a stroke ends at its 500th point; moving and releasing then do '
        'nothing (FR-22, FR-28)', () {
      var b = pressStroke(admittedBoard(0), Offset.zero, 0).board;
      late StrokeStep r;
      for (var i = 1; i < 500; i++) {
        expect(b.drawing, isNotNull);
        r = moveStroke(b, Offset(i.toDouble(), 0), 16 * i);
        b = r.board;
      }
      expect(wire(r.send), [
        pointsWire([499, 0]),
        endWire,
      ]);
      expect(b.strokes.single.points, hasLength(1000));
      expect(b.strokes.single.done, isTrue);
      expect(b.drawing, isNull);
      final move = moveStroke(b, const Offset(600, 0), 16 * 500);
      expect(identical(move.board, b), isTrue);
      expect(move.send, isEmpty);
      expect(releaseStroke(b, const Offset(600, 0), 16 * 500).send, isEmpty);
    });

    test('a release that gives the 500th point ends the stroke once '
        '(FR-22)', () {
      var b = pressStroke(admittedBoard(0), Offset.zero, 0).board;
      for (var i = 1; i < 499; i++) {
        b = moveStroke(b, Offset(i.toDouble(), 0), 16 * i).board;
      }
      final r = releaseStroke(b, const Offset(600, 0), 16 * 499);
      expect(wire(r.send), [
        pointsWire([600, 0]),
        endWire,
      ]);
      expect(r.board.strokes.single.points, hasLength(1000));
    });

    test('moving off the board ends the stroke; moving back with the button '
        'held draws nothing until a new press (FR-3, FR-28)', () {
      var b = pressStroke(admittedBoard(0), Offset.zero, 0).board;
      final off = moveStroke(b, null, 5);
      expect(wire(off.send), [endWire]);
      b = off.board;
      expect(b.drawing, isNull);
      expect(b.strokes.single.done, isTrue);
      final back = moveStroke(b, const Offset(10, 10), 100);
      expect(identical(back.board, b), isTrue);
      expect(back.send, isEmpty);
      final up = releaseStroke(b, const Offset(10, 10), 110);
      expect(identical(up.board, b), isTrue);
      expect(up.send, isEmpty);
      final again = pressStroke(b, const Offset(20, 20), 200);
      expect(wire(again.send), [
        startWire(0, 4, [20, 20]),
      ]);
      expect(again.board.drawing, 1);
    });

    test('a move with no stroke in progress does nothing', () {
      final b = admittedBoard(0);
      final r = moveStroke(b, const Offset(1, 1), 0);
      expect(identical(r.board, b), isTrue);
      expect(r.send, isEmpty);
    });

    test('a press with 500 strokes on the board, finished and in progress, '
        'shows the notice and sends nothing (FR-23)', () {
      final full = finished(500);
      final r = pressStroke(full, const Offset(1, 1), 0);
      expect(r.send, isEmpty);
      expect(r.board.notice, isTrue);
      expect(strokeCount(r.board), 500);

      final last = pressStroke(finished(499), const Offset(1, 1), 0);
      expect(wire(last.send), [
        startWire(0, 4, [1, 1]),
      ]);
      expect(last.board.notice, isFalse);
      final b = applyStrokeMessage(
        releaseStroke(last.board, null, 1).board,
        start(499, 1, 4, [2, 2]), // a stroke in progress from someone else
      );
      expect(strokeCount(b), 501);
      final r2 = pressStroke(b, const Offset(1, 1), 2);
      expect(r2.send, isEmpty);
      expect(r2.board.notice, isTrue);
    });

    test('a selection change mid-stroke applies only to the next stroke '
        '(FR-9, FR-13)', () {
      var b = pressStroke(admittedBoard(1), Offset.zero, 0).board;
      b = withSelection(b, color: 6, width: 2);
      b = moveStroke(b, const Offset(3, 3), 16).board;
      b = releaseStroke(b, null, 20).board;
      expect(view(b).single.sublist(2, 4), [1, 4.0]);
      final r = pressStroke(b, const Offset(5, 5), 30);
      expect(wire(r.send), [
        startWire(6, 2, [5, 5]),
      ]);
      expect(view(r.board).last.sublist(2, 4), [6, 2.0]);
    });
  });

  test('withSelection changes only the selection given (FR-9, FR-13)', () {
    final b = (
      strokes: pressed(admittedBoard(1)).strokes,
      drawing: 0,
      lastPointMs: 7,
      nextLocal: 1,
      color: 1,
      width: 4.0,
      notice: true,
    );
    final c = withSelection(b, color: 9);
    expect((c.color, c.width), (9, 4.0));
    final w = withSelection(c, width: 8);
    expect((w.color, w.width), (9, 8.0));
    expect(
      (w.strokes, w.drawing, w.lastPointMs, w.nextLocal, w.notice),
      (b.strokes, 0, 7, 1, true),
    );
  });

  test('endOwnStroke ends the own stroke in progress and keeps every stroke '
      '(FR-3, FR-6)', () {
    var b = applyStrokeMessage(admittedBoard(0), start(0, 5, 4, [9, 9]));
    b = pressed(b);
    final e = endOwnStroke(b);
    expect(e.drawing, isNull);
    expect(view(e), [
      [
        0,
        null,
        5,
        4.0,
        [9.0, 9.0],
        false,
      ],
      [
        null,
        0,
        0,
        4.0,
        [1.0, 1.0],
        true,
      ],
    ]);
    expect(identical(endOwnStroke(e), e), isTrue);
  });

  test('strokeCount counts finished and in-progress strokes, numbered and '
      'own (FR-23)', () {
    var b = finished(1);
    b = applyStrokeMessage(b, start(1, 0, 4, [1, 1]));
    b = pressed(drawn(b));
    expect(strokeCount(b), 4);
  });

  test('finishedPrefix counts the leading numbered finished strokes (D7)', () {
    var b = finished(1);
    b = applyStrokeMessage(b, start(1, 0, 4, [1, 1]));
    b = applyStrokeMessage(
      applyStrokeMessage(b, start(2, 0, 4, [1, 1])),
      end(2),
    );
    expect(finishedPrefix(b), 1);
    b = applyStrokeMessage(b, end(1));
    expect(finishedPrefix(b), 3);
    b = drawn(b);
    expect(finishedPrefix(b), 3);
    b = applyStrokeMessage(b, accepted(3));
    expect(finishedPrefix(b), 4);
    expect(finishedPrefix(admittedBoard(0)), 0);
  });

  test('overBoard: inside the board and outside every excluded rectangle '
      '(Definitions: over the board)', () {
    const size = Size(100, 50);
    final excluded = [
      const Rect.fromLTWH(8, 8, 40, 40),
      const Rect.fromLTWH(60, 0, 10, 10),
    ];
    for (final (p, over) in [
      (Offset.zero, true),
      (const Offset(99.9, 49.9), true),
      (const Offset(100, 10), false),
      (const Offset(10, 50), false),
      (const Offset(-0.1, 10), false),
      (const Offset(8, 8), false),
      (const Offset(47.9, 20), false),
      (const Offset(48, 20), true),
      (const Offset(65, 5), false),
    ]) {
      expect(overBoard(p, size, excluded), over, reason: '$p');
    }
    expect(overBoard(const Offset(20, 20), size, []), isTrue);
  });

  group('P3 order test: drawers, an observer and a joiner end with the same '
      'board (P3, P9, FR-17 to FR-19)', () {
    test('own strokes answered after and before another drawer\'s start', () {
      final sim = Sim()
        ..join(0)
        ..join(1)
        ..join(2);
      List<int?> numbers(int tab) => [
        for (final s in sim.boards[tab]!.strokes) s.number,
      ];
      // A (tab 0) and B (tab 1) press; B's start reaches the server first.
      sim.draw(0, (b) => pressStroke(b, const Offset(10, 10), 0));
      sim.draw(1, (b) => pressStroke(b, const Offset(20, 20), 0));
      sim.serve(1);
      sim.serve(0);
      sim.deliver(0); // B's start(0) before A's accepted(1): A's on top
      expect(numbers(0), [0, null]);
      sim.deliver(0); // accepted(1)
      expect(numbers(0), [0, 1]);
      sim.draw(0, (b) => moveStroke(b, const Offset(11, 12), 16));
      sim.draw(0, (b) => releaseStroke(b, const Offset(13, 14), 20));
      // A draws again and is answered before B's next start.
      sim.draw(0, (b) => pressStroke(b, const Offset(30, 30), 100));
      while (sim.up[0]!.isNotEmpty) {
        sim.serve(0);
      }
      while (sim.down[0]!.isNotEmpty) {
        sim.deliver(0);
      }
      sim.draw(1, (b) => releaseStroke(b, null, 110));
      sim.serve(1); // B's end
      sim.draw(1, (b) => pressStroke(b, const Offset(40, 40), 120));
      sim.serve(1); // B's second stroke is 3
      sim.deliver(0);
      sim.deliver(0);
      expect(numbers(0), [0, 1, 2, 3]);
      // A joiner arrives while A's stroke 2 and B's stroke 3 are in progress.
      sim.join(3);
      sim.draw(0, (b) => moveStroke(b, const Offset(31, 32), 140));
      sim.draw(1, (b) => moveStroke(b, const Offset(41, 42), 140));
      sim.draw(0, (b) => releaseStroke(b, null, 150));
      sim.draw(1, (b) => releaseStroke(b, const Offset(43, 44), 150));
      sim.flush();
      expect(sim.strokes, hasLength(4));
      sim.expectSameBoards();
    });

    test('random interleavings of drawing, serving and delivering', () {
      for (var seed = 0; seed < 300; seed++) {
        final random = Random(seed);
        final sim = Sim()
          ..join(0)
          ..join(1)
          ..join(2);
        final joinAt = random.nextInt(80);
        var now = 0;
        Offset? pos() => random.nextInt(8) == 0
            ? null
            : Offset(random.nextDouble() * 1000, random.nextDouble() * 600);
        for (var step = 0; step < 80; step++) {
          if (step == joinAt) sim.join(3);
          now += random.nextInt(30);
          final tab = random.nextInt(2);
          switch (random.nextInt(4)) {
            case 0:
              final width = [2.0, 4.0, 8.0][random.nextInt(3)];
              if (sim.boards[tab]!.drawing == null) {
                sim.draw(
                  tab,
                  (b) => pressStroke(
                    withSelection(b, width: width),
                    pos() ?? Offset.zero,
                    now,
                  ),
                );
              } else if (random.nextInt(4) == 0) {
                sim.draw(tab, (b) => releaseStroke(b, pos(), now));
              } else {
                sim.draw(tab, (b) => moveStroke(b, pos(), now));
              }
            case 1:
              if (sim.up[tab]!.isNotEmpty) sim.serve(tab);
            default:
              final ready = [
                for (final t in sim.down.keys)
                  if (sim.down[t]!.isNotEmpty) t,
              ];
              if (ready.isNotEmpty) {
                sim.deliver(ready[random.nextInt(ready.length)]);
              }
          }
        }
        for (final tab in [0, 1]) {
          sim.draw(tab, (b) => releaseStroke(b, null, now));
        }
        sim.flush();
        sim.expectSameBoards();
      }
    });
  });
}
