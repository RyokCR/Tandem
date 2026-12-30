import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/protocol.g.dart';
import 'package:tandem/stretches.dart';
import 'package:tandem/stroke_outbox.dart';
import 'package:tandem/strokes.dart';

// Client messages as strokes.dart queues them (each `points` one point).
Message start(double x, double y) =>
    Message(type: MessageType.START, color: 3, width: 4, points: [x, y]);
Message pt(double x, double y) =>
    Message(type: MessageType.POINTS, points: [x, y]);
final end = Message(type: MessageType.END);

/// The bytes RoomClient._send puts on the wire (nulls and empty lists
/// dropped).
String encode(Message m) => jsonEncode(
  m.toJson()..removeWhere((_, v) => v == null || (v is List && v.isEmpty)),
);

StrokeOutbox queued(List<Message> q, [int? lastSentMs]) => queueStroke(
  (
    queue: const [],
    inFlight: const [],
    held: const [],
    awaiting: const [],
    startSentMs: const {},
    nextSeq: 0,
    seen: 0,
    lastSentMs: lastSentMs,
    sent: const [],
    starts: (first: 0, locals: const []),
  ),
  q,
  null,
);

typedef Change = StrokeOutbox Function(StrokeOutbox);

/// RoomClient's calls into the outbox (003 plan, RoomClient additions).
Change queue(List<Message> ms, [int? local]) =>
    (o) => queueStroke(o, ms, local);
Change remove(List<Stroke> ss) =>
    (o) => queueRemovals(o, ss);

/// Spec 005: an erase step's cut of [s] (as it was before the step): the
/// newly erased [runs] and [exact] spans.
Cut cutOf(Stroke s, List<int> runs, [List<Span> exact = const []]) =>
    (stroke: s, runs: runs, exact: exact);
Change cutting(List<Cut> cs) =>
    (o) => queueRemovals(o, const [], cs);

/// An erase message as it reaches the wire: [entries] parallel to [ns].
String partsJson(List<int> ns, List<String> entries) =>
    '{"parts":[${entries.map((e) => '"$e"').join(',')}],'
    '"strokes":[${ns.join(',')}],"type":"erase"}';

/// Runs of 500 one-stretch parts: every other stretch from [offset] (0 or
/// 1), the most one removal can carry (005 FR-23); from 0 the longest entry.
List<int> heaviest([int offset = 0]) => [
  for (var k = 0; k < 500; k++) ...[offset + 2 * k, offset + 2 * k + 1],
];

/// The next answer, which must be for own stroke [local] (004 D6).
Change answer(int local, int? number) => (o) {
  final r = takeAnswer(o, number);
  expect(r.local, local);
  return r.outbox;
};

/// A finished stroke on the board: another's (numbered) or the tab's own
/// ([local]; [number] once accepted).
Stroke other(int number) => (
  number: number,
  local: null,
  color: 3,
  width: 4,
  points: const [0, 0],
  done: true,
  before: 0,
  parts: const [],
  exact: null,
  lengthBefore: 0,
);
Stroke own(int local, [int? number]) => (
  number: number,
  local: local,
  color: 3,
  width: 4,
  points: const [0, 0],
  done: true,
  before: 0,
  parts: const [],
  exact: null,
  lengthBefore: 0,
);

/// [o] after a readmission to a room that stayed alive (006 FR-23), whose
/// board shows the finished strokes [others], in identity order, with the own
/// strokes [mine] on the tab's: what was in flight at the loss is back in one
/// queue with the rest.
StrokeOutbox stayedAlive(
  StrokeOutbox o, {
  List<Stroke> mine = const [],
  List<int> others = const [],
}) {
  Board board(List<Stroke> strokes) => (
    strokes: strokes,
    drawing: null,
    lastPointMs: emptyBoard.lastPointMs,
    nextLocal: mine.length,
    color: 3,
    width: 4,
    notice: false,
    tool: Tool.draw,
    eraser: defaultEraserHit,
    erase: null,
    unstarted: null,
    unsure: const {},
  );
  return readmit(
    board(mine),
    board([for (final n in others) other(n)]),
    o,
    returned: const StayedAlive(),
    noticeAtLoss: false,
  ).outbox;
}

/// Drives [nextStrokeSend] like RoomClient's pump: each change is applied at
/// its time and pumped, with a pump at every wakeAtMs before the next one;
/// stops at an expiry (RoomClient ends the connection). Fails with a clear
/// message instead of hanging when a wake would never settle.
({List<(int, Message)> sent, int? expiredAt}) drive(List<(int, Change)> cs) {
  var o = emptyOutbox;
  int? wake, expiredAt;
  final sent = <(int, Message)>[];
  var steps = 0;
  void pump(int now) {
    if (++steps > 100000) fail('outbox never settles: too many wakes');
    final r = nextStrokeSend(o, now);
    o = r.outbox;
    if (r.expired) {
      expiredAt = now;
      wake = null;
      return;
    }
    if (r.send != null) sent.add((now, r.send!));
    final w = r.wakeAtMs;
    if (w != null && w <= now) {
      fail('outbox never settles: wake at $w is not after $now');
    }
    wake = w;
  }

  for (final (t, change) in cs) {
    while (expiredAt == null && wake != null && wake! < t) {
      pump(wake!);
    }
    if (expiredAt != null) break;
    o = change(o);
    pump(t);
  }
  while (expiredAt == null && wake != null) {
    pump(wake!);
  }
  return (sent: sent, expiredAt: expiredAt);
}

/// Spec 002's driver: batches of stroke messages, no removals.
List<(int, Message)> run(List<(int, List<Message>)> batches) =>
    drive([for (final (t, ms) in batches) (t, queue(ms))]).sent;

List<(int, String)> wire(List<(int, Message)> sent) => [
  for (final (t, m) in sent) (t, encode(m)),
];

const startJson = '{"color":3,"points":[0.0,0.0],"type":"start","width":4.0}';
const endJson = '{"type":"end"}';
// Spec 005 FR-22: a whole removal per identity, "" in parts.
String eraseJson(List<int> ns) =>
    '{"parts":[${ns.map((_) => '""').join(',')}],'
    '"strokes":[${ns.join(',')}],"type":"erase"}';

List<double> pointsOf(Iterable<Message> ms) => [
  for (final m in ms) ...?m.points,
];

/// The stream a sequence of messages carries: starts, single points and ends.
List<String> tokens(Iterable<Message> ms) => [
  for (final m in ms) ...[
    if (m.type == MessageType.START) 'start',
    for (var i = 0; i < (m.points?.length ?? 0); i += 2)
      '${m.points![i]},${m.points![i + 1]}',
    if (m.type == MessageType.END) 'end',
  ],
];

void main() {
  test('empty queue: nothing sent, no wake (FR-15)', () {
    final r = nextStrokeSend(emptyOutbox, 1000);
    expect(r.send, isNull);
    expect(r.wakeAtMs, isNull);
    final after = nextStrokeSend(queued([], 990), 1000);
    expect(after.send, isNull);
    expect(after.wakeAtMs, isNull);
  });

  test('first send goes out at once; nothing left -> no wake', () {
    final s = start(1, 2);
    final r = nextStrokeSend(queued([s]), 1000);
    expect(r.send, same(s));
    expect(r.wakeAtMs, isNull);
    expect(r.outbox.queue, isEmpty);
    expect(r.outbox.lastSentMs, 1000);
  });

  test('a send 50 ms or more after the last goes out; at 49 ms it waits for '
      'lastSent + 50 (FR-15)', () {
    final o = queued([end], 1000);
    final early = nextStrokeSend(o, 1049);
    expect(early.send, isNull);
    expect(early.wakeAtMs, 1050);
    expect(early.outbox, o);
    expect(nextStrokeSend(o, 1050).send, same(end));
    expect(nextStrokeSend(o, 1200).send, same(end));
  });

  test('start and end are sent alone; leading points merge in order, with '
      'stroke boundaries kept (FR-15)', () {
    final sent = run([
      (0, [start(1, 1), pt(2, 2), pt(3, 3), end, start(9, 9), pt(8, 8)]),
    ]);
    expect(sent.map((s) => s.$1), [0, 50, 100, 150, 200]);
    expect(sent.map((s) => encode(s.$2)), [
      '{"color":3,"points":[1.0,1.0],"type":"start","width":4.0}',
      '{"points":[2.0,2.0,3.0,3.0],"type":"points"}',
      '{"type":"end"}',
      '{"color":3,"points":[9.0,9.0],"type":"start","width":4.0}',
      '{"points":[8.0,8.0],"type":"points"}',
    ]);
  });

  test('a delayed send with 25 points waiting: 10, 10, 5 at 50 ms steps, in '
      'order, none lost (FR-15, edge case)', () {
    final ps = [for (var i = 0; i < 25; i++) pt(i.toDouble(), i + 0.5)];
    final r = nextStrokeSend(queued(ps, 0), 500);
    expect(r.send!.points!.length, 20);
    expect(r.wakeAtMs, 550);
    expect(r.outbox.queue.length, 15);
    final sent = run([(500, ps)]);
    expect(sent.map((s) => s.$1), [500, 550, 600]);
    expect(sent.map((s) => s.$2.points!.length ~/ 2), [10, 10, 5]);
    expect(sent.every((s) => s.$2.type == MessageType.POINTS), isTrue);
    expect(pointsOf(sent.map((s) => s.$2)), pointsOf(ps));
  });

  test('start, points and end are never sent < 50 ms apart (FR-15, FR-16)', () {
    final sent = run([
      (0, [start(0, 0)]),
      (16, [pt(1, 1)]),
      (32, [pt(2, 2)]),
      (40, [end]),
      (45, [start(5, 5)]),
    ]);
    expect(sent.map((s) => s.$1), [0, 50, 100, 150]);
    expect(sent.map((s) => s.$2.type), [
      MessageType.START,
      MessageType.POINTS,
      MessageType.END,
      MessageType.START,
    ]);
  });

  test('an end queued alone goes out no later than 50 ms after it is queued '
      '(FR-16)', () {
    expect(
      run([
        (0, [start(0, 0)]),
        (10, [end]),
      ]).last,
      (50, end),
    );
    expect(
      run([
        (0, [start(0, 0)]),
        (49, [end]),
      ]).last,
      (50, end),
    );
    expect(
      run([
        (0, [start(0, 0)]),
        (80, [end]),
      ]).last,
      (80, end),
    );
  });

  test('a stroke ending with points still waiting: the first remaining send '
      'within 50 ms, then the rest 50 ms apart, end last (FR-16)', () {
    final sent = run([
      (0, [start(0, 0)]),
      (16, [pt(1, 1)]),
      (60, [pt(2, 2), end]),
    ]);
    expect(sent.map((s) => s.$1), [0, 50, 100, 150]);
    expect(encode(sent[2].$2), '{"points":[2.0,2.0],"type":"points"}');
    expect(sent.last.$2, same(end));
  });

  test('worst case: 10 points at maximal-length coordinates encode to <= 1024 '
      'bytes (FR-15, FR-25)', () {
    // Longest coordinate text after 0.1 px rounding in 0..100000 (D4).
    var longest = '';
    for (var k = 0; k <= 1000000; k++) {
      final s = jsonEncode(k / 10);
      if (s.length > longest.length) longest = s;
    }
    expect(longest, '100000.0');
    final ps = [for (var i = 0; i < 12; i++) pt(100000, 100000)];
    final send = nextStrokeSend(queued(ps), 0).send!;
    expect(send.points!.length, 20);
    final bytes = utf8.encode(encode(send)).length;
    // Every field at its largest, on top of the 10 points.
    final padded = Message(
      type: MessageType.ACCEPTED,
      stroke: 499,
      color: 9,
      width: 8,
      x: 100000,
      y: 100000,
      points: send.points,
    );
    final paddedBytes = utf8.encode(encode(padded)).length;
    printOnFailure('send $bytes bytes, padded $paddedBytes bytes');
    // ignore: avoid_print
    print('worst-case send: $bytes bytes; every field maxed: $paddedBytes');
    expect(bytes, lessThanOrEqualTo(1024));
    expect(paddedBytes, lessThanOrEqualTo(1024));
  });

  test('random drawing: sends >= 50 ms apart, <= 10 points and <= 1024 bytes '
      'each, every message out in order, a send within 50 ms of each queueing '
      '(FR-15, FR-16)', () {
    final random = Random(2);
    for (var round = 0; round < 200; round++) {
      final batches = <(int, List<Message>)>[];
      var t = random.nextInt(1000);
      for (var s = 0; s < 1 + random.nextInt(3); s++) {
        batches.add((t, [start(t / 10, 1)]));
        for (var i = 0; i < random.nextInt(40); i++) {
          // Bursts model a tab that was busy (many points at once).
          t += random.nextBool() ? 16 + random.nextInt(30) : 0;
          batches.add((t, [pt(random.nextInt(1000000) / 10, i / 10)]));
        }
        t += random.nextInt(60);
        batches.add((t, random.nextBool() ? [pt(7, 7), end] : [end]));
        t += random.nextInt(200);
      }
      final queuedMs = [for (final b in batches) ...b.$2];
      final sent = run(batches);
      for (var i = 1; i < sent.length; i++) {
        expect(sent[i].$1 - sent[i - 1].$1, greaterThanOrEqualTo(50));
      }
      for (final (_, m) in sent) {
        expect(m.points?.length ?? 0, lessThanOrEqualTo(20));
        expect(utf8.encode(encode(m)).length, lessThanOrEqualTo(1024));
      }
      expect(tokens(sent.map((s) => s.$2)), tokens(queuedMs));
      for (final (bt, _) in batches) {
        expect(
          sent.any((s) => s.$1 >= bt && s.$1 <= bt + 50),
          isTrue,
          reason: 'no send within 50 ms of $bt',
        );
      }
    }
  });

  // Spec 003 (plan D5).

  test('removals go out as erase messages in removal order, sharing the 50 ms '
      'spacing with stroke sends, each within 50 ms of the later of its oldest '
      'removal and the previous send (FR-12)', () {
    final r = drive([
      (0, queue([start(0, 0), end])),
      (10, remove([other(5), other(2)])),
      (20, remove([other(9)])),
      (300, remove([other(1)])),
      (310, queue([start(0, 0)])),
    ]);
    expect(wire(r.sent), [
      (0, startJson),
      (50, endJson),
      (100, eraseJson([5, 2, 9])),
      (300, eraseJson([1])),
      (350, startJson),
    ]);
  });

  test('25 removals at once: 10, 10, 5 at 50 ms steps, in order (FR-12)', () {
    final r = drive([
      (0, remove([for (var i = 0; i < 25; i++) other(24 - i)])),
    ]);
    expect(r.sent.map((s) => s.$1), [0, 50, 100]);
    expect(r.sent.map((s) => s.$2.strokes!.length), [10, 10, 5]);
    expect(
      [for (final s in r.sent) ...s.$2.strokes!],
      [for (var i = 0; i < 25; i++) 24 - i],
    );
    expect(maxErasePerSend, 10);
  });

  test('10 16-digit identities encode to <= 1024 bytes (FR-12)', () {
    // Distinct strokes: removals of one stroke join (005 FR-13).
    final big = [for (var i = 0; i < 12; i++) other(9007199254740991 - i)];
    final send = nextStrokeSend(queueRemovals(emptyOutbox, big), 0).send!;
    expect(send.strokes!.length, 10);
    final bytes = utf8.encode(encode(send)).length;
    // ignore: avoid_print
    print('largest erase send: $bytes bytes');
    expect(bytes, lessThanOrEqualTo(1024));
  });

  test("an own unanswered stroke's removal is held and goes out only after "
      'accepted, behind its end, with the accepted identity (FR-13)', () {
    final early = drive([
      (0, queue([start(0, 0)], 0)),
      (10, queue([pt(1, 1), end])),
      (20, remove([own(0)])),
      (30, answer(0, 7)),
    ]);
    expect(wire(early.sent), [
      (0, startJson),
      (50, '{"points":[1.0,1.0],"type":"points"}'),
      (100, endJson),
      (150, eraseJson([7])),
    ]);
    final late = drive([
      (0, queue([start(0, 0), end], 0)),
      (60, remove([own(0)])),
      (400, answer(0, 7)),
    ]);
    expect(wire(late.sent), [
      (0, startJson),
      (50, endJson),
      (400, eraseJson([7])),
    ]);
    // Accepted before the removal: not held.
    final answered = drive([
      (0, queue([start(0, 0), end], 0)),
      (60, answer(0, 7)),
      (70, remove([own(0, 7)])),
    ]);
    expect(wire(answered.sent).last, (100, eraseJson([7])));
  });

  test("an own stroke's held removal is dropped on refusal (FR-13)", () {
    final r = drive([
      (0, queue([start(0, 0), end], 0)),
      (60, remove([own(0)])),
      (400, answer(0, null)),
      (6000, queue([start(0, 0)])),
    ]);
    expect(r.expiredAt, isNull);
    expect(wire(r.sent), [(0, startJson), (50, endJson), (6000, startJson)]);
  });

  test("a refused stroke's queued points and end are dropped, not sent, with "
      'its held removal; other strokes still go (004 FR-12, Definitions: '
      'dropped change; 002 FR-24)', () {
    final r = drive([
      (0, queue([start(0, 0)], 0)),
      (10, queue([pt(1, 1), pt(2, 2)], 0)),
      (15, remove([own(0)])),
      (20, queue([end], 0)),
      (30, queue([start(5, 5), end], 1)),
      (40, answer(0, null)),
    ]);
    expect(r.expiredAt, isNull);
    expect(wire(r.sent), [
      (0, startJson),
      (50, '{"color":3,"points":[5.0,5.0],"type":"start","width":4.0}'),
      (100, endJson),
    ]);
    var o = queueStroke(emptyOutbox, [start(0, 0)], 0);
    o = nextStrokeSend(o, 0).outbox;
    o = queueStroke(o, [pt(1, 1), end], 0);
    o = queueRemovals(o, [other(9)]);
    o = queueStroke(o, [start(5, 5)], 1);
    final t = takeAnswer(o, null);
    expect(t.local, 0);
    expect(
      [for (final i in t.outbox.queue) encode(i.message)],
      [
        eraseJson([9]),
        '{"color":3,"points":[5.0,5.0],"type":"start","width":4.0}',
      ],
    );
    // Accepted: its queued items stay.
    expect(takeAnswer(o, 7).outbox.queue, hasLength(4));
  });

  test('a stroke started behind a held removal sends nothing until it is '
      'released and sent, then within 50 ms (FR-30)', () {
    final r = drive([
      (0, queue([start(0, 0), end], 0)),
      (60, remove([own(0)])),
      (100, queue([start(5, 5)], 1)),
      (116, queue([pt(6, 6)])),
      (130, queue([end])),
      (1000, answer(0, 7)),
    ]);
    expect(r.sent.map((s) => s.$1), [0, 50, 1000, 1050, 1100, 1150]);
    expect(encode(r.sent[2].$2), eraseJson([7]));
    expect(r.sent[3].$2.type, MessageType.START);
    expect(r.sent[3].$2.points, [5, 5]);
    expect(encode(r.sent[4].$2), '{"points":[6.0,6.0],"type":"points"}');
    expect(encode(r.sent[5].$2), endJson);
  });

  test('a stroke held behind a removal that is dropped goes out at once when '
      'the spacing allows (FR-30)', () {
    final r = drive([
      (0, queue([start(0, 0), end], 0)),
      (60, remove([own(0)])),
      (100, queue([start(5, 5), end], 1)),
      (1000, answer(0, null)),
    ]);
    expect(r.sent.map((s) => s.$1), [0, 50, 1000, 1050]);
    expect(r.sent[2].$2.points, [5, 5]);
  });

  test('later removals pass a held stroke (FR-12, FR-30)', () {
    final r = drive([
      (0, queue([start(0, 0), end], 0)),
      (60, remove([own(0)])),
      (100, queue([start(5, 5), end], 1)),
      (200, remove([other(3)])),
      (1000, answer(0, 7)),
    ]);
    expect(r.sent.map((s) => s.$1), [0, 50, 200, 1000, 1050, 1100]);
    expect(encode(r.sent[2].$2), eraseJson([3]));
    expect(encode(r.sent[3].$2), eraseJson([7]));
    expect(r.sent[4].$2.points, [5, 5]);
  });

  test('held strokes go out in start order, each behind the removals pending '
      'when it started; one erased while held is never sent, nor its removal '
      '(FR-13, FR-30; 004 FR-24, Q26)', () {
    final r = drive([
      (0, queue([start(0, 0), end], 0)),
      (60, remove([own(0)])),
      (100, queue([start(1, 1), end], 1)),
      (150, remove([own(1)])),
      (200, queue([start(2, 2), end], 2)),
      (1000, answer(0, 7)),
      (1300, answer(2, 8)),
    ]);
    expect(r.expiredAt, isNull);
    expect(
      [for (final (t, m) in r.sent) (t, '${m.strokes ?? m.points}')],
      [
        (0, '[0.0, 0.0]'),
        (50, 'null'),
        (1000, '[7]'),
        (1050, '[2.0, 2.0]'),
        (1100, 'null'),
      ],
    );
  });

  test('expiry: exactly 5000 ms after the held stroke\'s start was sent (not '
      '4999), never while that start is unsent, with a wake at the deadline '
      '(FR-32)', () {
    // Queued and erased before anything was sent: never sent, so no expiry
    // however late (004 FR-24, Q26).
    final unsent = queueRemovals(
      queueStroke(queueStroke(emptyOutbox, [start(0, 0)], 0), [end], 0),
      [own(0)],
    );
    final none = nextStrokeSend(unsent, 1000000);
    expect(none.expired, isFalse);
    expect(none.send, isNull);
    expect(none.wakeAtMs, isNull);
    // Erased once its start was sent: held, and the clock runs.
    var o = queueStroke(queueStroke(emptyOutbox, [start(0, 0)], 0), [end], 0);
    var r = nextStrokeSend(o, 1000000);
    expect(r.expired, isFalse);
    expect(r.send!.type, MessageType.START);
    expect(r.wakeAtMs, 1000050);
    r = nextStrokeSend(queueRemovals(r.outbox, [own(0)]), 1000050);
    expect(r.send, same(end));
    expect(r.wakeAtMs, 1005000);
    o = r.outbox;
    final before = nextStrokeSend(o, 1004999);
    expect(before.expired, isFalse);
    expect(before.send, isNull);
    expect(before.wakeAtMs, 1005000);
    final at = nextStrokeSend(o, 1005000);
    expect(at.expired, isTrue);
    expect(at.send, isNull);
    expect(nextStrokeSend(o, 1009000).expired, isTrue);
    expect(answerTimeoutMs, 5000);
    // Answered in time: no expiry; a stroke held behind it is never sent.
    expect(nextStrokeSend(answer(0, 7)(o), 1005000).expired, isFalse);
    final lost = drive([
      (0, queue([start(0, 0), end], 0)),
      (60, remove([own(0)])),
      (2000, queue([start(5, 5), end], 1)),
    ]);
    expect(lost.expiredAt, 5000);
    expect(lost.sent.map((s) => s.$1), [0, 50]);
  });

  test('random drawing and erasing, whole and in part (005): sends >= 50 ms '
      'apart; erases of <= 10 strokes and <= 1024 bytes, one unsent removal '
      'a stroke carrying everything cut of it since its last one, in the order removals became sendable, each '
      'within 50 ms of the later of its oldest removal and the previous send; '
      'own removals after their end and acceptance, dropped on refusal; an own '
      'stroke erased before its start was sent never sent, nor its removal; '
      "the other stroke messages all out once in order, a refused stroke's "
      'only those sent before its refusal; no stroke send ahead of a removal '
      'pending when it started, its start within 50 ms of the later of their '
      'sending or dropping and the previous send (FR-12, FR-13, FR-30; 004 '
      'FR-12, FR-24, Q26)', () {
    final random = Random(3);
    var heldAccepted = 0, heldDropped = 0, blockedStarts = 0, erases = 0;
    var unsentDropped = 0, refusedCut = 0, cutsMade = 0, joined = 0;
    var checkedAfterStart = 0; // items checked after their start was sent
    for (var round = 0; round < 300; round++) {
      var o = emptyOutbox;
      int? wake;
      final sent = <(int, Message)>[];
      final queuedStroke = <(int, Message)>[]; // local, message
      final startSent = <int>{}, dropped = <int>{};
      final rems = <_Rem>[];
      final sendable = <_Rem>[]; // in the order they became sendable
      final heldBy = <int, _Rem>{};
      final blockers = <int, List<_Rem>>{};
      final queuedAt = <int, int>{}, endAt = <int, int>{};
      final numberOf = <int, int>{};
      final refused = <int>{}, erased = <int>{}, done = <int>[];
      // Tokens of each own stroke sent, and how many went out before its
      // refusal: the rest are dropped changes, never sent (004 FR-12).
      final sentTokens = <int, int>{}, cutAt = <int, int>{};
      final others = [for (var i = 0; i < 30; i++) 1000 + i];
      final answers = <(int, int, int?)>[]; // time, local, number
      var lastAnswer = 0;
      int? sending;

      void pump(int now) {
        final r = nextStrokeSend(o, now);
        expect(r.expired, isFalse);
        o = r.outbox;
        final m = r.send;
        if (m != null) {
          final prev = sent.isEmpty ? null : sent.last.$1;
          if (prev != null) expect(now - prev, greaterThanOrEqualTo(50));
          sent.add((now, m));
          if (m.type == MessageType.ERASE) {
            erases++;
            expect(m.strokes!.length, inInclusiveRange(1, 10));
            expect(utf8.encode(encode(m)).length, lessThanOrEqualTo(1024));
            final first = sendable.indexWhere((x) => x.sentAt == null);
            expect(first, isNot(-1));
            expect(
              first + m.strokes!.length,
              lessThanOrEqualTo(sendable.length),
            );
            final carried = sendable.sublist(first, first + m.strokes!.length);
            expect(m.strokes, [for (final x in carried) x.number]);
            expect(m.parts, [
              for (final x in carried)
                x.runs == null ? '' : encodeRuns(x.runs!),
            ]);
            expect(
              now,
              lessThanOrEqualTo(
                max(carried.first.availableAt!, prev ?? 0) + 50,
              ),
            );
            for (final x in carried) {
              x.sentAt = now;
              if (x.local != null) {
                expect(endAt[x.local], isNotNull);
                expect(now, greaterThan(endAt[x.local]!));
              }
            }
          } else {
            if (m.type == MessageType.START) {
              final l = m.points![0].toInt();
              sending = l;
              startSent.add(l);
              final bs = blockers[l]!;
              if (bs.isNotEmpty) blockedStarts++;
              final resolved = [for (final x in bs) x.sentAt ?? x.droppedAt];
              expect(resolved, everyElement(isNotNull));
              final latest = [
                queuedAt[l]!,
                prev ?? 0,
                ...resolved.cast<int>(),
              ].reduce(max);
              expect(now, lessThanOrEqualTo(latest + 50));
              lastAnswer = max(lastAnswer, now + 1 + random.nextInt(400));
              answers.add((
                lastAnswer,
                l,
                random.nextInt(6) == 0 ? null : 2000 + l,
              ));
            }
            if (m.type == MessageType.END) endAt[sending!] = now;
            sentTokens[sending!] =
                (sentTokens[sending!] ?? 0) + tokens([m]).length;
          }
        }
        // Why an own removal can never overtake its stroke's end (003
        // FR-13, 005 FR-14): once a stroke's start has been sent, no pending
        // removal has a smaller seq than its remaining items, so they are
        // never held back and go out ahead of any removal naming it.
        final pending = [
          for (final h in o.held) h.seq,
          for (final i in o.queue)
            if (i.message.type == MessageType.ERASE) i.seq,
        ];
        for (final i in o.queue) {
          if (i.message.type != MessageType.ERASE &&
              startSent.contains(i.local)) {
            expect(pending, everyElement(greaterThanOrEqualTo(i.seq)));
            checkedAfterStart++;
          }
        }
        final w = r.wakeAtMs;
        if (w != null) expect(w, greaterThan(now));
        wake = w;
      }

      void onAnswer(int t, int l, int? n) {
        if (n == null) {
          refused.add(l);
          cutAt[l] = sentTokens[l] ?? 0;
        } else {
          numberOf[l] = n;
        }
        final r = takeAnswer(o, n);
        expect(r.local, l);
        o = r.outbox;
        final h = heldBy.remove(l);
        if (h == null) return;
        if (n == null) {
          h.droppedAt = t;
          heldDropped++;
        } else {
          h.number = n;
          h.availableAt = t;
          sendable.add(h);
          heldAccepted++;
        }
      }

      /// The stroke's removal not yet sent or dropped, if any (005 FR-13:
      /// at most one).
      _Rem? unsentOf(Stroke s) => rems
          .where(
            (x) =>
                x.sentAt == null &&
                x.droppedAt == null &&
                (s.local != null
                    ? x.local == s.local
                    : x.local == null && x.number == s.number),
          )
          .firstOrNull;

      void onErase(int t) {
        final cands = <Stroke>[
          for (final n in others) other(n),
          for (final l in done)
            if (!erased.contains(l) && !refused.contains(l))
              own(l, numberOf[l]),
        ]..shuffle(random);
        if (cands.isEmpty) return;
        final ss = cands.take(1 + random.nextInt(min(12, cands.length)));
        final removed = <Stroke>[];
        final cuts = <Cut>[];
        for (final s in ss) {
          if (random.nextInt(3) != 0) {
            removed.add(s);
            continue;
          }
          // Spec 005: a cut, never leaving nothing (runs within 1…999).
          final List<int> runs;
          if (random.nextInt(4) == 0) {
            final from = 1 + random.nextInt(2);
            runs = [
              for (var k = 0; from + 2 * k + 1 <= 999; k++) ...[
                from + 2 * k,
                from + 2 * k + 1,
              ],
            ];
          } else {
            final a = 1 + random.nextInt(990);
            runs = [a, a + 1 + random.nextInt(8)];
          }
          cuts.add(cutOf(s, runs));
        }
        // queueRemovals takes the whole removals first, then the cuts.
        for (final s in removed) {
          if (s.local == null) {
            others.remove(s.number);
          } else {
            erased.add(s.local!);
          }
          final unsent =
              s.local != null &&
              s.number == null &&
              !startSent.contains(s.local);
          final prior = unsentOf(s);
          if (prior != null) {
            // 005 FR-13: the whole removal takes the unsent one's place.
            prior.runs = null;
            joined++;
            if (unsent) {
              // 005 FR-15, 004 FR-24: erased completely before any send.
              prior.droppedAt = t;
              heldBy.remove(s.local);
              dropped.add(s.local!);
              unsentDropped++;
            }
            continue;
          }
          final x = _Rem(s.local, s.number);
          rems.add(x);
          if (unsent) {
            // 004 FR-24: never sent, so neither is its removal.
            x.droppedAt = t;
            dropped.add(s.local!);
            unsentDropped++;
          } else if (s.local != null && s.number == null) {
            heldBy[s.local!] = x;
          } else {
            x.availableAt = t;
            sendable.add(x);
          }
        }
        for (final c in cuts) {
          final s = c.stroke;
          cutsMade++;
          final prior = unsentOf(s);
          if (prior != null) {
            prior.runs = unionRuns(prior.runs!, c.runs);
            joined++;
            continue;
          }
          final x = _Rem(s.local, s.number)..runs = c.runs;
          rems.add(x);
          if (s.local != null && s.number == null) {
            // Held, also before any send (005 FR-15).
            heldBy[s.local!] = x;
          } else {
            x.availableAt = t;
            sendable.add(x);
          }
        }
        o = queueRemovals(o, removed, cuts);
      }

      void draw(List<Message> ms, int l) {
        // A refusal ends the stroke in progress (answerStroke clears
        // `drawing`), so nothing more of it is queued.
        if (refused.contains(l)) return;
        queuedStroke.addAll([for (final m in ms) (l, m)]);
        o = queueStroke(o, ms, l);
      }

      final script = <(int, void Function())>[];
      var t = random.nextInt(100);
      var nextLocal = 0;
      for (var k = 0; k < 4 + random.nextInt(12); k++) {
        if (random.nextBool()) {
          final l = nextLocal++, t0 = t;
          script.add((
            t0,
            () {
              blockers[l] = [
                for (final x in rems)
                  if (x.sentAt == null && x.droppedAt == null) x,
              ];
              queuedAt[l] = t0;
              draw([start(l.toDouble(), 0)], l);
            },
          ));
          for (var i = 0; i < random.nextInt(20); i++) {
            t += random.nextBool() ? 16 + random.nextInt(30) : 0;
            final p = pt(l.toDouble(), i / 10);
            script.add((t, () => draw([p], l)));
          }
          t += random.nextInt(60);
          script.add((
            t,
            () {
              draw([end], l);
              done.add(l);
            },
          ));
        } else {
          final te = t;
          script.add((te, () => onErase(te)));
        }
        t += random.nextInt(random.nextBool() ? 60 : 400);
      }

      var i = 0, a = 0, steps = 0;
      while (true) {
        if (++steps > 100000) fail('outbox never settles');
        final u = i < script.length ? script[i].$1 : null;
        final an = a < answers.length ? answers[a].$1 : null;
        final times = [u, an, wake].whereType<int>();
        if (times.isEmpty) break;
        final now = times.reduce(min);
        if (an == now) {
          final (_, l, n) = answers[a++];
          onAnswer(now, l, n);
        } else if (u == now) {
          script[i++].$2();
        }
        pump(now);
      }

      expect(o.queue, isEmpty);
      expect(o.held, isEmpty);
      expect(o.awaiting, isEmpty);
      expect(o.startSentMs, isEmpty);
      expect(startSent.intersection(dropped), isEmpty);
      expect(
        rems.every((x) => (x.sentAt == null) != (x.droppedAt == null)),
        isTrue,
      );
      expect(
        tokens(sent.map((s) => s.$2).where((m) => m.type != MessageType.ERASE)),
        [
          for (final l in {for (final (l, _) in queuedStroke) l})
            if (!dropped.contains(l))
              ...tokens([
                for (final (k, m) in queuedStroke)
                  if (k == l) m,
              ]).take(cutAt[l] ?? 1 << 30),
        ],
      );
      for (final MapEntry(key: l, value: c) in cutAt.entries) {
        final all = tokens([
          for (final (k, m) in queuedStroke)
            if (k == l) m,
        ]).length;
        if (c < all) refusedCut++;
      }
    }
    // ignore: avoid_print
    print(
      'held accepted $heldAccepted, dropped $heldDropped, blocked starts '
      '$blockedStarts, erase sends $erases, dropped unsent $unsentDropped, '
      'refused with items dropped $refusedCut, cuts $cutsMade, joined '
      '$joined, items checked after their start $checkedAfterStart',
    );
    expect(heldAccepted, greaterThan(50));
    expect(heldDropped, greaterThan(10));
    expect(blockedStarts, greaterThan(50));
    expect(unsentDropped, greaterThan(5));
    expect(refusedCut, greaterThan(5));
    expect(cutsMade, greaterThan(500));
    expect(joined, greaterThan(100));
    expect(checkedAfterStart, greaterThan(1000));
  });

  // Spec 005 (plan D6, Algorithm: Outbox order and packing).

  group('removals of parts (005 D6)', () {
    StrokeOutbox sendAt(StrokeOutbox o, int now) {
      final r = nextStrokeSend(o, now);
      expect(r.send, isNotNull, reason: 'a send at $now');
      return r.outbox;
    }

    List<String> encoded(List<OutboxItem> items) => [
      for (final i in items) encode(i.message),
    ];
    List<int> seqs(List<OutboxItem> items) => [for (final i in items) i.seq];
    int bytes(Message m) => utf8.encode(encode(m)).length;

    /// Held entries as lists (records compare lists by identity).
    List<List<Object?>> heldOf(StrokeOutbox o) => [
      for (final h in o.held) [h.local, h.seq, h.runs],
    ];

    /// [sent] carries [removals] (identity, entry) in order, each message at
    /// most 10 removals and 1024 bytes, and each but the last as full as
    /// allowed: the next removal would break one of the limits.
    void expectPacked(List<Message> sent, List<(int, String)> removals) {
      expect([
        for (final m in sent)
          for (var k = 0; k < m.strokes!.length; k++)
            (m.strokes![k], m.parts![k]),
      ], removals);
      var at = 0;
      for (final m in sent) {
        expect(m.strokes!.length, inInclusiveRange(1, 10));
        expect(m.parts!.length, m.strokes!.length);
        expect(m.strokes!.toSet().length, m.strokes!.length);
        expect(bytes(m), lessThanOrEqualTo(1024));
        at += m.strokes!.length;
        if (at < removals.length) {
          final (n, e) = removals[at];
          final more = Message(
            type: MessageType.ERASE,
            strokes: [...m.strokes!, n],
            parts: [...m.parts!, e],
          );
          expect(
            more.strokes!.length > 10 || bytes(more) > 1024,
            isTrue,
            reason: 'a message of ${m.strokes!.length} had room for $n',
          );
        }
      }
    }

    test('a drag along strokes: what is erased of each and not sent is one '
        'removal, at the place of its first part erased, one per message '
        '(FR-13)', () {
      var o = cutting([
        cutOf(other(5), [10, 12]),
      ])(emptyOutbox);
      o = sendAt(o, 0);
      expect(encoded(o.inFlight), [
        partsJson(
          [5],
          [
            encodeRuns([10, 12]),
          ],
        ),
      ]);
      o = cutting([
        cutOf(other(5), [12, 14]),
        cutOf(other(6), [0, 2]),
      ])(o);
      o = cutting([
        cutOf(other(6), [2, 4]),
        cutOf(other(5), [14, 16]),
      ])(o);
      o = cutting([
        cutOf(other(5), [20, 22]),
      ])(o);
      expect(encoded(o.queue), [
        partsJson(
          [5],
          [
            encodeRuns([12, 16, 20, 22]),
          ],
        ),
        partsJson(
          [6],
          [
            encodeRuns([0, 4]),
          ],
        ),
      ]);
      expect(seqs(o.queue), [1, 2]);
      expect(o.nextSeq, 3);
      final r = nextStrokeSend(o, 50);
      expect(
        encode(r.send!),
        partsJson(
          [5, 6],
          [
            encodeRuns([12, 16, 20, 22]),
            encodeRuns([0, 4]),
          ],
        ),
      );
      expect(r.outbox.queue, isEmpty);
    });

    test('a whole removal replaces the stroke\'s unsent removal in its place '
        '(FR-13, FR-28)', () {
      var o = cutting([
        cutOf(other(5), [10, 12]),
        cutOf(other(6), [0, 2]),
      ])(emptyOutbox);
      o = queueRemovals(o, [other(5)]);
      expect(encoded(o.queue), [
        eraseJson([5]),
        partsJson(
          [6],
          [
            encodeRuns([0, 2]),
          ],
        ),
      ]);
      expect(seqs(o.queue), [0, 1]);
      expect(o.nextSeq, 2);
    });

    test('cuts of an own unanswered stroke join its held removal in place; '
        'released with its runs at accepted; a whole removal replaces it in '
        'place (FR-13, FR-14)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0);
      o = sendAt(o, 0); // its start awaits an answer
      o = cutting([
        cutOf(own(0), [100, 110]),
      ])(o);
      expect(heldOf(o), [
        [
          0,
          0,
          [100, 110],
        ],
      ]);
      o = queueRemovals(o, [other(3)]); // seq 1
      o = queueStroke(o, [start(5, 5), end], 1); // seq 2, behind both
      o = cutting([
        cutOf(own(0), [105, 120]),
      ])(o);
      expect(heldOf(o), [
        [
          0,
          0,
          [100, 120],
        ],
      ]);
      expect(o.nextSeq, 2);

      final held = o;
      final r = drive([(0, (_) => held), (1000, answer(0, 7))]);
      expect(wire(r.sent), [
        (50, endJson),
        (100, eraseJson([3])),
        (
          1000,
          partsJson(
            [7],
            [
              encodeRuns([100, 120]),
            ],
          ),
        ),
        (1050, '{"color":3,"points":[5.0,5.0],"type":"start","width":4.0}'),
        (1100, endJson),
      ]);

      final whole = queueRemovals(held, [own(0)]);
      expect(whole.held, [(local: 0, seq: 0, runs: null)]);
      expect(whole.nextSeq, 2);
      final released = takeAnswer(whole, 7).outbox;
      expect(encoded(released.queue).last, eraseJson([7]));
      expect(released.queue.last.seq, 0);
    });

    test('a removal returned by a loss absorbs the later unsent removals of '
        'its stroke, at the earlier place and seq; one removal of a stroke '
        'per message (FR-13)', () {
      var o = cutting([
        cutOf(other(5), [10, 20]),
      ])(emptyOutbox);
      o = sendAt(o, 0); // in flight, seq 0
      o = cutting([
        cutOf(other(5), [30, 40]),
      ])(o); // seq 1
      o = sendAt(o, 50); // in flight too
      o = cutting([
        cutOf(other(9), [0, 5]),
        cutOf(other(5), [50, 60]),
      ])(o); // seq 2, 3
      o = queueRemovals(o, [other(4)]); // seq 4
      o = lostConnection(o);
      expect(o.inFlight, isEmpty);
      // Apart until the next `ready` (006 FR-23, FR-34).
      expect(seqs(o.sent), [0, 1]);
      expect(seqs(o.queue), [2, 3, 4]);
      o = stayedAlive(o, others: [4, 5, 9]);
      expect(encoded(o.queue), [
        partsJson(
          [5],
          [
            encodeRuns([10, 20, 30, 40, 50, 60]),
          ],
        ),
        partsJson(
          [9],
          [
            encodeRuns([0, 5]),
          ],
        ),
        eraseJson([4]),
      ]);
      expect(seqs(o.queue), [0, 2, 4]);
      final r = nextStrokeSend(o, 100);
      expect(r.send!.strokes, [5, 9, 4]);

      // A whole removal made since: the returned removal becomes whole.
      var w = cutting([
        cutOf(other(5), [10, 20]),
      ])(emptyOutbox);
      w = sendAt(w, 0);
      w = queueStroke(w, [start(0, 0), end], null); // seq 1
      w = queueRemovals(w, [other(5)]); // seq 1
      w = stayedAlive(lostConnection(w), others: [5]);
      expect(encoded(w.queue), [
        eraseJson([5]),
        startJson,
        endJson,
      ]);
      expect(seqs(w.queue), [0, 1, 1]);
    });

    test('packing: at most 10 removals and 1024 bytes a message, in order, '
        'each message as full as allowed (FR-13, FR-22)', () {
      List<Message> sendsOf(List<Cut> cuts, [List<Stroke> removed = const []]) {
        final r = drive([(0, (o) => queueRemovals(o, removed, cuts))]);
        expect(
          [for (final s in r.sent) s.$1],
          [for (var k = 0; k < r.sent.length; k++) 50 * k],
        );
        return [for (final s in r.sent) s.$2];
      }

      // By count: 12 small cuts go 10, then 2.
      final small = [
        for (var n = 0; n < 12; n++) cutOf(other(n), [n, n + 3]),
      ];
      final bySize = sendsOf(small);
      expect([for (final m in bySize) m.strokes!.length], [10, 2]);
      expectPacked(bySize, [
        for (final c in small) (c.stroke.number!, encodeRuns(c.runs)),
      ]);

      // By bytes: the longest entry, 16-digit identities: 5, then 2.
      const id = 9007199254740991;
      expect(encodeRuns(heaviest()).length, 169);
      final heavy = [
        for (var i = 0; i < 7; i++) cutOf(other(id - i), heaviest()),
      ];
      final byBytes = sendsOf(heavy);
      expect([for (final m in byBytes) m.strokes!.length], [5, 2]);
      expectPacked(byBytes, [
        for (final c in heavy) (c.stroke.number!, encodeRuns(c.runs)),
      ]);

      // Random mixes of sizes and whole removals, all queued at once.
      final random = Random(5);
      var bytesBound = 0;
      for (var round = 0; round < 200; round++) {
        final cuts = <Cut>[];
        final removed = <Stroke>[];
        final expected = <(int, String)>[];
        final count = 1 + random.nextInt(40);
        for (var k = 0; k < count; k++) {
          final n = random.nextBool() ? id - k : k;
          if (random.nextInt(5) == 0) {
            removed.add(other(n));
            continue;
          }
          final List<int> runs;
          switch (random.nextInt(3)) {
            case 0:
              runs = heaviest(random.nextInt(2));
            case 1:
              final a = random.nextInt(900);
              runs = [
                for (var j = 0; j < 1 + random.nextInt(40); j++) ...[
                  a + 2 * j,
                  a + 2 * j + 1,
                ],
              ];
            default:
              final a = random.nextInt(990);
              runs = [a, a + 1 + random.nextInt(9)];
          }
          cuts.add(cutOf(other(n), runs));
        }
        // Whole removals first, then the cuts, as queueRemovals takes them.
        for (final s in removed) {
          expected.add((s.number!, ''));
        }
        for (final c in cuts) {
          expected.add((c.stroke.number!, encodeRuns(c.runs)));
        }
        final sent = sendsOf(cuts, removed);
        expectPacked(sent, expected);
        for (var k = 0; k + 1 < sent.length; k++) {
          if (sent[k].strokes!.length < 10) bytesBound++;
        }
      }
      expect(bytesBound, greaterThan(20));
    });

    test('a removal with no runs yet (only exact spans, D5) keeps its place '
        'but is never sent: later removals pass it, later strokes wait; a cut '
        'with runs makes it sendable (FR-13)', () {
      var o = cutting([
        cutOf(other(5), const [], const [(from: 1.0, to: 2.0)]),
      ])(emptyOutbox); // seq 0
      o = queueRemovals(o, [other(6)]); // seq 1
      o = queueStroke(o, [start(0, 0), end], null); // seq 2
      var r = nextStrokeSend(o, 0);
      expect(encode(r.send!), eraseJson([6]));
      r = nextStrokeSend(r.outbox, 50);
      expect(r.send, isNull);
      expect(r.wakeAtMs, isNull);
      expect(hasUnsent(r.outbox), isTrue);
      o = cutting([
        cutOf(other(5), [3, 4]),
      ])(r.outbox);
      expect(seqs(o.queue), [0, 2, 2]);
      r = nextStrokeSend(o, 60);
      expect(
        encode(r.send!),
        partsJson(
          [5],
          [
            encodeRuns([3, 4]),
          ],
        ),
      );
      r = nextStrokeSend(r.outbox, 110);
      expect(encode(r.send!), startJson);
    });

    test('ceiling: 500 removals of 500 parts each, with 16-digit identities, '
        'go out in at most 200 erase messages (100: 5 each), each <= 1024 '
        'bytes, in order; a stroke started behind them goes within 10 s of '
        'pacing (FR-13, FR-21)', () {
      const id = 9007199254740991;
      final cuts = [
        for (var i = 0; i < 500; i++) cutOf(other(id - i), heaviest(i % 2)),
      ];
      final r = drive([
        (0, cutting(cuts)),
        (0, queue([start(0, 0), end])),
      ]);
      final erases = [
        for (final s in r.sent)
          if (s.$2.type == MessageType.ERASE) s,
      ];
      final startAt = r.sent
          .firstWhere((s) => s.$2.type == MessageType.START)
          .$1;
      // ignore: avoid_print
      print(
        'ceiling: ${erases.length} erase messages, largest '
        '${erases.map((s) => bytes(s.$2)).reduce(max)} bytes, start at '
        '$startAt ms',
      );
      expect(erases.length, lessThanOrEqualTo(200));
      expect(erases.length, 100);
      expectPacked(
        [for (final s in erases) s.$2],
        [for (final c in cuts) (c.stroke.number!, encodeRuns(c.runs))],
      );
      expect(startAt, lessThanOrEqualTo(10000));
      expect(startAt, 5000);
      expect(wire(r.sent).last, (5050, endJson));
    });

    test('FR-15: an own stroke partly erased before any of its changes was '
        'sent goes as drawn, then its removal; erased completely, neither '
        '(004 FR-24 unchanged)', () {
      final drawn = queueStroke(emptyOutbox, [start(0, 0), pt(1, 1), end], 0);
      final partly = cutting([
        cutOf(own(0), [0, 10]),
      ])(drawn);
      expect(heldOf(partly), [
        [
          0,
          0,
          [0, 10],
        ],
      ]);
      expect(partly.queue, hasLength(3));
      final r = drive([(0, (_) => partly), (500, answer(0, 7))]);
      expect(wire(r.sent), [
        (0, startJson),
        (50, '{"points":[1.0,1.0],"type":"points"}'),
        (100, endJson),
        (
          500,
          partsJson(
            [7],
            [
              encodeRuns([0, 10]),
            ],
          ),
        ),
      ]);

      final whole = queueRemovals(partly, [own(0)]);
      expect(whole.queue, isEmpty);
      expect(whole.held, isEmpty);
      expect(hasUnsent(whole), isFalse);
      expect(drive([(0, (_) => whole)]).sent, isEmpty);
    });

    test("an own stroke's removal released or queued while its end is still "
        'waiting, with removals of other strokes pending, goes out after its '
        'end and never with an earlier removal ahead of it (003 FR-13, 005 '
        'FR-14; regression check after T5)', () {
      final points = [for (var i = 1; i <= 25; i++) pt(i.toDouble(), 0)];
      // Held, then released by `accepted` while 25 points and the end wait.
      final held = drive([
        (0, cutting([cutOf(other(9), [10, 12])])), // sent at 0
        (10, queue([start(0, 0), ...points, end], 0)),
        (20, remove([other(7)])),
        (20, cutting([cutOf(own(0), [100, 200])])),
        (60, answer(0, 2000)), // the start went at 50
      ]);
      // Already numbered when erased, its end not yet sent.
      final numbered = drive([
        (0, cutting([cutOf(other(9), [10, 12])])),
        (10, queue([start(0, 0), ...points, end], 0)),
        (60, answer(0, 2000)),
        (70, remove([other(7)])),
        (70, cutting([cutOf(own(0, 2000), [100, 200])])),
      ]);
      for (final r in [held, numbered]) {
        final ends = [
          for (final (t, m) in r.sent)
            if (m.type == MessageType.END) t,
        ];
        expect(ends, [250]);
        expect(wire(r.sent).sublist(r.sent.length - 2), [
          (250, endJson),
          (
            300,
            partsJson(
              [7, 2000],
              [
                '',
                encodeRuns([100, 200]),
              ],
            ),
          ),
        ]);
        for (final (t, m) in r.sent) {
          if (m.type == MessageType.ERASE && m.strokes!.contains(2000)) {
            expect(t, greaterThan(ends.single));
          }
        }
      }
    });
  });

  // Spec 004 (plan D6).

  group('across losses (004 D6)', () {
    /// Pumps [o] at [now] and returns the outbox after the send, which must
    /// happen.
    StrokeOutbox sendAt(StrokeOutbox o, int now) {
      final r = nextStrokeSend(o, now);
      expect(r.send, isNotNull, reason: 'a send at $now');
      return r.outbox;
    }

    List<String> encoded(List<OutboxItem> items) => [
      for (final i in items) encode(i.message),
    ];

    test('sent items move to inFlight unmerged, with their local; a sent start '
        'is awaiting; seen starts at 0 (FR-13)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), pt(1, 1), pt(2, 2)], 4);
      o = queueRemovals(o, [other(9)]);
      expect(o.queue.map((i) => i.local), [4, 4, 4, null]);
      o = sendAt(o, 0);
      expect(encoded(o.inFlight), [startJson]);
      expect(o.inFlight.single.local, 4);
      expect(o.awaiting, [4]);
      expect(o.seen, 0);
      o = sendAt(o, 50); // both points in one send
      expect(encoded(o.inFlight), [
        startJson,
        '{"points":[1.0,1.0],"type":"points"}',
        '{"points":[2.0,2.0],"type":"points"}',
      ]);
      expect([for (final i in o.inFlight) i.seq], [0, 0, 0]);
      o = sendAt(o, 100);
      expect(encoded(o.inFlight).last, eraseJson([9]));
      expect(o.queue, isEmpty);
      expect(o.awaiting, [4]);
      expect(emptyOutbox.inFlight, isEmpty);
      expect(emptyOutbox.awaiting, isEmpty);
      expect(emptyOutbox.seen, 0);
    });

    test('takeAnswer answers awaiting.first, counts seen and trims inFlight up '
        'to and including that start; a stray answer is ignored (FR-13)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0);
      o = queueStroke(o, [start(1, 1), pt(2, 2)], 1);
      for (var t = 0; t <= 150; t += 50) {
        o = sendAt(o, t);
      }
      expect(o.awaiting, [0, 1]);
      expect(o.startSentMs.keys, [0, 1]);
      var r = takeAnswer(o, 7);
      expect(r.local, 0);
      o = r.outbox;
      expect(o.awaiting, [1]);
      expect(o.seen, 1);
      expect(o.startSentMs.keys, [1]);
      expect(encoded(o.inFlight), [
        endJson,
        '{"color":3,"points":[1.0,1.0],"type":"start","width":4.0}',
        '{"points":[2.0,2.0],"type":"points"}',
      ]);
      r = takeAnswer(o, null);
      expect(r.local, 1);
      o = r.outbox;
      expect(o.awaiting, isEmpty);
      expect(o.seen, 2);
      expect(o.startSentMs, isEmpty);
      expect(o.inFlight, isEmpty); // the refused stroke's point is dropped
      final stray = takeAnswer(o, 8);
      expect(stray.local, isNull);
      expect(identical(stray.outbox, o), isTrue);
    });

    test('lostConnection keeps inFlight apart in sent, in send order with its '
        'seqs, and a readmission to the same room puts it back in front; a '
        'held stroke still waits and later removals still pass it; the next '
        'send goes 50 ms after the last one before the loss (FR-12, FR-13; '
        '003 FR-30, Q17; 006 FR-23, FR-34)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0); // seq 0
      o = sendAt(o, 0);
      o = queueRemovals(o, [own(0)]); // held, seq 0
      o = queueStroke(o, [start(5, 5), end], 1); // seq 1, held behind it
      o = queueRemovals(o, [other(3)]); // seq 1
      o = sendAt(o, 50); // end of 0
      o = sendAt(o, 100); // erase [3]
      expect(o.queue.map((i) => i.local), [1, 1]);
      o = lostConnection(o);
      expect(o.inFlight, isEmpty);
      expect(o.lastSentMs, 100);
      expect(o.startSentMs, isEmpty);
      expect(o.awaiting, [0]);
      expect(o.held, [(local: 0, seq: 0, runs: null)]);
      expect(encoded(o.sent), [
        startJson,
        endJson,
        eraseJson([3]),
      ]);
      expect([for (final i in o.sent) i.seq], [0, 0, 1]);
      expect([for (final i in o.queue) i.local], [1, 1]);
      o = stayedAlive(o, mine: [own(0), own(1)], others: [3, 4]);
      expect(o.lastSentMs, 100);
      expect(o.held, [(local: 0, seq: 0, runs: null)]);
      expect(encoded(o.queue), [
        startJson,
        endJson,
        eraseJson([3]),
        '{"color":3,"points":[5.0,5.0],"type":"start","width":4.0}',
        endJson,
      ]);
      expect([for (final i in o.queue) i.seq], [0, 0, 1, 1, 1]);
      expect([for (final i in o.queue) i.local], [0, 0, null, 1, 1]);
      final r = drive([
        (0, (_) => queueRemovals(o, [other(4)])),
        (1000, answer(0, 7)),
      ]);
      expect(wire(r.sent), [
        (150, startJson),
        (200, endJson),
        (250, eraseJson([3, 4])),
        (1000, eraseJson([7])),
        (1050, '{"color":3,"points":[5.0,5.0],"type":"start","width":4.0}'),
        (1100, endJson),
      ]);
    });

    test("a refused stroke's in-flight items are dropped: after a loss they "
        'are not queued again and do not count as unsent; another stroke\'s '
        'in-flight items are put back (FR-12, FR-20)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), pt(1, 1), pt(2, 2)], 0);
      o = sendAt(o, 0); // start of 0
      o = sendAt(o, 50); // both points of 0
      expect(o.queue, isEmpty);
      var lost = lostConnection(takeAnswer(o, null).outbox);
      expect(lost.sent, isEmpty);
      expect(lost.queue, isEmpty);
      expect(hasUnsent(lost), isFalse);

      o = queueStroke(o, [start(5, 5), pt(6, 6)], 1);
      o = sendAt(o, 100); // start of 1
      o = sendAt(o, 150); // point of 1
      expect(o.awaiting, [0, 1]);
      final t = takeAnswer(o, null);
      expect(t.local, 0);
      expect([for (final i in t.outbox.inFlight) i.local], [1, 1]);
      lost = lostConnection(t.outbox);
      expect(lost.queue, isEmpty);
      expect([for (final i in lost.sent) i.local], [1, 1]);
      expect(encoded(lost.sent), [
        '{"color":3,"points":[5.0,5.0],"type":"start","width":4.0}',
        '{"points":[6.0,6.0],"type":"points"}',
      ]);
      expect(hasUnsent(lost), isTrue);
    });

    test("003 FR-32's 5 s stop at a loss and count again from the resend "
        '(FR-23)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0);
      o = sendAt(o, 0);
      o = queueRemovals(o, [own(0)]);
      o = sendAt(o, 50);
      expect(nextStrokeSend(o, 4999).wakeAtMs, 5000);
      o = stayedAlive(lostConnection(o), mine: [own(0)]);
      final after = nextStrokeSend(o, 9000); // the resend
      expect(after.expired, isFalse);
      expect(after.send!.type, MessageType.START);
      expect(after.outbox.startSentMs, {0: 9000});
      final end1 = nextStrokeSend(after.outbox, 9050);
      expect(end1.send, same(end));
      expect(end1.wakeAtMs, 14000);
      expect(nextStrokeSend(end1.outbox, 13999).expired, isFalse);
      expect(nextStrokeSend(end1.outbox, 14000).expired, isTrue);
    });

    test('an own stroke erased before its start was sent is never sent, nor '
        'its removal: while Connected (FR-24, Q18, Q26)', () {
      final r = drive([
        (0, queue([start(0, 0), end], 0)),
        (10, queue([start(1, 1), pt(2, 2), end], 1)),
        (20, remove([own(1)])),
        (1000, answer(0, 7)),
      ]);
      expect(wire(r.sent), [(0, startJson), (50, endJson)]);
      final o = queueRemovals(
        queueStroke(queueStroke(emptyOutbox, [start(0, 0)], 0), [
          start(1, 1),
          pt(2, 2),
          end,
        ], 1),
        [own(1)],
      );
      expect(encoded(o.queue), [startJson]); // the other stroke's start stays
      expect(o.held, isEmpty);
    });

    test('… while held under 003 FR-30 (FR-24, Q26)', () {
      final r = drive([
        (0, queue([start(0, 0), end], 0)),
        (60, remove([own(0)])),
        (100, queue([start(1, 1), pt(2, 2), end], 1)),
        (200, remove([own(1)])),
        (300, queue([start(3, 3), end], 2)),
        (1000, answer(0, 7)),
      ]);
      expect(r.expiredAt, isNull);
      expect(wire(r.sent), [
        (0, startJson),
        (50, endJson),
        (1000, eraseJson([7])),
        (1050, '{"color":3,"points":[3.0,3.0],"type":"start","width":4.0}'),
        (1100, endJson),
      ]);
    });

    test('… after a loss, before its start went out (FR-24, Q32)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0);
      o = sendAt(queueStroke(o, [start(1, 1), pt(2, 2), end], 1), 0);
      o = sendAt(o, 50); // the end of 0; stroke 1 not sent
      o = queueRemovals(lostConnection(o), [own(1)]);
      expect(o.queue, isEmpty);
      expect(encoded(o.sent), [startJson, endJson]);
      expect([for (final i in o.sent) i.local], [0, 0]);
      expect(o.held, isEmpty);
    });

    test('an own stroke whose start is awaiting is held, not dropped, even '
        'after a loss, with the start in sent (003 FR-13, FR-23)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0);
      o = sendAt(o, 0);
      final held = queueRemovals(o, [own(0)]);
      expect(held.held, [(local: 0, seq: 0, runs: null)]);
      expect(held.queue, hasLength(1));
      final lost = queueRemovals(lostConnection(o), [own(0)]);
      expect(lost.held, [(local: 0, seq: 0, runs: null)]);
      expect(encoded(lost.sent), [startJson]);
      expect(encoded(lost.queue), [endJson]);
    });

    test('a stroke whose start was sent and answered is not dropped as '
        'unsent, even if the board left it unnumbered (FR-24 applies only to '
        'a start still queued)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0);
      o = sendAt(o, 0);
      o = takeAnswer(o, 7).outbox; // the end still queued
      final r = queueRemovals(o, [own(0)]);
      expect(encoded(r.queue), [endJson]);
      expect(r.held, [(local: 0, seq: 0, runs: null)]);
    });

    test('hasUnsent: queued or held changes count, in-flight ones do not '
        '(FR-20, Q29, Q31)', () {
      expect(hasUnsent(emptyOutbox), isFalse);
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0);
      expect(hasUnsent(o), isTrue);
      o = sendAt(o, 0);
      expect(hasUnsent(o), isTrue); // the end is queued
      o = sendAt(o, 50);
      expect(o.queue, isEmpty);
      expect(hasUnsent(o), isFalse); // only in flight
      final held = queueRemovals(o, [own(0)]);
      expect(held.queue, isEmpty);
      expect(hasUnsent(held), isTrue);
      expect(hasUnsent(lostConnection(o)), isTrue);
    });
  });

  group('readmit (004 D7, Algorithm: readmit)', () {
    Message sStart(int n, List<double> p, [double width = 4]) => Message(
      type: MessageType.START,
      stroke: n,
      color: 1,
      width: width,
      points: p,
    );
    Message sEnd(int n) => Message(type: MessageType.END, stroke: n);

    /// The room's board as a readmission downloads it: finished strokes by
    /// identity with their points.
    Board room(Map<int, List<double>> strokes) {
      var b = withSelection(emptyBoard, color: 3, width: 4);
      for (final MapEntry(key: n, value: p) in strokes.entries) {
        b = applyStrokeMessage(applyStrokeMessage(b, sStart(n, p)), sEnd(n));
      }
      return b;
    }

    String startAt(List<double> p, [int color = 3, double width = 4]) => encode(
      Message(type: MessageType.START, color: color, width: width, points: p),
    );
    String ptJson(double x, double y) =>
        '{"points":[${x.toStringAsFixed(1)},${y.toStringAsFixed(1)}],'
        '"type":"points"}';
    List<String> encoded(List<OutboxItem> items) => [
      for (final i in items) encode(i.message),
    ];

    test('same life: a known stroke\'s items are dropped, an unknown start is '
        'resent with its points and end; awaiting is emptied, so the resend '
        'awaits once (FR-13, Q32)', () {
      final t = _Tab();
      t.draw([0, 1, 2]); // local 0: start (0,0), points (1,1) (2,2), end
      t.sendAll();
      t.answer(7);
      t.draw([10, 11]); // local 1
      t.send(); // its start, unanswered
      t.lose();
      expect(t.o.awaiting, [1]);
      final r = t.rejoin(
        room({
          7: [0, 0, 1, 1, 2, 2],
        }),
      );
      expect(encoded(r.outbox.queue), [
        startAt([10, 10]),
        ptJson(11, 11),
        endJson,
      ]);
      expect([for (final i in r.outbox.queue) i.local], [1, 1, 1]);
      expect(r.outbox.awaiting, isEmpty);
      expect(r.outbox.held, isEmpty);
      expect(r.outbox.inFlight, isEmpty);
      expect(
        [for (final s in r.board.strokes) (s.number, s.local)],
        [(7, null), (null, 1)],
      );
      t.board = r.board;
      t.o = r.outbox;
      t.send();
      expect(t.o.awaiting, [1]);
      // Erased before the resend went out (here: after it): held, as any
      // start awaiting an answer.
      t.erase((s) => s.local == 1);
      expect(t.o.held.map((h) => h.local), [1]);
    });

    test('same life: an unknown start erased before it goes out again is '
        'never sent, nor its removal (FR-24, Q32)', () {
      final t = _Tab();
      t.draw([0, 1]);
      t.send(); // start, unanswered
      t.lose();
      final r = t.rejoin(room({}));
      t.board = r.board;
      t.o = r.outbox;
      t.erase((s) => s.local == 0);
      expect(t.o.queue, isEmpty);
      expect(t.o.held, isEmpty);
      expect(t.board.strokes, isEmpty);
    });

    test('same life: the cut stroke is split; the second part\'s start is at '
        'the last applied point, right before its first point and ahead of an '
        'erase made after it; the board shows both parts (FR-14, FR-12)', () {
      final t = _Tab();
      t.board = room({
        4: [50, 50],
      });
      t.draw([0, 1, 2], release: false);
      t.send(); // start
      t.answer(7);
      t.send(); // points 1 and 2
      t.move(3);
      t.move(4);
      t.move(5);
      t.release();
      t.lose();
      t.erase((s) => s.number == 4); // after the release
      final r = t.rejoin(
        room({
          4: [50, 50],
          7: [0, 0, 1, 1, 2, 2],
        }),
        cutStroke: 7,
        cutCount: 3,
      );
      expect(encoded(r.outbox.queue), [
        startAt([2, 2]),
        ptJson(3, 3),
        ptJson(4, 4),
        ptJson(5, 5),
        endJson,
        eraseJson([4]),
      ]);
      expect([for (final i in r.outbox.queue) i.local], [1, 1, 1, 1, 1, null]);
      expect([for (final i in r.outbox.queue) i.seq], [0, 0, 0, 0, 0, 0]);
      expect(
        [
          for (final s in r.board.strokes)
            [s.number, s.local, s.points, s.done, s.before],
        ],
        [
          [
            7,
            null,
            [0, 0, 1, 1, 2, 2],
            true,
            0,
          ],
          [
            null,
            1,
            [2, 2, 3, 3, 4, 4, 5, 5],
            true,
            2,
          ],
        ],
      );
      expect(r.board.nextLocal, 2);
      expect(r.board.drawing, isNull);
      expect(r.board.unstarted, isNull);
    });

    test('same life: the cut stroke still in progress continues as the second '
        'part, ending at 500 points across both parts (FR-8, FR-14)', () {
      final t = _Tab();
      t.draw(List.generate(300, (i) => i.toDouble()), release: false);
      t.send();
      t.answer(7);
      for (var i = 0; i < 20; i++) {
        t.send(); // 10 points each: 201 applied with the start
      }
      t.lose();
      final r = t.rejoin(
        room({7: List.generate(402, (i) => (i ~/ 2).toDouble())}),
        cutStroke: 7,
        cutCount: 201,
      );
      t.board = r.board;
      t.o = r.outbox;
      expect(t.board.drawing, 1);
      expect(t.board.strokes.last.before, 200);
      // 005 FR-30: the line drawn since the press counts across both parts.
      expect(
        t.board.strokes.last.lengthBefore,
        lineLength(List.generate(402, (i) => (i ~/ 2).toDouble())),
      );
      expect(t.board.strokes.last.points.length, 2 * 100);
      expect(encoded(t.o.queue).first, startAt([200, 200]));
      expect(t.o.queue, hasLength(1 + 99));
      var ended = 0;
      for (var i = 300; i < 600 && t.board.drawing != null; i++) {
        t.move(i.toDouble());
        ended = i;
      }
      expect(ended, 499); // the 500th point since the press
      expect(t.board.drawing, isNull);
      expect(encoded(t.o.queue).last, endJson);
    });

    test(
      'same life: only the end unsent -> nothing is sent; a stroke in '
      'progress with every point applied continues unstarted (FR-14, D7)',
      () {
        var t = _Tab();
        t.draw([0, 1, 2]);
        t.send();
        t.answer(7);
        t.send(); // the points; the end still queued
        t.lose();
        var r = t.rejoin(
          room({
            7: [0, 0, 1, 1, 2, 2],
          }),
          cutStroke: 7,
          cutCount: 3,
        );
        expect(r.outbox.queue, isEmpty);
        expect(
          [for (final s in r.board.strokes) (s.number, s.local)],
          [(7, null)],
        );
        t = _Tab();
        t.draw([0, 1, 2], release: false);
        t.send();
        t.answer(7);
        t.send();
        t.lose();
        r = t.rejoin(
          room({
            7: [0, 0, 1, 1, 2, 2],
          }),
          cutStroke: 7,
          cutCount: 3,
        );
        expect(r.outbox.queue, isEmpty);
        expect(
          [
            for (final s in r.board.strokes)
              [s.number, s.local, s.points, s.done, s.before],
          ],
          [
            [
              7,
              null,
              [0, 0, 1, 1, 2, 2],
              true,
              0,
            ],
            [
              null,
              1,
              [2, 2],
              false,
              2,
            ],
          ],
        );
        expect(r.board.drawing, 1);
        expect(r.board.unstarted, 1);
        // Also when only the start went out and was answered: nothing queued.
        t = _Tab();
        t.draw([0], release: false);
        t.send();
        t.answer(7);
        expect(t.o.queue, isEmpty);
        t.lose();
        r = t.rejoin(
          room({
            7: [0, 0],
          }),
          cutStroke: 7,
          cutCount: 1,
        );
        expect(r.board.unstarted, 1);
        expect(r.board.strokes.last.points, [0, 0]);
        expect(r.board.strokes.last.before, 0);
        expect(r.board.strokes.last.lengthBefore, 0);
        // 005 FR-30: a part that already had a line before it (a stroke cut
        // twice) keeps counting it, every point applied or not.
        for (final xs in [
          <double>[0],
          <double>[0, 1, 2],
        ]) {
          t = _Tab();
          t.draw(xs, release: false);
          t.send(); // the start only
          t.answer(7);
          t.lose();
          final s = t.board.strokes.last;
          t.board = (
            strokes: [
              (
                number: s.number,
                local: s.local,
                color: s.color,
                width: s.width,
                points: s.points,
                done: s.done,
                before: s.before,
                parts: s.parts,
                exact: s.exact,
                lengthBefore: 1000,
              ),
            ],
            drawing: t.board.drawing,
            lastPointMs: t.board.lastPointMs,
            nextLocal: t.board.nextLocal,
            color: t.board.color,
            width: t.board.width,
            notice: t.board.notice,
            tool: t.board.tool,
            eraser: t.board.eraser,
            erase: t.board.erase,
            unstarted: t.board.unstarted,
            unsure: t.board.unsure,
          );
          r = t.rejoin(
            room({
              7: [0, 0],
            }),
            cutStroke: 7,
            cutCount: 1,
          );
          expect(r.board.strokes.last.points, [for (final x in xs) ...[x, x]]);
          expect(r.board.strokes.last.lengthBefore, 1000);
        }
      },
    );

    test('same life: the first part erased by another -> the second part is '
        'still sent, from cutCount (FR-14, D5)', () {
      final t = _Tab();
      t.draw([0, 1, 2, 3]);
      t.send();
      t.answer(7);
      t.send();
      t.lose();
      final r = t.rejoin(room({}), cutStroke: 7, cutCount: 2);
      expect(encoded(r.outbox.queue), [
        startAt([1, 1]),
        ptJson(2, 2),
        ptJson(3, 3),
        endJson,
      ]);
      expect(
        [
          for (final s in r.board.strokes) [s.number, s.local, s.points],
        ],
        [
          [
            null,
            1,
            [1, 1, 2, 2, 3, 3],
          ],
        ],
      );
    });

    test('same life: with no cut named, an own numbered stroke\'s applied '
        'points are its points on the room\'s board (plan: a = incoming has '
        'n ? its points)', () {
      final t = _Tab();
      t.draw([0, 1, 2, 3]);
      t.send();
      t.answer(7);
      t.send();
      t.lose();
      final r = t.rejoin(
        room({
          7: [0, 0, 1, 1],
        }),
        cutStroke: 5,
        cutCount: 1,
      );
      expect(encoded(r.outbox.queue), [
        startAt([1, 1]),
        ptJson(2, 2),
        ptJson(3, 3),
        endJson,
      ]);
      // Not on the room's board and not cut: every point was applied.
      final gone = t.rejoin(room({}));
      expect(gone.outbox.queue, isEmpty);
      expect(gone.board.strokes, isEmpty);
    });

    test('same life: erased while one stroke -> only the removal of the first '
        'part goes out; erased after the split -> each part on its own '
        '(FR-14, Q25, FR-24)', () {
      var t = _Tab();
      t.draw([0, 1, 2, 3]);
      t.send();
      t.answer(7);
      t.send();
      t.lose();
      t.erase((s) => s.local == 0);
      var r = t.rejoin(
        room({
          7: [0, 0, 1, 1],
        }),
        cutStroke: 7,
        cutCount: 2,
      );
      expect(encoded(r.outbox.queue), [
        eraseJson([7]),
      ]);
      expect(r.board.strokes, isEmpty);
      // After the split: the second part, never sent, is dropped with its
      // removal; the first part is removed as a numbered stroke.
      t = _Tab();
      t.draw([0, 1, 2, 3]);
      t.send();
      t.answer(7);
      t.send();
      t.lose();
      r = t.rejoin(
        room({
          7: [0, 0, 1, 1],
        }),
        cutStroke: 7,
        cutCount: 2,
      );
      t.board = r.board;
      t.o = r.outbox;
      t.erase((s) => s.local == 1);
      expect(t.o.queue, isEmpty);
      expect(t.o.held, isEmpty);
      expect(t.board.strokes.map((s) => s.number), [7]);
      t.erase((s) => s.number == 7);
      expect(encoded(t.o.queue), [
        eraseJson([7]),
      ]);
    });

    test('same life: a held removal released by a replayed accepted goes out; '
        'one whose start is unknown is dropped with every item of its stroke '
        '(FR-23, FR-24, Q32)', () {
      var t = _Tab();
      t.draw([0, 1]);
      t.sendAll(); // start, point, end; unanswered
      t.erase((s) => s.local == 0); // held
      t.lose();
      t.answer(7); // replayed
      expect(t.o.held, isEmpty);
      var r = t.rejoin(
        room({
          7: [0, 0, 1, 1],
        }),
      );
      expect(encoded(r.outbox.queue), [
        eraseJson([7]),
      ]);
      expect(r.board.strokes, isEmpty); // hidden until applied
      t = _Tab();
      t.draw([0, 1]);
      t.draw([5, 6]);
      t.sendAll(); // both strokes; unanswered
      t.erase((s) => s.local == 0);
      t.lose();
      r = t.rejoin(room({}));
      expect(r.outbox.held, isEmpty);
      expect(encoded(r.outbox.queue), [
        startAt([5, 5]),
        ptJson(6, 6),
        endJson,
      ]);
      expect([for (final i in r.outbox.queue) i.local], [1, 1, 1]);
      expect(r.board.strokes.map((s) => s.local), [1]);
    });

    test('same life: a start refused in the replay is never sent again, nor '
        'its points and end (002 FR-24, FR-16: a dropped change)', () {
      final t = _Tab();
      t.draw([0, 1]);
      t.sendAll();
      t.lose();
      t.answer(null); // replayed refusal: removed from the board
      final r = t.rejoin(room({}));
      expect(r.outbox.queue, isEmpty);
      expect(r.board.strokes, isEmpty);
      expect(r.board.notice, isTrue);
    });

    test('same life: removals applied before the loss are dropped, unsent '
        'ones kept and their strokes hidden; others\' new strokes and '
        'removals show (Definitions: applied, FR-15)', () {
      final t = _Tab();
      t.board = room({
        1: [1, 1],
        2: [2, 2],
        3: [3, 3],
      });
      t.erase((s) => s.number == 1);
      t.send(); // erase [1], applied
      t.erase((s) => s.number == 2); // not sent
      t.lose();
      final r = t.rejoin(
        room({
          2: [2, 2],
          5: [5, 5],
        }),
      );
      expect(encoded(r.outbox.queue), [
        eraseJson([2]),
      ]);
      expect(r.board.strokes.map((s) => s.number), [5]);
    });

    test('same life: changes made during the download go out after the '
        'backlog; the first send 50 ms after the last one before the '
        'readmission, then every 50 ms (FR-12)', () {
      final t = _Tab();
      t.board = room({
        4: [4, 4],
      });
      t.draw([0, 1]); // backlog, never sent
      t.lose();
      t.erase((s) => s.number == 4); // while Reconnecting
      t.draw([20, 21]); // during the download
      final r = t.rejoin(
        room({
          4: [4, 4],
        }),
      );
      expect(encoded(r.outbox.queue), [
        startJson,
        ptJson(1, 1),
        endJson,
        eraseJson([4]),
        startAt([20, 20]),
        ptJson(21, 21),
        endJson,
      ]);
      expect(r.board.strokes.map((s) => s.local), [0, 1]);
      // The same with a stroke send at 1000, less than 50 ms before.
      final o = (
        queue: r.outbox.queue,
        inFlight: r.outbox.inFlight,
        held: r.outbox.held,
        awaiting: r.outbox.awaiting,
        startSentMs: r.outbox.startSentMs,
        nextSeq: r.outbox.nextSeq,
        seen: r.outbox.seen,
        lastSentMs: 1000,
        sent: r.outbox.sent,
        starts: r.outbox.starts,
      );
      final again = readmit(
        r.board,
        room({
          4: [4, 4],
        }),
        o,
        returned: const StayedAlive(),
        noticeAtLoss: false,
      );
      expect(again.outbox.lastSentMs, 1000);
      final sent = <int>[];
      var x = again.outbox;
      int? at = 1001;
      while (at != null) {
        final step = nextStrokeSend(x, at);
        x = step.outbox;
        if (step.send != null) sent.add(at);
        at = step.wakeAtMs;
      }
      expect(sent, [1050, 1100, 1150, 1200, 1250, 1300, 1350]);
    });

    test(
      'same life: selection, notice, tool and erase in progress are kept',
      () {
        final t = _Tab();
        t.draw([0, 1]);
        t.lose();
        final v = withEraser(
          selectTool(withSelection(t.board, color: 9, width: 8), Tool.erase),
          hit: 24,
        );
        final b = (
          strokes: v.strokes,
          drawing: null,
          lastPointMs: 77,
          nextLocal: v.nextLocal,
          color: v.color,
          width: v.width,
          notice: true,
          tool: v.tool,
          eraser: v.eraser,
          erase: (at: const Offset(3, 3), hit: 12.0, tool: Tool.erase),
          unstarted: null,
          unsure: const <int>{},
        );
        final r = readmit(
          b,
          room({}),
          t.o,
          returned: const StayedAlive(),
          noticeAtLoss: false,
        ).board;
        expect(
          (r.color, r.width, r.notice, r.tool, r.eraser),
          (9, 8.0, true, Tool.erase, 24.0),
        );
        expect(r.erase, (at: const Offset(3, 3), hit: 12.0, tool: Tool.erase));
        expect(r.lastPointMs, 77);
      },
    );

    test('new life: own unsent strokes sent whole, a partly applied one '
        'included; erased ones and every removal dropped; numbers cleared; '
        'fully applied ones gone (FR-17, FR-18, FR-19, Q15, Q27)', () {
      final t = _Tab();
      t.board = room({
        4: [4, 4],
      });
      t.draw([0, 1]); // local 0: fully applied as 7
      t.sendAll();
      t.answer(7);
      t.draw([10, 11, 12]); // local 1: applied as 8, its end not known
      t.send();
      t.answer(8); // the server applied all of local 0
      t.send();
      t.draw([20, 21]); // local 2: start sent, unanswered
      t.sendAll();
      t.draw([30, 31]); // local 3: start sent, erased (held)
      t.send();
      t.erase((s) => s.local == 3);
      expect(t.o.held.map((h) => h.local), [3]);
      t.draw([40, 41]); // local 4: never sent
      t.erase((s) => s.number == 4);
      final lastSentMs = t.o.lastSentMs;
      expect(lastSentMs, isNotNull);
      t.lose();
      final r = t.rejoin(
        room({
          0: [99, 99],
        }),
        sameLife: false,
      );
      expect(encoded(r.outbox.queue), [
        startAt([10, 10]),
        ptJson(11, 11),
        ptJson(12, 12),
        endJson,
        startAt([20, 20]),
        ptJson(21, 21),
        endJson,
        startAt([40, 40]),
        ptJson(41, 41),
        endJson,
      ]);
      expect(
        [for (final i in r.outbox.queue) i.local],
        [
          1, 1, 1, 1, 2, 2, 2, 4, 4, 4, //
        ],
      );
      expect(r.outbox.held, isEmpty);
      expect(r.outbox.awaiting, isEmpty);
      expect(r.outbox.inFlight, isEmpty);
      expect(r.outbox.lastSentMs, lastSentMs); // FR-12
      final o = (
        queue: t.o.queue,
        inFlight: t.o.inFlight,
        held: t.o.held,
        awaiting: t.o.awaiting,
        startSentMs: t.o.startSentMs,
        nextSeq: t.o.nextSeq,
        seen: t.o.seen,
        lastSentMs: 1000,
        sent: t.o.sent,
        starts: t.o.starts,
      );
      expect(
        readmit(
          t.board,
          room({}),
          o,
          returned: const LifeEnded(),
          noticeAtLoss: false,
        ).outbox.lastSentMs,
        1000,
      );
      expect(
        [for (final s in r.board.strokes) (s.number, s.local, s.points.length)],
        [(0, null, 2), (null, 1, 6), (null, 2, 4), (null, 4, 4)],
      );
    });

    test('new life: a stroke in progress continues, sent whole so far; an '
        'unstarted second part is started at its point (FR-8, FR-17)', () {
      var t = _Tab();
      t.draw([0, 1, 2], release: false);
      t.send();
      t.answer(7);
      t.send();
      t.lose();
      var r = t.rejoin(room({}), sameLife: false);
      expect(encoded(r.outbox.queue), [startJson, ptJson(1, 1), ptJson(2, 2)]);
      expect(r.board.drawing, 0);
      expect(r.board.strokes.single.number, isNull);
      t.board = r.board;
      t.o = r.outbox;
      t.move(3);
      expect(encoded(t.o.queue).last, ptJson(3, 3));
      expect(t.o.queue.last.local, 0);
      // An unstarted second part from an earlier readmission.
      t = _Tab();
      t.draw([0, 1], release: false);
      t.sendAll();
      t.answer(7);
      t.lose();
      r = t.rejoin(
        room({
          7: [0, 0, 1, 1],
        }),
        cutStroke: 7,
        cutCount: 2,
      );
      expect(r.board.unstarted, 1);
      t.board = r.board;
      t.o = r.outbox;
      t.lose();
      r = t.rejoin(room({}), sameLife: false);
      expect(r.board.unstarted, isNull);
      expect(r.board.drawing, 1);
      expect(encoded(r.outbox.queue), [
        startAt([1, 1]),
      ]);
      expect(r.outbox.queue.single.local, 1);
    });

    // --- Spec 005 T6: strokes the server may have cut; the merge. ---

    /// [room] with erased parts on some strokes, as the room's board shows
    /// them (005 FR-10).
    Board roomCut(Map<int, List<double>> strokes, Map<int, List<int>> parts) {
      var b = room(strokes);
      for (final MapEntry(key: n, value: runs) in parts.entries) {
        b = applyStrokeMessage(
          b,
          Message(
            type: MessageType.ERASE,
            strokes: [n],
            parts: [encodeRuns(runs)],
          ),
        );
      }
      return b;
    }

    /// Held entries as lists (records compare lists by identity).
    List<List<Object?>> heldAs(StrokeOutbox o) => [
      for (final h in o.held) [h.local, h.seq, h.runs],
    ];

    String eraseRuns(int n, List<int> runs) =>
        partsJson([n], [encodeRuns(runs)]);

    /// What a board shows of each stroke: [number, local, points, parts,
    /// exact].
    List<List<Object?>> shows(Board b) => [
      for (final s in b.strokes)
        [s.number, s.local, s.points, s.parts, s.exact],
    ];

    test('005 unsureStrokes: the stroke in progress and the strokes finished '
        'since the last start answered on the connection; not one whose end '
        'a later answered start shows applied, nor one whose start was never '
        'sent (Definitions: stroke the server may have cut, D5)', () {
      var t = _Tab();
      t.draw([0, 1]); // local 0
      t.sendAll();
      t.answer(7);
      t.draw([10, 11]); // local 1: its start answered after 0's end
      t.send();
      t.answer(8); // so 0's end is known applied
      t.sendAll(); // 1's point and end in flight
      t.draw([20, 21]); // local 2: start, point, end sent; unanswered
      t.sendAll();
      t.draw([30], release: false); // local 3: in progress, start unanswered
      t.send();
      expect(unsureStrokes(t.board, t.o), {1, 2, 3});
      // An end still queued, and a numbered stroke in progress.
      t = _Tab();
      t.draw([0, 1]);
      t.send();
      t.answer(7); // point and end queued
      expect(unsureStrokes(t.board, t.o), {0});
      t = _Tab();
      t.draw([0, 1], release: false);
      t.send();
      t.answer(7);
      t.sendAll();
      expect(unsureStrokes(t.board, t.o), {0});
      // Never sent: its start can't have been applied.
      t = _Tab();
      t.draw([0, 1]);
      t.draw([5], release: false);
      expect(unsureStrokes(t.board, t.o), isEmpty);
      // Every end known applied.
      t = _Tab();
      t.draw([0, 1]);
      t.sendAll();
      t.answer(7);
      t.draw([5, 6]);
      t.send();
      t.answer(8);
      t.erase((s) => s.local == 1); // gone from the board
      expect(unsureStrokes(t.board, t.o), isEmpty);
    });

    test('005: while Reconnecting the Eraser keeps exactly what it erases of '
        'a stroke the server may have cut; its removal holds its place with '
        'no runs and is never sent; a stroke not in doubt is rounded '
        '(FR-18, Q23, D5)', () {
      final t = _Tab();
      t.board = room({
        4: [0, 50, 1000, 50],
      });
      t.drawLine([const Offset(0, 0), const Offset(1000, 0)]);
      t.send();
      t.answer(7);
      t.send(); // the point; the end queued
      t.lose();
      expect(t.board.unsure, {0});
      t.eraseWith(Tool.erase, 4, [const Offset(500.5, 0)]);
      t.eraseWith(Tool.erase, 4, [const Offset(500.5, 50)]);
      expect(shows(t.board), [
        [
          4,
          null,
          [0, 50, 1000, 50],
          [494, 507],
          null,
        ],
        [
          7,
          0,
          [0, 0, 1000, 0],
          <int>[],
          [(from: 494.5, to: 506.5)],
        ],
      ]);
      // The point sent on the lost connection is unsent again, kept apart
      // until the next `ready` (006 FR-23, FR-34).
      expect(encoded(t.o.sent), [ptJson(1000, 0)]);
      expect(encoded(t.o.queue), [
        endJson,
        '{"strokes":[7],"type":"erase"}', // no runs: never sendable
        eraseRuns(4, [494, 507]),
      ]);
      // Sendable in order: the end and stroke 4's removal, never 7's.
      expect(t.flushWire(), [
        endJson,
        eraseRuns(4, [494, 507]),
      ]);
      expect(encoded(t.o.queue), ['{"strokes":[7],"type":"erase"}']);
      // A second erasure adds its exact span; erasing all that remains
      // removes the stroke whole (spec 004 FR-14's first bullet).
      t.eraseWith(Tool.erase, 4, [const Offset(100.5, 0)]);
      expect(t.board.strokes.last.exact, [
        (from: 494.5, to: 506.5),
        (from: 94.5, to: 106.5),
      ]);
      t.eraseWith(Tool.erase, 4, [const Offset(-10, 0), const Offset(1010, 0)]);
      expect(t.board.strokes.map((s) => s.number), [4]);
      expect(encoded(t.o.queue), [
        eraseJson([7]),
      ]);
    });

    test('005 same life, not cut (FR-18): what the drawer\'s board shows '
        'erased is rounded to the stroke\'s marks, so gaps only widen; its '
        'removal keeps only what the room\'s board lacks and is dropped when '
        'already applied (FR-9, FR-10, FR-13, D6)', () {
      _Tab tab() {
        final t = _Tab();
        t.drawLine([const Offset(0, 0), const Offset(1000, 0)]);
        t.send();
        t.answer(7);
        t.send(); // the end queued
        t.lose();
        t.eraseWith(Tool.erase, 4, [const Offset(500.5, 0)]);
        return t;
      }

      var r = tab().rejoin(
        room({
          7: [0, 0, 1000, 0],
        }),
      );
      expect(encoded(r.outbox.queue), [
        eraseRuns(7, [494, 507]),
      ]);
      expect(shows(r.board), [
        [
          7,
          null,
          [0, 0, 1000, 0],
          [494, 507],
          null,
        ],
      ]);
      expect(r.board.unsure, isEmpty);
      // Named as cut, but at all its points: not cut.
      r = tab().rejoin(
        room({
          7: [0, 0, 1000, 0],
        }),
        cutStroke: 7,
        cutCount: 2,
      );
      expect(encoded(r.outbox.queue), [
        eraseRuns(7, [494, 507]),
      ]);
      // Someone erased part of it meanwhile.
      r = tab().rejoin(
        roomCut(
          {
            7: [0, 0, 1000, 0],
          },
          {
            7: [490, 500],
          },
        ),
      );
      expect(encoded(r.outbox.queue), [
        eraseRuns(7, [500, 507]),
      ]);
      expect(r.board.strokes.single.parts, [490, 507]);
      r = tab().rejoin(
        roomCut(
          {
            7: [0, 0, 1000, 0],
          },
          {
            7: [480, 520],
          },
        ),
      );
      expect(r.outbox.queue, isEmpty);
      expect(r.board.strokes.single.parts, [480, 520]);
      // Erased so that only a sliver under one stretch remains: rounding
      // leaves nothing, so the removal is the whole stroke (FR-3).
      final t = tab();
      t.eraseWith(Tool.erase, 4, [
        const Offset(-10, 0),
        const Offset(993.5, 0),
      ]);
      expect(t.board.strokes.single.exact, [
        (from: 494.5, to: 506.5),
        (from: 0, to: 494.5),
        (from: 506.5, to: 999.5),
      ]);
      r = t.rejoin(
        room({
          7: [0, 0, 1000, 0],
        }),
      );
      expect(encoded(r.outbox.queue), [
        eraseJson([7]),
      ]);
      expect(r.board.strokes, isEmpty);
    });

    test('005 same life: a removal of another\'s stroke keeps only what the '
        'room\'s board lacks, and is dropped when the room shows it all '
        '(FR-9, FR-13, D6)', () {
      _Tab tab() {
        final t = _Tab();
        t.board = room({
          4: [0, 50, 1000, 50],
        });
        t.eraseWith(Tool.erase, 4, [const Offset(300.5, 50)]); // unsent
        t.lose();
        return t;
      }

      var r = tab().rejoin(
        roomCut(
          {
            4: [0, 50, 1000, 50],
          },
          {
            4: [290, 300],
          },
        ),
      );
      expect(encoded(r.outbox.queue), [
        eraseRuns(4, [300, 307]),
      ]);
      expect(r.board.strokes.single.parts, [290, 307]);
      r = tab().rejoin(
        roomCut(
          {
            4: [0, 50, 1000, 50],
          },
          {
            4: [290, 310],
          },
        ),
      );
      expect(r.outbox.queue, isEmpty);
      expect(r.board.strokes.single.parts, [290, 310]);
      // Together with the room's parts it leaves nothing: hidden until the
      // removal is applied.
      r = tab().rejoin(
        roomCut(
          {
            4: [0, 50, 1000, 50],
          },
          {
            4: [0, 294, 307, 1000],
          },
        ),
      );
      expect(encoded(r.outbox.queue), [
        eraseRuns(4, [294, 307]),
      ]);
      expect(r.board.strokes, isEmpty);
      // Gone from the room's board: applied or erased by someone.
      r = tab().rejoin(room({}));
      expect(r.outbox.queue, isEmpty);
    });

    test('005 FR-14 (Q18): an own stroke whose start went out only on the lost '
        'connection and was never applied, erased in part before and after '
        'the loss, is sent again as drawn and then its removal, rounded; '
        'erased completely, never', () {
      _Tab tab() {
        final t = _Tab();
        t.drawLine([const Offset(0, 0), const Offset(1000, 0)]);
        t.sendAll(); // start, point, end; unanswered
        t.eraseWith(Tool.erase, 4, [const Offset(500.5, 0)]); // held
        t.lose();
        expect(t.board.unsure, {0});
        return t;
      }

      final t = tab();
      t.eraseWith(Tool.erase, 4, [const Offset(200.5, 0)]); // exact
      expect(heldAs(t.o), [
        [
          0,
          0,
          [494, 507],
        ],
      ]);
      expect(t.board.strokes.single.exact, [(from: 194.5, to: 206.5)]);
      final r = t.rejoin(room({}));
      expect(encoded(r.outbox.queue), [
        startAt([0, 0]),
        ptJson(1000, 0),
        endJson,
      ]);
      expect(heldAs(r.outbox), [
        [
          0,
          0,
          [194, 207, 494, 507],
        ],
      ]);
      expect(shows(r.board), [
        [
          null,
          0,
          [0, 0, 1000, 0],
          [194, 207, 494, 507],
          null,
        ],
      ]);
      t.board = r.board;
      t.o = r.outbox;
      expect(t.flushWire(), [
        startAt([0, 0]),
        ptJson(1000, 0),
        endJson,
      ]);
      t.answer(5);
      expect(t.flushWire(), [
        eraseRuns(5, [194, 207, 494, 507]),
      ]);
      // Erased completely once rounded: dropped with its removal.
      final u = tab();
      u.eraseWith(Tool.erase, 4, [
        const Offset(-10, 0),
        const Offset(993.5, 0),
      ]);
      expect(u.board.strokes, hasLength(1));
      final gone = u.rejoin(room({}));
      expect(gone.outbox.queue, isEmpty);
      expect(gone.outbox.held, isEmpty);
      expect(gone.board.strokes, isEmpty);
    });

    test('005 FR-18, cut, erased while Reconnecting: each part keeps what the '
        'drawer\'s board showed erased, rounded to its own marks (gaps only '
        'widen); part 1\'s removal by number in its place, part 2 sent as '
        'drawn then its removal, held at the place of the first erasure', () {
      _Tab tab() {
        final t = _Tab();
        t.drawLine([
          const Offset(0, 0),
          const Offset(400, 0),
          const Offset(1000, 0),
        ]);
        t.send();
        t.answer(7);
        t.send(); // both points; the end queued
        t.lose();
        return t;
      }

      final incoming = room({
        7: [0, 0, 400, 0],
      });
      final t = tab();
      for (final x in [200.0, 700.0, 400.0]) {
        t.eraseWith(Tool.erase, 4, [Offset(x, 0)]);
      }
      expect(t.board.strokes.single.exact, [
        (from: 194, to: 206),
        (from: 694, to: 706),
        (from: 394, to: 406),
      ]);
      final r = t.rejoin(incoming, cutStroke: 7, cutCount: 2);
      expect(encoded(r.outbox.queue), [
        startAt([400, 0]),
        ptJson(1000, 0),
        endJson,
        eraseRuns(7, [485, 515, 985, 1000]),
      ]);
      expect([for (final i in r.outbox.queue) i.local], [1, 1, 1, null]);
      expect(heldAs(r.outbox), [
        [
          1,
          0,
          [0, 10, 490, 510],
        ],
      ]);
      expect(shows(r.board), [
        [
          7,
          null,
          [0, 0, 400, 0],
          [485, 515, 985, 1000],
          null,
        ],
        [
          null,
          1,
          [400, 0, 1000, 0],
          [0, 10, 490, 510],
          null,
        ],
      ]);
      expect(r.board.strokes.last.before, 1);
      expect(r.board.unsure, isEmpty);
      t.board = r.board;
      t.o = r.outbox;
      expect(t.flushWire(), [
        startAt([400, 0]),
        ptJson(1000, 0),
        endJson,
        eraseRuns(7, [485, 515, 985, 1000]),
      ]);
      t.answer(9);
      expect(t.flushWire(), [
        eraseRuns(9, [0, 10, 490, 510]),
      ]);

      // A first part left with nothing: removed whole.
      final u = tab();
      u.eraseWith(Tool.erase, 4, [const Offset(-10, 0), const Offset(395, 0)]);
      var s = u.rejoin(incoming, cutStroke: 7, cutCount: 2);
      expect(encoded(s.outbox.queue), [
        startAt([400, 0]),
        ptJson(1000, 0),
        endJson,
        eraseJson([7]),
      ]);
      expect(heldAs(s.outbox), [
        [
          1,
          0,
          [0, 2],
        ],
      ]);
      expect(shows(s.board), [
        [
          null,
          1,
          [400, 0, 1000, 0],
          [0, 2],
          null,
        ],
      ]);
      // A second part left with nothing: never sent, nor its removal.
      final v = tab();
      v.eraseWith(Tool.erase, 4, [const Offset(399, 0), const Offset(1010, 0)]);
      s = v.rejoin(incoming, cutStroke: 7, cutCount: 2);
      expect(encoded(s.outbox.queue), [
        eraseRuns(7, [982, 1000]),
      ]);
      expect(s.outbox.held, isEmpty);
      expect(shows(s.board), [
        [
          7,
          null,
          [0, 0, 400, 0],
          [982, 1000],
          null,
        ],
      ]);
      // Nothing erased: as spec 004, part 1 shown as the room has it.
      s = tab().rejoin(
        roomCut(
          {
            7: [0, 0, 400, 0],
          },
          {
            7: [100, 200],
          },
        ),
        cutStroke: 7,
        cutCount: 2,
      );
      expect(encoded(s.outbox.queue), [
        startAt([400, 0]),
        ptJson(1000, 0),
        endJson,
      ]);
      expect(s.outbox.held, isEmpty);
      expect(
        [for (final x in s.board.strokes) x.parts],
        [
          [100, 200],
          <int>[],
        ],
      );
    });

    test('005 FR-18 (Q26), cut, erased before the loss: those erasures, '
        'rounded to the whole stroke\'s marks, are rounded again to each '
        'part\'s; a short first part they cover goes whole', () {
      final t = _Tab();
      t.drawLine([
        const Offset(0, 0),
        const Offset(400, 0),
        const Offset(1000, 0),
      ]);
      t.send();
      t.answer(7);
      t.send(); // the end queued
      t.eraseWith(Tool.erase, 4, [const Offset(400.5, 0)]); // before the loss
      expect(t.board.strokes.single.parts, [394, 407]);
      t.lose();
      t.eraseWith(Tool.erase, 4, [const Offset(700.5, 0)]); // after it
      final r = t.rejoin(
        room({
          7: [0, 0, 400, 0],
        }),
        cutStroke: 7,
        cutCount: 2,
      );
      expect(encoded(r.outbox.queue), [
        startAt([400, 0]),
        ptJson(1000, 0),
        endJson,
        eraseRuns(7, [985, 1000]),
      ]);
      expect(heldAs(r.outbox), [
        [
          1,
          0,
          [0, 12, 490, 511],
        ],
      ]);
      // A first part of 4.5 px inside an erasure rounded to the whole
      // stroke's 1 px marks: removed whole.
      final u = _Tab();
      u.drawLine([
        const Offset(0, 0),
        const Offset(4.5, 0),
        const Offset(1000, 0),
      ]);
      u.send();
      u.answer(7);
      u.send();
      u.eraseWith(Tool.erase, 4, [const Offset(0, 0)]);
      expect(u.board.strokes.single.parts, [0, 6]);
      u.lose();
      final s = u.rejoin(
        room({
          7: [0, 0, 4.5, 0],
        }),
        cutStroke: 7,
        cutCount: 2,
      );
      expect(encoded(s.outbox.queue), [
        startAt([4.5, 0]),
        ptJson(1000, 0),
        endJson,
        eraseJson([7]),
      ]);
      expect(heldAs(s.outbox), [
        [
          1,
          0,
          [0, 2],
        ],
      ]);
      expect(s.board.strokes.map((x) => x.local), [1]);
    });

    test('005: with the Stroke eraser, spec 004 FR-14\'s first bullet is '
        'unchanged: a cut stroke erased while Reconnecting goes whole, only '
        'its first part\'s removal is sent (FR-28)', () {
      final t = _Tab();
      t.drawLine([
        const Offset(0, 0),
        const Offset(400, 0),
        const Offset(1000, 0),
      ]);
      t.send();
      t.answer(7);
      t.send();
      t.lose();
      t.eraseWith(Tool.strokeErase, 4, [const Offset(700, 0)]);
      expect(t.board.strokes, isEmpty);
      final r = t.rejoin(
        room({
          7: [0, 0, 400, 0],
        }),
        cutStroke: 7,
        cutCount: 2,
      );
      expect(encoded(r.outbox.queue), [
        eraseJson([7]),
      ]);
      expect(r.outbox.held, isEmpty);
      expect(r.board.strokes, isEmpty);
    });

    test('005 new life: a stroke in doubt whose exact spans round out to all '
        'of it is not sent at all (FR-17, FR-18, FR-3)', () {
      final t = _Tab();
      t.drawLine([const Offset(0, 0), const Offset(1000, 0)]); // local 0
      t.send();
      t.answer(7); // its point and end queued
      t.lose();
      // All but 0.3 px at its end: exact, so not removed whole.
      t.eraseWith(Tool.erase, 4, [
        const Offset(-10, 0),
        const Offset(993.7, 0),
      ]);
      final exact = t.board.strokes.single.exact!.single;
      expect([exact.from, exact.to], [0, closeTo(999.7, 1e-9)]);
      expect(unsentWhole(t.board, t.o), isEmpty);
      final r = t.rejoin(room({}), sameLife: false);
      expect(r.board.strokes, isEmpty);
      expect(r.outbox.queue, isEmpty);
      expect(r.outbox.held, isEmpty);
    });

    test('005 new life (FR-17, Q19): own strokes sent whole, then new removals '
        'of every part the drawer\'s board shows erased, in the order of '
        'each stroke\'s first erasure; old removals dropped; a stroke started '
        'meanwhile does not wait for them; unsentWhole is what is sent', () {
      final t = _Tab();
      t.board = room({
        4: [0, 100, 1000, 100],
      });
      t.drawLine([const Offset(0, 0), const Offset(1000, 0)]); // local 0
      t.send();
      t.answer(7); // its point and end queued
      t.drawLine([const Offset(0, 50), const Offset(1000, 50)]); // local 1
      t.send(); // (only 0's point: 1 waits for nothing yet)
      t.eraseWith(Tool.erase, 4, [const Offset(300.5, 50)]); // local 1 first
      t.eraseWith(Tool.erase, 4, [const Offset(100.5, 0)]); // then local 0
      t.eraseWith(Tool.erase, 4, [const Offset(500.5, 100)]); // another's
      t.drawLine([const Offset(0, 75), const Offset(1000, 75)]); // local 2
      t.lose();
      t.eraseWith(Tool.erase, 4, [const Offset(800.5, 0)]); // exact on 0
      expect(t.board.strokes[1].exact, [(from: 794.5, to: 806.5)]);
      final whole = unsentWhole(t.board, t.o);
      final r = t.rejoin(
        room({
          0: [99, 99],
        }),
        sameLife: false,
      );
      expect(shows(r.board), [
        [
          0,
          null,
          [99, 99],
          <int>[],
          null,
        ],
        [
          null,
          0,
          [0, 0, 1000, 0],
          [94, 107, 794, 807],
          null,
        ],
        [
          null,
          1,
          [0, 50, 1000, 50],
          [294, 307],
          null,
        ],
        [
          null,
          2,
          [0, 75, 1000, 75],
          <int>[],
          null,
        ],
      ]);
      expect(
        shows((
          strokes: whole,
          drawing: null,
          lastPointMs: null,
          nextLocal: 0,
          color: 0,
          width: 4,
          notice: false,
          tool: Tool.draw,
          eraser: 12,
          erase: null,
          unstarted: null,
          unsure: const <int>{},
        )),
        shows(r.board).sublist(1),
      );
      final next = t.o.nextSeq;
      expect(encoded(r.outbox.queue), [
        startAt([0, 0]),
        ptJson(1000, 0),
        endJson,
        startAt([0, 50]),
        ptJson(1000, 50),
        endJson,
        startAt([0, 75]),
        ptJson(1000, 75),
        endJson,
      ]);
      expect({for (final i in r.outbox.queue) i.seq}, {next});
      // Local 1 was erased first, so its removal comes first; at the next
      // seq, so nothing queued, nor a stroke continuing, waits for them.
      expect(heldAs(r.outbox), [
        [
          1,
          next,
          [294, 307],
        ],
        [
          0,
          next,
          [94, 107, 794, 807],
        ],
      ]);
      expect(r.outbox.nextSeq, next);
      expect(r.board.unsure, isEmpty);
      t.board = r.board;
      t.o = r.outbox;
      // Nothing waits for the new removals: all three strokes go out.
      expect(t.flushWire(), hasLength(9));
      // A later erase removes local 1 whole: a stroke started after it waits
      // for it (003 FR-30).
      t.eraseWith(Tool.strokeErase, 4, [const Offset(500, 50)]);
      t.drawLine([const Offset(0, 90), const Offset(1000, 90)]); // local 3
      expect(t.flushWire(), isEmpty);
      t.answer(20);
      t.answer(21);
      t.answer(22);
      // Released at their answers, they go out together, then local 3.
      expect(t.flushWire(), [
        partsJson(
          [20, 21],
          [
            encodeRuns([94, 107, 794, 807]),
            '',
          ],
        ),
        startAt([0, 90]),
        ptJson(1000, 90),
        endJson,
      ]);
    });

    test('005 FR-13: 500 removals with FR-18\'s among them, each carrying as '
        'many parts as it can, take at most 200 erase messages of at most '
        '1024 bytes', () {
      final t = _Tab();
      t.board = withSelection(t.board, width: 2);
      // A 10,000 px stroke the server cuts in the middle.
      t.drawLine([
        const Offset(0, 0),
        const Offset(5000, 0),
        const Offset(10000, 0),
      ]);
      t.send();
      t.answer(7);
      t.send();
      t.lose();
      // Small erasures 10 px wide every 20 px: 250 parts on each part.
      for (var i = 0; i < 500; i++) {
        t.eraseWith(Tool.erase, 4, [Offset(10.0 + 20 * i, 0)]);
      }
      final r = t.rejoin(
        room({
          7: [0, 0, 5000, 0],
        }),
        cutStroke: 7,
        cutCount: 2,
      );
      expect(r.outbox.held.single.runs, hasLength(2 * 250));
      t.board = r.board;
      t.o = r.outbox;
      // 498 others' removals of 500 parts each, behind FR-18's.
      t.o = queueRemovals(t.o, const [], [
        for (var n = 0; n < 498; n++)
          cutOf(other(1000000000000000 + n), heaviest(n % 2)),
      ]);
      final sent = t.flushWire();
      t.answer(8000000000000000);
      sent.addAll(t.flushWire());
      final erases = [
        for (final m in sent)
          if (m.contains('"erase"')) m,
      ];
      expect([
        for (final m in erases)
          ...(jsonDecode(m) as Map<String, dynamic>)['strokes'] as List,
      ], hasLength(500));
      expect(erases.length, lessThanOrEqualTo(200));
      for (final m in erases) {
        expect(utf8.encode(m).length, lessThanOrEqualTo(1024));
      }
    });

    // --- Spec 006 T3: what was in flight at the loss, kept apart; a room
    // that stayed alive, and an ended room life. ---

    List<int?> locals(List<OutboxItem> items) => [
      for (final i in items) i.local,
    ];

    /// The tab after [r], going on with it.
    void take(_Tab t, ({Board board, StrokeOutbox outbox}) r) {
      t.board = r.board;
      t.o = r.outbox;
    }

    for (final notice in [false, true]) {
      final how = notice ? 'with' : 'without';

      test('006 stayed alive, $how the notice at the loss: what was in flight '
          'goes back in front of the queue in send order; nothing is lost '
          '(FR-23, FR-32)', () {
        final t = _Tab();
        t.board = room({
          4: [4, 4],
          5: [5, 5],
        });
        t.draw([0, 1]); // local 0
        t.sendAll(); // unanswered
        t.erase((s) => s.number == 4);
        t.send();
        t.lose();
        expect(encoded(t.o.sent), [
          startJson,
          ptJson(1, 1),
          endJson,
          eraseJson([4]),
        ]);
        expect(t.o.inFlight, isEmpty);
        expect(t.o.queue, isEmpty);
        t.erase((s) => s.number == 5); // while Reconnecting
        t.draw([20]); // local 1
        final r = t.rejoin(
          room({
            4: [4, 4],
            5: [5, 5],
          }),
          noticeAtLoss: notice,
        );
        expect(encoded(r.outbox.queue), [
          startJson,
          ptJson(1, 1),
          endJson,
          eraseJson([4]),
          eraseJson([5]),
          startAt([20, 20]),
          endJson,
        ]);
        expect(r.outbox.sent, isEmpty);
        expect(shows(r.board).map((s) => s[1]), [0, 1]);
      });

      test('006 the room life ended, $how the notice at the loss: a stroke '
          'whose end was not sent goes whole (S1); one whose end was sent '
          '${notice ? 'is lost' : 'goes again whole'} (S5); one known applied '
          'is gone; no removal is sent (R1) (FR-23, FR-32, FR-34)', () {
        final t = _Tab();
        t.board = room({
          4: [4, 4],
          5: [5, 5],
        });
        t.draw([0, 1]); // local 0: known applied
        t.sendAll();
        t.answer(7);
        t.draw([10, 11]); // local 1: numbered, its end in flight (S5)
        t.send();
        t.answer(8); // 0's end came before this start
        t.sendAll();
        t.draw([20, 21]); // local 2: unanswered, its end in flight (S5)
        t.sendAll();
        t.erase((s) => s.number == 4); // in flight (R1)
        t.send();
        t.draw([30, 31]); // local 3: only its start sent (S1)
        t.send();
        t.draw([40]); // local 4: never sent (S1)
        t.erase((s) => s.number == 5); // queued (R1)
        t.lose();
        t.draw([50, 51], release: false); // local 5: being drawn (S1)
        final r = t.rejoin(
          room({
            0: [99, 99],
          }),
          sameLife: false,
          noticeAtLoss: notice,
        );
        final again = notice ? [3, 4, 5] : [1, 2, 3, 4, 5];
        expect(encoded(r.outbox.queue), [
          if (!notice)
            for (final x in [10.0, 20.0]) ...[
              startAt([x, x]),
              ptJson(x + 1, x + 1),
              endJson,
            ],
          startAt([30, 30]),
          ptJson(31, 31),
          endJson,
          startAt([40, 40]),
          endJson,
          startAt([50, 50]),
          ptJson(51, 51),
        ]);
        expect(locals(r.outbox.queue).toSet(), again);
        expect(r.outbox.sent, isEmpty);
        expect(r.outbox.inFlight, isEmpty);
        expect(r.outbox.held, isEmpty);
        expect(r.outbox.awaiting, isEmpty);
        expect(
          [for (final s in r.board.strokes) (s.number, s.local)],
          [(0, null), for (final l in again) (null, l)],
        );
        expect(r.board.drawing, 5);
      });

      test('006 the room life ended, $how the notice at the loss: a stroke '
          'whose end was sent, partly erased, is '
          '${notice ? 'lost with its removals and no longer unsent' : 'sent '
                    'again with a new removal and unsent until it has gone'} '
          '(S5; FR-33, FR-34)', () {
        final t = _Tab();
        t.drawLine([const Offset(0, 0), const Offset(1000, 0)]);
        t.send();
        t.answer(7);
        t.sendAll(); // its end in flight
        t.eraseWith(Tool.erase, 4, [const Offset(500, 0)]);
        t.send(); // the removal in flight too
        t.lose();
        t.eraseWith(Tool.erase, 4, [const Offset(200, 0)]); // queued
        expect(hasUnsent(t.o), isTrue);
        final erased = unsentWhole(t.board, t.o).single.parts;
        expect(erased, hasLength(4)); // both erasures
        take(t, t.rejoin(room({}), sameLife: false, noticeAtLoss: notice));
        if (notice) {
          expect(t.board.strokes, isEmpty);
          expect(t.o.held, isEmpty);
          expect(hasUnsent(t.o), isFalse);
          expect(t.flushWire(), isEmpty);
          return;
        }
        expect(heldAs(t.o).map((h) => [h[0], h[2]]), [
          [0, erased],
        ]);
        expect(hasUnsent(t.o), isTrue);
        expect(t.flushWire(), [
          startAt([0, 0]),
          ptJson(1000, 0),
          endJson,
        ]);
        expect(hasUnsent(t.o), isTrue); // its removal waits for the answer
        t.answer(3);
        expect(t.flushWire(), [eraseRuns(3, erased)]);
        expect(hasUnsent(t.o), isFalse);
      });

      test('006 the room life ended, $how the notice at the loss: the new '
          'removals keep the order of each stroke\'s first erasure, also when '
          'that one was in flight at the loss (FR-33; 005 FR-17)', () {
        final t = _Tab();
        t.drawLine([const Offset(0, 0), const Offset(1000, 0)]); // local 0
        t.send();
        t.answer(7);
        t.sendAll();
        t.eraseWith(Tool.erase, 4, [const Offset(500, 0)]); // the first
        t.send();
        t.drawLine([const Offset(0, 100), const Offset(1000, 100)]); // 1
        t.eraseWith(Tool.erase, 4, [const Offset(500, 100)]); // the second
        t.lose();
        t.eraseWith(Tool.erase, 4, [const Offset(200, 0)]); // more of 0
        expect(locals(t.o.sent), [0, 0, null]);
        expect(t.o.queue.last.message.strokes, [7]);
        final r = t.rejoin(room({}), sameLife: false, noticeAtLoss: notice);
        expect(r.outbox.held.map((h) => h.local), [if (!notice) 0, 1]);
      });

      test('006 the room life ended, $how the notice at the loss: a stroke '
          'accepted, the rest of it never sent, goes whole (S1), its first '
          'erasure, made while Reconnecting, before a later one of another '
          'stroke (FR-23, FR-33; 005 FR-17)', () {
        final t = _Tab();
        t.drawLine([const Offset(0, 100), const Offset(1000, 100)]); // 0
        t.drawLine([const Offset(0, 0), const Offset(1000, 0)]); // local 1
        t.send();
        t.answer(7); // stroke 0: its point and end still queued
        t.lose();
        expect(t.o.sent, isEmpty);
        expect(locals(t.o.queue), [0, 0, 1, 1, 1]);
        t.eraseWith(Tool.erase, 4, [const Offset(500, 100)]); // of 0, first
        t.eraseWith(Tool.erase, 4, [const Offset(500, 0)]); // of 1
        final r = t.rejoin(room({}), sameLife: false, noticeAtLoss: notice);
        expect(encoded(r.outbox.queue), [
          startAt([0, 100]),
          encode(pt(1000, 100)),
          endJson,
          startAt([0, 0]),
          ptJson(1000, 0),
          endJson,
        ]);
        expect(r.outbox.held.map((h) => h.local), [0, 1]);
      });
    }

    test('006 a second loss before ready changes nothing in sent (FR-23; '
        'Definitions: last full connection)', () {
      final t = _Tab();
      t.draw([0, 1]);
      t.sendAll();
      t.lose();
      t.draw([20]); // while Reconnecting
      final sent = t.o.sent, starts = t.o.starts;
      expect(encoded(sent), [startJson, ptJson(1, 1), endJson]);
      t.lose();
      expect(t.o.sent, sent);
      expect(t.o.starts.locals, starts.locals);
      expect(encoded(t.o.queue), [
        startAt([20, 20]),
        endJson,
      ]);
      expect(encoded(t.rejoin(room({})).outbox.queue), [
        startJson,
        ptJson(1, 1),
        endJson,
        startAt([20, 20]),
        endJson,
      ]);
    });

    test('006 unsentWhole and hasUnsent count a stroke whose end was in '
        'flight at the loss, not one known applied (FR-34; 005 FR-33)', () {
      final t = _Tab();
      t.draw([0, 1]); // local 0
      t.sendAll();
      t.answer(7);
      t.draw([10, 11]); // local 1
      t.send();
      t.answer(8); // 0's end known applied
      t.sendAll(); // 1's end in flight
      expect(hasUnsent(t.o), isFalse);
      expect(unsentWhole(t.board, t.o), isEmpty);
      t.lose();
      expect(t.o.queue, isEmpty);
      expect(hasUnsent(t.o), isTrue);
      expect(
        [for (final s in unsentWhole(t.board, t.o)) (s.number, s.local)],
        [(null, 1)],
      );
    });

    test('006 a refusal replayed after the loss drops every item of its '
        'stroke from sent and queue, and no other (FR-34; 004 FR-16, '
        'FR-20)', () {
      final t = _Tab();
      t.draw([0, 1]); // local 0: all sent
      t.sendAll();
      t.draw([10, 11]); // local 1: its start sent
      t.send();
      t.lose();
      expect(locals(t.o.sent), [0, 0, 0, 1]);
      expect(locals(t.o.queue), [1, 1]);
      t.answer(null);
      expect(locals(t.o.sent), [1]);
      expect(locals(t.o.queue), [1, 1]);
      t.answer(null);
      expect(t.o.sent, isEmpty);
      expect(t.o.queue, isEmpty);
      expect(hasUnsent(t.o), isFalse);
      expect(t.o.seen, 2);
    });

    // Gap 1: the starts of the last full connection.

    /// Three strokes sent whole, the first accepted, the second refused.
    _Tab threeStarts() {
      final t = _Tab();
      for (final x in [0.0, 10.0, 20.0]) {
        t.draw([x]);
      }
      t.sendAll();
      t.answer(7);
      t.answer(null);
      return t;
    }

    test('006 starts: the own starts sent since the last full connection '
        'began, in send order, from the number of the first; a start still '
        'queued is not one (FR-31)', () {
      final t = _Tab();
      t.draw([0]);
      t.draw([10]);
      expect(t.o.starts.locals, isEmpty);
      t.send();
      expect(t.o.starts.locals, [0]);
      t.sendAll();
      expect(t.o.starts.locals, [0, 1]);
      expect(t.o.starts.first, 0);
    });

    test('006 starts: an accepted and a refused start keep their places '
        '(FR-31)', () {
      final t = threeStarts();
      expect(t.o.starts.locals, [0, 1, 2]);
      expect(t.o.starts.first, 0);
      expect(t.o.seen, 2);
    });

    test('006 starts: a loss leaves them as they are, and so does an answer '
        'replayed after it (FR-31)', () {
      final t = threeStarts()..lose();
      expect(t.o.starts.locals, [0, 1, 2]);
      expect(t.o.starts.first, 0);
      t.answer(null);
      expect(t.o.starts.locals, [0, 1, 2]);
      expect(t.o.starts.first, 0);
    });

    for (final alive in [true, false]) {
      test('006 starts: ${alive ? 'stayed alive' : 'the room life ended'}: '
          'readmit leaves seen as it is and begins starts again at it '
          '(FR-31)', () {
        final t = threeStarts()..lose();
        take(
          t,
          t.rejoin(
            alive
                ? room({
                    7: [0, 0],
                  })
                : room({}),
            sameLife: alive,
          ),
        );
        expect(t.o.seen, 2);
        expect(t.o.starts.first, 2);
        expect(t.o.starts.locals, isEmpty);
        t.sendAll(); // the unanswered one again
        expect(t.o.starts.first, 2);
        expect(t.o.starts.locals, [2]);
      });
    }

    // Q36: an answer replayed in a readmission cut short.

    /// Stroke A (local 0, points 0 and 1) whole in flight but for its start,
    /// then stroke B's start (local 1, at 10), B still being drawn; lost, and
    /// B's `accepted` replayed.
    _Tab answeredAfterLoss() {
      final t = _Tab();
      t.draw([0, 1]);
      t.send();
      t.answer(7);
      t.sendAll();
      t.draw([10], release: false);
      t.send();
      t.lose();
      expect(encoded(t.o.sent), [
        ptJson(1, 1),
        endJson,
        startAt([10, 10]),
      ]);
      expect(t.o.seen, 1);
      t.answer(8);
      return t;
    }

    test('006 a replayed accepted takes its own start out of sent and nothing '
        'else: what was sent before it still counts as unsent (FR-34; '
        'Q36)', () {
      final t = answeredAfterLoss();
      expect(
        [for (final s in t.board.strokes) (s.number, s.local)],
        [(7, 0), (8, 1)],
      );
      expect(t.o.seen, 2);
      expect(encoded(t.o.sent), [ptJson(1, 1), endJson]);
      expect(t.o.queue, isEmpty);
      expect(hasUnsent(t.o), isTrue);
      expect(unsentWhole(t.board, t.o).map((s) => s.local), [0, 1]);
      t.lose(); // cut short: the first loss still decides
      expect(encoded(t.o.sent), [ptJson(1, 1), endJson]);
    });

    test('006 … then stayed alive: the earlier stroke is shown from the '
        'room\'s board and not sent again (FR-23; Q36)', () {
      final t = answeredAfterLoss();
      final r = t.rejoin(
        room({
          7: [0, 0, 1, 1],
          8: [10, 10],
        }),
        cutStroke: 8,
        cutCount: 1,
      );
      expect(r.outbox.queue, isEmpty);
      expect(hasUnsent(r.outbox), isFalse);
      expect(
        [for (final s in r.board.strokes) (s.number, s.local)],
        [(7, null), (8, null), (null, 2)],
      );
    });

    for (final notice in [false, true]) {
      test('006 … then the room life ended, ${notice ? 'with' : 'without'} '
          'the notice at the loss: the earlier stroke is '
          '${notice ? 'lost' : 'sent whole'} (S5; FR-23; Q36)', () {
        final t = answeredAfterLoss();
        final r = t.rejoin(room({}), sameLife: false, noticeAtLoss: notice);
        expect(encoded(r.outbox.queue), [
          if (!notice) ...[startJson, ptJson(1, 1), endJson],
          startAt([10, 10]),
        ]);
        expect(r.board.strokes.map((s) => s.local), [if (!notice) 0, 1]);
      });

      test('006 … a removal sent before the answered start stays in sent, and '
          'is dropped when the room life ended, '
          '${notice ? 'with' : 'without'} the notice at the loss (R1; FR-32; '
          'Q36)', () {
        final t = _Tab();
        t.board = room({
          4: [4, 4],
        });
        t.erase((s) => s.number == 4);
        t.send();
        t.draw([10], release: false);
        t.send();
        t.lose();
        t.answer(8);
        expect(encoded(t.o.sent), [
          eraseJson([4]),
        ]);
        expect(hasUnsent(t.o), isTrue);
        final r = t.rejoin(
          room({
            4: [90, 90],
          }),
          sameLife: false,
          noticeAtLoss: notice,
        );
        expect(encoded(r.outbox.queue), [
          startAt([10, 10]),
        ]);
        expect(r.outbox.sent, isEmpty);
        expect(r.outbox.held, isEmpty);
        expect(r.board.strokes.map((s) => s.number), [4, null]);
      });
    }

    /// Stroke B's start alone sent (at 10), its press still held; lost, and
    /// its `accepted` replayed.
    _Tab onlyStart() {
      final t = _Tab();
      t.draw([10], release: false);
      t.send();
      t.lose();
      expect(hasUnsent(t.o), isTrue);
      t.answer(8);
      return t;
    }

    test('006 only the answered start had been sent, the press still held: '
        'nothing is unsent; stayed alive, cut at its first point: nothing is '
        'sent until the next point, a second part from the last applied one '
        '(FR-23, FR-34; Q36)', () {
      final t = onlyStart();
      expect(t.o.sent, isEmpty);
      expect(hasUnsent(t.o), isFalse);
      expect(t.o.starts.first, 0);
      expect(t.o.starts.locals, [0]);
      take(
        t,
        t.rejoin(
          room({
            8: [10, 10],
          }),
          cutStroke: 8,
          cutCount: 1,
        ),
      );
      expect(t.flushWire(), isEmpty);
      t.move(11);
      expect(t.flushWire(), [
        startAt([10, 10]),
        ptJson(11, 11),
      ]);
    });

    test('006 … or the room life ended: that stroke is sent whole, with one '
        'start, and the drawing goes on (S1; FR-23; Q36)', () {
      for (final notice in [false, true]) {
        final t = onlyStart();
        take(t, t.rejoin(room({}), sameLife: false, noticeAtLoss: notice));
        t.move(11);
        t.release();
        expect(t.flushWire(), [
          startAt([10, 10]),
          ptJson(11, 11),
          endJson,
        ]);
      }
    });

    test('006 points sent after the answered start stay in sent and count as '
        'unsent; stayed alive, cut at its first point: a new start there, '
        'then those points and the later ones, none missing and none twice '
        '(FR-23, FR-34; Q36)', () {
      final t = _Tab();
      t.draw([10, 11, 12], release: false);
      t.sendAll();
      t.lose();
      t.answer(8);
      expect(encoded(t.o.sent), [ptJson(11, 11), ptJson(12, 12)]);
      expect(t.o.queue, isEmpty);
      expect(hasUnsent(t.o), isTrue);
      t.move(13); // while Reconnecting
      final r = t.rejoin(
        room({
          8: [10, 10],
        }),
        cutStroke: 8,
        cutCount: 1,
      );
      expect(encoded(r.outbox.queue), [
        startAt([10, 10]),
        ptJson(11, 11),
        ptJson(12, 12),
        ptJson(13, 13),
      ]);
      expect(r.board.strokes.last.points, [10, 10, 11, 11, 12, 12, 13, 13]);
    });

    // --- Spec 006 T4: a room brought back while the tab was away. ---

    /// `ready` with a record: the tab's start number [first] + i was saved
    /// as saved[i], -1 if it was not.
    BroughtBack record(List<int> saved, [int first = 0]) =>
        BroughtBack(first: first, saved: saved);
    const noRecord = BroughtBack(); // an absent `saved` is read as []

    /// A stroke through 0 to 3 of which the first [sends] messages went out
    /// (its start, its points, its end), answered 7 if [known]; lost.
    _Tab lostStroke(int sends, {bool known = false, bool release = true}) {
      final t = _Tab();
      t.draw([0, 1, 2, 3], release: release);
      for (var i = 0; i < sends; i++) {
        t.send();
        if (i == 0 && known) t.answer(7);
      }
      t.lose();
      return t;
    }

    /// [n] points along the diagonal, from 0.
    List<double> upTo(int n) => [
      for (var i = 0; i < n; i++) ...[i.toDouble(), i.toDouble()],
    ];
    String ptsJson(List<double> xs) => encode(
      Message(type: MessageType.POINTS, points: [for (final x in xs) ...[x, x]]),
    );
    final wholeWire = [
      startJson,
      ptsJson([1, 2, 3]),
      endJson,
    ];
    final restWire = [
      startAt([1, 1]),
      ptsJson([2, 3]),
      endJson,
    ];
    List<Object?> ids(Board b) => [
      for (final s in b.strokes) (s.number, s.local),
    ];

    /// A line from 0 to 1000 with a point at 400, along y = [y], of which
    /// the first [sends] messages went out, answered [number] if given.
    void lineSent(_Tab t, int sends, {int? number, double y = 0}) {
      t.drawLine([Offset(0, y), Offset(400, y), Offset(1000, y)]);
      for (var i = 0; i < sends; i++) {
        t.send();
        if (i == 0 && number != null) t.answer(number);
      }
    }

    void eraseX(_Tab t, double x, [double y = 0]) =>
        t.eraseWith(Tool.erase, 4, [Offset(x, y)]);
    final lineWire = [
      startAt([0, 0]),
      encode(
        Message(type: MessageType.POINTS, points: const [400, 0, 1000, 0]),
      ),
      endJson,
    ];
    const line = <double>[0, 0, 400, 0, 1000, 0];
    const first400 = <double>[0, 0, 400, 0];

    for (final notice in [false, true]) {
      final how = 'brought back, ${notice ? 'with' : 'without'} the notice';

      test('006 $how: S1, a stroke whose end was not sent and not saved goes '
          'whole, with a record and without one; so does one of a tab whose '
          'record has no start (FR-7, FR-23)', () {
        for (final (sends, known) in [
          (0, false),
          (1, false),
          (1, true),
          (2, false),
          (2, true),
        ]) {
          for (final back in [
            record([if (sends > 0) -1]),
            noRecord,
          ]) {
            final why = 'sends $sends, known $known, record ${back.first}';
            final t = lostStroke(sends, known: known);
            final seen = t.o.seen;
            take(
              t,
              t.rejoin(
                room({
                  3: [90, 90],
                }),
                returned: back,
                noticeAtLoss: notice,
              ),
            );
            expect(ids(t.board), [(3, null), (null, 0)], reason: why);
            expect(t.board.strokes.last.points, upTo(4), reason: why);
            expect(t.o.sent, isEmpty, reason: why);
            expect(t.o.awaiting, isEmpty, reason: why);
            expect(
              t.o.seen,
              back.first == null ? seen : back.saved.length,
              reason: why,
            );
            expect(hasUnsent(t.o), isTrue, reason: why);
            expect(t.flushWire(), wholeWire, reason: why);
            expect(hasUnsent(t.o), isFalse, reason: why);
          }
        }
      });

      test('006 $how: S1, a stroke still being drawn is never known applied: '
          'its start accepted, whether or not anything of it is left in sent '
          'or queue, it goes whole and the drawing goes on as the same stroke '
          '(FR-7, FR-23; Review 8)', () {
        for (final (sends, known) in [(1, false), (1, true), (2, true)]) {
          for (final back in [
            record([-1]),
            noRecord,
          ]) {
            final why = 'sends $sends, known $known, record ${back.first}';
            final t = lostStroke(sends, known: known, release: false);
            take(
              t,
              t.rejoin(room({}), returned: back, noticeAtLoss: notice),
            );
            expect(ids(t.board), [(null, 0)], reason: why);
            expect(t.board.drawing, 0, reason: why);
            t.move(4);
            t.release();
            expect(t.flushWire(), [
              startJson,
              ptsJson([1, 2, 3, 4]),
              endJson,
            ], reason: why);
          }
        }
        // Nothing of it in sent nor in queue: only its start had gone.
        final t = _Tab()..draw([0], release: false);
        t.send();
        t.answer(7);
        t.lose();
        expect([t.o.sent, t.o.queue], [isEmpty, isEmpty]);
        take(
          t,
          t.rejoin(room({}), returned: noRecord, noticeAtLoss: notice),
        );
        t.move(1);
        t.release();
        expect(t.flushWire(), [startJson, ptJson(1, 1), endJson]);
      });

      test('006 $how: S2, the end not sent and the server cut it: only the '
          'rest is sent, from the cut point, also when the first part was '
          'erased since; nothing if only the end was left (FR-23)', () {
        for (final (known, back, there) in [
          (true, record([7]), true),
          (true, record([7]), false),
          (false, record([7]), true),
          (false, record([7]), false),
          (true, noRecord, true),
        ]) {
          final why = 'known $known, record ${back.first}, there $there';
          Board incoming(int points) => room({if (there) 7: upTo(points)});
          ({Board board, StrokeOutbox outbox}) rejoin(_Tab t, int points) =>
              t.rejoin(
                incoming(points),
                returned: back,
                noticeAtLoss: notice,
                cutStroke: back.first == null ? null : 7,
                cutCount: back.first == null ? null : points,
              );
          var t = lostStroke(2, known: known);
          take(t, rejoin(t, 2));
          expect(ids(t.board), [if (there) (7, null), (null, 1)], reason: why);
          expect(t.board.strokes.last.points, [1, 1, 2, 2, 3, 3], reason: why);
          expect(t.flushWire(), restWire, reason: why);
          t = lostStroke(2, known: known); // only the end left
          take(t, rejoin(t, 4));
          expect(ids(t.board), [if (there) (7, null)], reason: why);
          expect(hasUnsent(t.o), isFalse, reason: why);
          // Still being drawn: with points left, and with none.
          t = lostStroke(2, known: known, release: false);
          take(t, rejoin(t, 2));
          t.move(4);
          expect(t.flushWire(), [
            startAt([1, 1]),
            ptsJson([2, 3, 4]),
          ], reason: why);
          t = lostStroke(2, known: known, release: false);
          take(t, rejoin(t, 4));
          expect(t.flushWire(), isEmpty, reason: why);
          t.move(4);
          expect(t.flushWire(), [
            startAt([3, 3]),
            ptJson(4, 4),
          ], reason: why);
        }
      });

      test('006 $how: S3, the end sent and saved whole: never sent again, '
          'shown as the room has it, also when erased since (FR-22, '
          'FR-23)', () {
        for (final (known, back, there) in [
          (true, record([7]), true),
          (true, record([7]), false),
          (false, record([7]), true),
          (false, record([7]), false),
          (true, noRecord, true),
        ]) {
          final why = 'known $known, record ${back.first}, there $there';
          final t = lostStroke(3, known: known);
          take(
            t,
            t.rejoin(
              room({if (there) 7: upTo(4)}),
              returned: back,
              noticeAtLoss: notice,
            ),
          );
          expect(ids(t.board), [if (there) (7, null)], reason: why);
          expect(hasUnsent(t.o), isFalse, reason: why);
          expect(t.flushWire(), isEmpty, reason: why);
        }
      });

      test('006 $how: S4, the end sent and the server cut it: the first part '
          'stays; the rest is ${notice ? 'lost' : 'sent'}; nothing if only '
          'the end was left (FR-23, FR-34)', () {
        for (final (known, back, there) in [
          (true, record([7]), true),
          (true, record([7]), false),
          (false, record([7]), true),
          (true, noRecord, true),
        ]) {
          final why = 'known $known, record ${back.first}, there $there';
          for (final points in [2, 4]) {
            final t = lostStroke(3, known: known);
            take(
              t,
              t.rejoin(
                room({if (there) 7: upTo(points)}),
                returned: back,
                noticeAtLoss: notice,
                cutStroke: back.first == null ? null : 7,
                cutCount: back.first == null ? null : points,
              ),
            );
            final rest = points == 2 && !notice;
            expect(ids(t.board), [
              if (there) (7, null),
              if (rest) (null, 1),
            ], reason: why);
            expect(hasUnsent(t.o), rest, reason: why);
            expect(t.flushWire(), rest ? restWire : isEmpty, reason: why);
          }
        }
      });

      test('006 $how: S5, the end sent and nothing saved, never applied, '
          'refused untold or lost with a failed save: '
          '${notice ? 'lost' : 'sent again whole'} (FR-15, FR-23, '
          'FR-34)', () {
        for (final known in [false, true]) {
          for (final back in [
            record([-1]),
            noRecord,
          ]) {
            final why = 'known $known, record ${back.first}';
            final t = lostStroke(3, known: known);
            take(
              t,
              t.rejoin(room({}), returned: back, noticeAtLoss: notice),
            );
            expect(ids(t.board), [if (!notice) (null, 0)], reason: why);
            expect(hasUnsent(t.o), !notice, reason: why);
            expect(t.flushWire(), notice ? isEmpty : wholeWire, reason: why);
            if (notice) continue;
            t.answer(null); // refused as any other start (004 FR-16)
            expect(t.board.strokes, isEmpty, reason: why);
            expect(t.board.notice, isTrue, reason: why);
          }
        }
      });

      test('006 $how: a stroke known applied is shown exactly as the room has '
          'it and never sent: on its board, erased, or missing with the '
          'record dropped (FR-22, FR-23; Q27)', () {
        for (final (back, there) in [
          (record([7, 8]), true),
          (record([7, 8]), false),
          (noRecord, true),
          (noRecord, false),
          if (notice) (record([-1, -1]), false),
        ]) {
          final why = 'record ${back.first} ${back.saved}, there $there';
          final t = _Tab();
          for (final x in [0.0, 10.0]) {
            t.draw([x, x + 1]);
          }
          t.sendAll();
          t.answer(7);
          t.answer(8); // so 7's end was applied
          t.lose();
          take(
            t,
            t.rejoin(
              room({
                if (there) 7: [0, 0, 1, 1],
                8: [10, 10, 11, 11],
              }),
              returned: back,
              noticeAtLoss: notice,
            ),
          );
          expect(t.flushWire().contains(startJson), isFalse, reason: why);
          expect(
            t.board.strokes.where((s) => s.points.first == 0).map((s) => s.number),
            [if (there) 7],
            reason: why,
          );
        }
      });

      test('006 $how: a start still unanswered numbered first + saved.length, '
          'or above, was not saved: S1 goes whole, S5 is '
          '${notice ? 'lost' : 'sent again'}, its answer counted from the new '
          'seen (FR-23; Gap 2)', () {
        // Starts 5 (saved), 6 and 7 (beyond the record), all sent whole.
        var t = _Tab();
        for (var i = 0; i < 5; i++) {
          t.draw([100.0 + i]);
        }
        t.sendAll();
        for (var i = 0; i < 5; i++) {
          t.answer(i);
        }
        for (final x in [0.0, 10.0, 20.0]) {
          t.draw([x, x + 1]);
        }
        t.sendAll();
        t.lose();
        expect(t.o.seen, 5);
        take(
          t,
          t.rejoin(
            room({
              5: [0, 0, 1, 1],
            }),
            returned: record([3, 4, 5], 3),
            noticeAtLoss: notice,
          ),
        );
        expect(t.o.seen, 6);
        expect(ids(t.board), [(5, null), if (!notice) ...[(null, 6), (null, 7)]]);
        expect(t.flushWire(), [
          if (!notice)
            for (final x in [10.0, 20.0]) ...[
              startAt([x, x]),
              ptJson(x + 1, x + 1),
              endJson,
            ],
        ]);
        if (!notice) {
          expect(t.o.starts.first, 6);
          t.answer(50);
          t.answer(51);
          expect(ids(t.board), [(5, null), (50, 6), (51, 7)]);
          expect(t.o.seen, 8);
        }
        // The last start sent, its end not: exactly at that number.
        t = lostStroke(1);
        take(
          t,
          t.rejoin(room({}), returned: record([]), noticeAtLoss: notice),
        );
        expect(t.o.seen, 0);
        expect(t.flushWire(), wholeWire);
        // And one above it, after a stroke at it whose end was sent.
        t = _Tab()..draw([50]);
        t.sendAll();
        t.draw([0, 1, 2, 3]);
        t.send();
        t.lose();
        take(
          t,
          t.rejoin(room({}), returned: record([]), noticeAtLoss: notice),
        );
        expect(t.flushWire(), [
          if (!notice) ...[
            startAt([50, 50]),
            endJson,
          ],
          ...wholeWire,
        ]);
      });

      test('006 $how: R1, a removal of a stroke that is not on the board is '
          'never sent, whether it had been sent, was waiting or was held '
          '(FR-32)', () {
        final t = _Tab();
        t.board = room({
          4: [4, 4],
          5: [5, 5],
        });
        t.erase((s) => s.number == 4);
        t.send();
        t.draw([20, 21]);
        t.sendAll();
        t.erase((s) => s.local == 0); // held
        t.erase((s) => s.number == 5); // waiting
        t.lose();
        expect(
          [t.o.sent, t.o.held, t.o.queue],
          [hasLength(4), hasLength(1), hasLength(1)],
        );
        take(
          t,
          t.rejoin(
            room({
              9: [9, 9],
            }),
            returned: record([-1]),
            noticeAtLoss: notice,
          ),
        );
        expect(ids(t.board), [(9, null)]);
        expect(hasUnsent(t.o), isFalse);
        expect(t.flushWire(), isEmpty);
      });

      test('006 $how: R2, a removal not sent goes to the stroke on the board, '
          'less what the board already shows; a held one to the identity its '
          'stroke was saved under, a first part\'s included (FR-32)', () {
        var t = _Tab();
        t.board = room({4: line});
        eraseX(t, 100);
        t.lose();
        eraseX(t, 700);
        take(
          t,
          t.rejoin(
            roomCut(
              {4: line},
              {
                4: [90, 110],
              },
            ),
            returned: noRecord,
            noticeAtLoss: notice,
          ),
        );
        expect(t.board.strokes.single.parts, [90, 110, 694, 706]);
        expect(t.flushWire(), [
          eraseRuns(4, [694, 706]),
        ]);
        // An own unanswered stroke, erased in part before the loss and after
        // it: rounded to the whole stroke's marks.
        t = _Tab();
        lineSent(t, 3);
        eraseX(t, 100);
        t.lose();
        eraseX(t, 700.5);
        expect(t.board.strokes.single.exact, hasLength(1));
        take(
          t,
          t.rejoin(
            room({7: line}),
            returned: record([7]),
            noticeAtLoss: notice,
          ),
        );
        expect(shows(t.board), [
          [7, null, line, [94, 106, 694, 707], null],
        ]);
        expect(t.o.held, isEmpty);
        expect(t.flushWire(), [
          eraseRuns(7, [94, 106, 694, 707]),
        ]);
        // Erased completely while its answer was missing: saved whole, and
        // only its first part saved.
        for (final (points, cut) in [(line, null), (first400, 7)]) {
          t = _Tab();
          lineSent(t, 3);
          t.eraseWith(Tool.strokeErase, 4, [const Offset(100, 0)]);
          t.lose();
          expect(t.o.held, hasLength(1));
          take(
            t,
            t.rejoin(
              room({7: points}),
              returned: record([7]),
              noticeAtLoss: notice,
              cutStroke: cut,
              cutCount: cut == null ? null : 2,
            ),
          );
          expect(t.board.strokes, isEmpty);
          expect(t.flushWire(), [
            eraseJson([7]),
          ]);
        }
      });

      test('006 $how: R3, a removal sent and saved is never sent again, whole '
          'or of a part (FR-32)', () {
        final t = _Tab();
        t.board = room({
          4: line,
          5: [5, 50],
        });
        eraseX(t, 100);
        t.erase((s) => s.number == 5);
        t.sendAll();
        t.lose();
        expect(t.o.sent, hasLength(2));
        take(
          t,
          t.rejoin(
            roomCut(
              {4: line},
              {
                4: [90, 110],
              },
            ),
            returned: record([]),
            noticeAtLoss: notice,
          ),
        );
        expect(t.board.strokes.single.parts, [90, 110]);
        expect(hasUnsent(t.o), isFalse);
      });

      test('006 $how: R4, a removal sent and not saved is '
          '${notice ? 'lost, and what it erased shows again; what was erased '
                    'later goes alone' : 'sent again, joined with what was '
                    'erased later'} (FR-15, FR-32, FR-34)', () {
        _Tab tab() {
          final t = _Tab();
          t.board = room({4: line});
          eraseX(t, 100);
          t.send();
          return t;
        }

        void back(_Tab t) => take(
          t,
          t.rejoin(
            room({4: line}),
            returned: noRecord,
            noticeAtLoss: notice,
          ),
        );

        var t = tab()..lose();
        back(t);
        expect(t.board.strokes.single.parts, notice ? isEmpty : [94, 106]);
        expect(hasUnsent(t.o), !notice);
        expect(t.flushWire(), [
          if (!notice) eraseRuns(4, [94, 106]),
        ]);
        // Erased more of it, before the loss and while Reconnecting.
        t = tab();
        eraseX(t, 700);
        t.lose();
        eraseX(t, 300);
        back(t);
        final kept = [if (!notice) ...[94, 106], 294, 306, 694, 706];
        expect(t.board.strokes.single.parts, kept);
        expect(t.flushWire(), [eraseRuns(4, kept)]);
        // That later erasing left nothing of it, or was made with the Stroke
        // eraser: the whole stroke goes.
        for (final tool in [Tool.erase, Tool.strokeErase]) {
          t = tab()..lose();
          t.eraseWith(tool, 4, [
            const Offset(-10, 0),
            const Offset(1010, 0),
          ]);
          expect(t.board.strokes, isEmpty);
          back(t);
          expect(t.board.strokes, isEmpty, reason: '$tool');
          expect(t.flushWire(), [
            eraseJson([4]),
          ], reason: '$tool');
        }
      });

      test('006 $how: an own stroke saved whole, erased in part before the '
          'loss (sent) and after it: rounded to the whole stroke\'s marks; the '
          'removal sent is ${notice ? 'lost' : 'sent again with it'}; the '
          'whole stroke goes if the later erasing left nothing (S3; FR-32, '
          'FR-33)', () {
        for (final known in [false, true]) {
          _Tab tab() {
            final t = _Tab();
            lineSent(t, 3, number: 7);
            eraseX(t, 100);
            t.send();
            t.lose();
            return t;
          }

          void back(_Tab t) => take(
            t,
            t.rejoin(
              room({7: line}),
              returned: known ? record([7]) : noRecord,
              noticeAtLoss: notice,
            ),
          );

          var t = tab();
          eraseX(t, 700.5);
          back(t);
          final kept = [if (!notice) ...[94, 106], 694, 707];
          expect(shows(t.board), [
            [7, null, line, kept, null],
          ]);
          expect(t.flushWire(), [eraseRuns(7, kept)]);
          // A sliver under one stretch is left, which rounding takes.
          t = tab();
          for (final path in [
            [-10.0, 87.5],
            [112.0, 1010.0],
          ]) {
            t.eraseWith(Tool.erase, 4, [for (final x in path) Offset(x, 0)]);
          }
          expect(t.board.strokes, hasLength(1));
          back(t);
          expect(t.board.strokes, isEmpty);
          expect(t.flushWire(), [
            eraseJson([7]),
          ]);
        }
      });

      test('006 $how: S4, a cut stroke erased before the loss (sent) and '
          'after it: the first part keeps '
          '${notice ? 'only what was erased later, and goes whole if that '
                    'left nothing of it; the rest is lost with its '
                    'erasures' : 'all of it and so does the rest, each '
                    'rounded to its own marks'} (FR-32 to FR-34)', () {
        _Tab tab(List<double> sent) {
          final t = _Tab();
          lineSent(t, 3, number: 7);
          for (final x in sent) {
            eraseX(t, x);
          }
          t.send();
          t.lose();
          return t;
        }

        for (final back in [
          record([7]),
          noRecord,
        ]) {
          void rejoin(_Tab t) => take(
            t,
            t.rejoin(
              room({7: first400}),
              returned: back,
              noticeAtLoss: notice,
              cutStroke: back.first == null ? null : 7,
              cutCount: back.first == null ? null : 2,
            ),
          );

          var t = tab([200, 700]);
          eraseX(t, 100.5);
          rejoin(t);
          // 94.5 to 106.5 and 194 to 206 of 400; 694 to 706 of the rest.
          final kept = [236, 267, if (!notice) ...[485, 515]];
          expect(shows(t.board), [
            [7, null, first400, kept, null],
            if (!notice)
              [
                null,
                1,
                [400, 0, 1000, 0],
                [490, 510],
                null,
              ],
          ]);
          expect(t.flushWire(), [
            if (!notice) ...[
              startAt([400, 0]),
              ptJson(1000, 0),
              endJson,
            ],
            eraseRuns(7, kept),
          ]);
          if (!notice) {
            t.answer(9);
            expect(t.flushWire(), [
              eraseRuns(9, [490, 510]),
            ]);
          }
          expect(hasUnsent(t.o), isFalse);
          // The later erasing left nothing of the first part.
          t = tab([200]);
          t.eraseWith(Tool.erase, 4, [
            const Offset(-10, 0),
            const Offset(190, 0),
          ]);
          t.eraseWith(Tool.erase, 4, [
            const Offset(210, 0),
            const Offset(410, 0),
          ]);
          rejoin(t);
          expect(t.board.strokes.map((s) => s.number), [if (!notice) null]);
          expect(t.flushWire().last, eraseJson([7]));
        }
        // Nothing erased after the removal that was sent: with the notice the
        // first part shows whole again.
        final t = tab([200]);
        take(
          t,
          t.rejoin(
            room({7: first400}),
            returned: record([7]),
            noticeAtLoss: notice,
            cutStroke: 7,
            cutCount: 2,
          ),
        );
        expect(t.board.strokes.first.parts, notice ? isEmpty : [485, 515]);
      });

      test('006 $how: S2, a cut stroke erased in part while Reconnecting: '
          'each part keeps what was erased of it, rounded to its own marks; a '
          'rest with nothing left is never sent, a first part with nothing '
          'left is removed whole (FR-32, FR-33; 005 FR-18)', () {
        for (final known in [false, true]) {
          _Tab tab(List<List<double>> paths) {
            final t = _Tab();
            lineSent(t, 2, number: known ? 7 : null);
            t.lose();
            for (final p in paths) {
              t.eraseWith(Tool.erase, 4, [for (final x in p) Offset(x, 0)]);
            }
            take(
              t,
              t.rejoin(
                room({7: first400}),
                returned: record([7]),
                noticeAtLoss: notice,
                cutStroke: 7,
                cutCount: 2,
              ),
            );
            return t;
          }

          var t = tab([
            [100.5],
            [700],
          ]);
          expect(shows(t.board), [
            [
              7,
              null,
              first400,
              [236, 267],
              null,
            ],
            [
              null,
              1,
              [400, 0, 1000, 0],
              [490, 510],
              null,
            ],
          ]);
          expect(t.flushWire(), [
            startAt([400, 0]),
            ptJson(1000, 0),
            endJson,
            eraseRuns(7, [236, 267]),
          ]);
          t.answer(9);
          expect(t.flushWire(), [
            eraseRuns(9, [490, 510]),
          ]);
          t = tab([
            [399, 1010],
          ]);
          expect(ids(t.board), [(7, null)]);
          expect(t.flushWire(), [
            eraseRuns(7, [982, 1000]),
          ]);
          t = tab([
            [-10, 395],
          ]);
          expect(ids(t.board), [(null, 1)]);
          expect(t.flushWire().last, eraseJson([7]));
        }
      });

      test('006 $how: S1${notice ? '' : ' and S5'}, sent whole: what the '
          'board shows erased goes as a new removal once the start is '
          'accepted, rounded to the whole stroke\'s marks; erased completely, '
          'neither is ever sent (FR-33)', () {
        for (final sends in [0, 1, 2, if (!notice) 3]) {
          for (final known in [false, if (sends > 0) true]) {
            for (final back in [
              record([if (sends > 0) -1]),
              noRecord,
            ]) {
              final why = 'sends $sends, known $known, record ${back.first}';
              _Tab tab() {
                final t = _Tab();
                lineSent(t, sends, number: known ? 7 : null);
                if (sends == 3) {
                  eraseX(t, 100);
                  if (known) t.send(); // its removal in flight
                }
                t.lose();
                return t;
              }

              void rejoin(_Tab t) => take(
                t,
                t.rejoin(room({}), returned: back, noticeAtLoss: notice),
              );

              var t = tab();
              eraseX(t, 700.5);
              rejoin(t);
              final parts = [if (sends == 3) ...[94, 106], 694, 707];
              expect(shows(t.board), [
                [null, 0, line, parts, null],
              ], reason: why);
              expect(t.flushWire(), lineWire, reason: why);
              expect(hasUnsent(t.o), isTrue, reason: why);
              t.answer(9);
              expect(t.flushWire(), [eraseRuns(9, parts)], reason: why);
              t = tab();
              t.eraseWith(Tool.erase, 4, [
                const Offset(-10, 0),
                const Offset(1010, 0),
              ]);
              expect(t.board.strokes, isEmpty, reason: why);
              rejoin(t);
              expect(hasUnsent(t.o), isFalse, reason: why);
              expect(t.board.strokes, isEmpty, reason: why);
              if (sends < 2) continue;
              // All but a sliver, in doubt: rounding takes it.
              t = tab();
              t.eraseWith(Tool.erase, 4, [
                const Offset(6.5, 0),
                const Offset(1010, 0),
              ]);
              expect(t.board.strokes, hasLength(1), reason: why);
              rejoin(t);
              expect(hasUnsent(t.o), isFalse, reason: why);
              expect(t.board.strokes, isEmpty, reason: why);
            }
          }
        }
      });

      test('006 $how: the strokes sent whole keep their places among the '
          'removals that stay: a stroke waits for one made before it, never '
          'for the new removals, which go in the order of each stroke\'s '
          'first erasure (FR-33; 003 FR-30, 005 FR-17)', () {
        final t = _Tab();
        t.board = room({
          4: [4, 4],
          5: [5, 5],
        });
        lineSent(t, 2, number: 7); // local 0: its end waits
        t.erase((s) => s.number == 4); // waiting: seq 0
        t.drawLine([const Offset(0, 100), const Offset(1000, 100)]); // 1
        t.lose();
        eraseX(t, 500, 100); // of local 1, first
        eraseX(t, 500); // of local 0
        t.erase((s) => s.number == 5);
        t.drawLine([const Offset(0, 200), const Offset(1000, 200)]); // 2
        final r = t.rejoin(
          room({
            4: [4, 4],
            5: [5, 5],
          }),
          returned: record([-1]),
          noticeAtLoss: notice,
        );
        expect(locals(r.outbox.queue), [
          0, 0, 0, 0, null, 1, 1, 1, null, 2, 2, 2, //
        ]);
        expect(r.outbox.held.map((h) => h.local), [1, 0]);
        take(t, r);
        final sent = t.flushWire(); // no answer: nothing is left waiting
        expect(sent.where((m) => m == endJson), hasLength(3));
        final erased4 = sent.indexWhere((m) => m.contains('"erase"'));
        final erased5 = sent.lastIndexWhere((m) => m.contains('"erase"'));
        expect(sent.indexOf(startAt([0, 100])), greaterThan(erased4));
        expect(sent.indexOf(startAt([0, 200])), greaterThan(erased5));
        for (final n in [20, 21, 22]) {
          t.answer(n);
        }
        expect(t.flushWire(), [
          partsJson(
            [20, 21],
            [
              encodeRuns([494, 506]),
              encodeRuns([494, 506]),
            ],
          ),
        ]);
      });

      // Q36: an answer in a readmission cut short; the notice at the first
      // loss decides.

      test('006 $how at the first loss, then an answer for a later start and '
          'a second loss: the earlier stroke goes by the first loss (S3, S5) '
          '(FR-22, FR-23; Q36)', () {
        for (final (back, there, again) in [
          (record([7, -1]), true, false),
          (record([7, -1]), false, false), // erased since
          (record([-1, -1]), false, !notice),
          (noRecord, true, false),
          (noRecord, false, !notice), // never saved, or its record dropped
        ]) {
          final why = 'record ${back.first} ${back.saved}, there $there';
          final t = answeredAfterLoss()..lose();
          take(
            t,
            t.rejoin(
              room({
                if (there) 7: [0, 0, 1, 1],
              }),
              returned: back,
              noticeAtLoss: notice,
            ),
          );
          expect(ids(t.board), [
            if (there) (7, null),
            if (again) (null, 0),
            (null, 1), // B, still being drawn: S1
          ], reason: why);
          expect(t.flushWire(), [
            if (again) ...[startJson, ptJson(1, 1), endJson],
            startAt([10, 10]),
          ], reason: why);
        }
      });

      test('006 $how at the first loss, then an answer and a second loss: a '
          'removal sent before the answered start is R1, R3 or R4 '
          '(FR-32; Q36)', () {
        for (final back in [
          record([-1]),
          noRecord,
        ]) {
          for (final (incoming, shown) in [
            (room({}), <int>[]), // R1
            (
              roomCut(
                {4: line},
                {
                  4: [94, 106],
                },
              ),
              [94, 106],
            ), // R3
            (room({4: line}), <int>[]), // R4
          ]) {
            final t = _Tab();
            t.board = room({4: line});
            eraseX(t, 100);
            t.send();
            t.draw([10], release: false);
            t.send();
            t.lose();
            t.answer(8);
            t.lose();
            take(
              t,
              t.rejoin(incoming, returned: back, noticeAtLoss: notice),
            );
            final r4 = incoming.strokes.isNotEmpty && shown.isEmpty;
            expect(t.flushWire(), [
              if (r4 && !notice) eraseRuns(4, [94, 106]),
              startAt([10, 10]),
            ]);
            if (incoming.strokes.isNotEmpty) {
              expect(
                t.board.strokes.first.parts,
                r4 && !notice ? [94, 106] : shown,
              );
            }
          }
        }
      });

      test('006 $how at the first loss, then a second one: the answered '
          'stroke itself goes by the ordinary rows, sent whole with one start '
          '(S1 to S5; FR-23; Q36)', () {
        // Only its start sent, its press still held: S1, then S2.
        for (final back in [
          record([-1]),
          noRecord,
        ]) {
          final t = onlyStart()..lose();
          take(
            t,
            t.rejoin(room({}), returned: back, noticeAtLoss: notice),
          );
          t.move(11);
          t.release();
          expect(t.flushWire(), [
            startAt([10, 10]),
            ptJson(11, 11),
            endJson,
          ]);
        }
        for (final back in [
          record([8]),
          noRecord,
        ]) {
          final t = onlyStart()..lose();
          take(
            t,
            t.rejoin(
              room({
                8: [10, 10],
              }),
              returned: back,
              noticeAtLoss: notice,
              cutStroke: back.first == null ? null : 8,
              cutCount: back.first == null ? null : 1,
            ),
          );
          expect(t.flushWire(), isEmpty);
          t.move(11);
          expect(t.flushWire(), [
            startAt([10, 10]),
            ptJson(11, 11),
          ]);
        }
        // Its end sent too: saved whole (S3), cut (S4), not saved (S5).
        for (final (points, back) in [
          (4, record([7])),
          (4, noRecord),
          (1, record([7])),
          (1, noRecord),
          (0, record([-1])),
          (0, noRecord),
        ]) {
          final why = '$points saved, record ${back.first}';
          final t = lostStroke(3);
          t.answer(7);
          t.lose();
          take(
            t,
            t.rejoin(
              room({if (points > 0) 7: upTo(points)}),
              returned: back,
              noticeAtLoss: notice,
              cutStroke: points == 1 && back.first != null ? 7 : null,
              cutCount: points == 1 && back.first != null ? 1 : null,
            ),
          );
          expect(
            t.flushWire(),
            points == 4 || notice ? isEmpty : wholeWire,
            reason: why,
          );
        }
      });
    }

    test('006 brought back: a second loss changes no outcome, the notice at '
        'the first loss only and at the second only (FR-23; Definitions: '
        'last full connection)', () {
      for (final atFirst in [true, false]) {
        final t = lostStroke(3);
        t.draw([20]); // while Reconnecting
        final sent = t.o.sent;
        t.lose(); // with the notice at this one only if not at the first
        expect(t.o.sent, sent);
        take(
          t,
          t.rejoin(
            room({}),
            returned: record([-1]),
            noticeAtLoss: atFirst,
          ),
        );
        expect(t.flushWire(), [
          if (!atFirst) ...wholeWire,
          startAt([20, 20]),
          endJson,
        ]);
      }
    });

    // Gap 1: when seen moves.

    test('006 brought back: seen becomes first + saved.length, with the '
        'record ahead of the tab, level with it and first above its old seen; '
        'with no record it stays; starts begins again at it (FR-22, '
        'FR-31)', () {
      _Tab tab() => threeStarts()..lose(); // seen 2, one more unanswered
      for (final (back, seen) in [
        (record([7, -1, 9]), 3), // ahead
        (record([-1, 9], 1), 3),
        (record([7, -1]), 2), // level
        (record([], 2), 2),
        (record([], 6), 6), // a record, though none of its answers is left
        (record([40, 41], 6), 8), // first above it
        (noRecord, 2),
        (const BroughtBack(saved: [7, 8, 9]), 2), // told by first alone
      ]) {
        final t = tab();
        final o = t.rejoin(room({}), returned: back).outbox;
        expect(o.seen, seen, reason: '${back.first} ${back.saved}');
        expect(o.starts.first, seen);
        expect(o.starts.locals, isEmpty);
        expect(o.awaiting, isEmpty);
      }
    });

    test('006 brought back with the record ahead, then a new stroke, a short '
        'loss and the replay from the new seen: the stroke gets its own '
        'identity, not an older one\'s (P3; FR-22, FR-31)', () {
      final t = _Tab();
      t.draw([0]);
      t.draw([10]);
      t.sendAll();
      t.lose();
      expect(t.o.seen, 0);
      final saved = room({
        7: [0, 0],
        8: [10, 10],
      });
      take(t, t.rejoin(saved, returned: record([7, 8])));
      expect(hasUnsent(t.o), isFalse);
      t.draw([20]);
      t.sendAll(); // start number 2: the server's answers are 7, 8, 9
      t.lose();
      [7, 8, 9].skip(t.o.seen).forEach(t.answer);
      expect(t.board.strokes.last.number, 9);
      expect(t.board.strokes.last.points, [20, 20]);
      take(
        t,
        t.rejoin(
          room({
            7: [0, 0],
            8: [10, 10],
            9: [20, 20],
          }),
        ),
      );
      expect(ids(t.board), [(7, null), (8, null), (9, null)]);
      expect(hasUnsent(t.o), isFalse);
    });

    test('006 brought back: a start numbered below first counts as saved: it '
        'is not sent again (FR-22)', () {
      var t = lostStroke(3);
      take(t, t.rejoin(room({}), returned: record([9], 1)));
      expect(t.board.strokes, isEmpty);
      expect(t.flushWire(), isEmpty);
      expect(t.o.seen, 2);
      // So does one answered in a readmission cut short, its answer no longer
      // in the record, its stroke erased since.
      t = lostStroke(3);
      t.answer(7);
      t.lose();
      take(t, t.rejoin(room({}), returned: record([9], 1)));
      expect(t.board.strokes, isEmpty);
      expect(t.flushWire(), isEmpty);
    });
  });
}

/// A tab's board and outbox driven as RoomClient drives them (004 plan:
/// RoomClient), for the readmit cases: strokes along the diagonal (x, x),
/// one send per call 50 ms apart.
class _Tab {
  Board board = withSelection(admittedBoard(3), color: 3, width: 4);
  StrokeOutbox o = emptyOutbox;
  int now = 0;

  void _step(StrokeStep Function(Board) f) {
    final before = board.drawing;
    final r = f(board);
    board = r.board;
    o = queueStroke(o, r.send, before ?? r.board.drawing);
  }

  /// A stroke through (x, x) for each x, 16 ms apart, released unless
  /// [release] is false.
  void draw(List<double> xs, {bool release = true}) {
    _step((b) => pressStroke(b, Offset(xs.first, xs.first), now));
    for (final x in xs.skip(1)) {
      move(x);
    }
    if (release) this.release();
  }

  void release() => _step((b) => releaseStroke(b, null, now));

  void move(double x) {
    now += 16;
    _step((b) => moveStroke(b, Offset(x, x), now));
  }

  void erase(bool Function(Stroke) pick) {
    final gone = [
      for (final s in board.strokes)
        if (s.done && pick(s)) s,
    ];
    board = (
      strokes: [
        for (final s in board.strokes)
          if (!gone.contains(s)) s,
      ],
      drawing: board.drawing,
      lastPointMs: board.lastPointMs,
      nextLocal: board.nextLocal,
      color: board.color,
      width: board.width,
      notice: board.notice,
      tool: board.tool,
      eraser: board.eraser,
      erase: board.erase,
      unstarted: board.unstarted,
      unsure: board.unsure,
    );
    o = queueRemovals(o, gone);
  }

  /// One send, which must happen.
  void send() {
    now += strokeSpacingMs;
    final r = nextStrokeSend(o, now);
    expect(r.send, isNotNull, reason: 'a send at $now');
    o = r.outbox;
  }

  void sendAll() {
    while (true) {
      now += strokeSpacingMs;
      final r = nextStrokeSend(o, now);
      if (r.send == null) return;
      o = r.outbox;
    }
  }

  /// The next answer, live or replayed.
  void answer(int? number) {
    final r = takeAnswer(o, number);
    o = r.outbox;
    if (r.local != null) board = answerStroke(board, r.local!, number);
  }

  /// The connection is lost, as RoomClient handles it (005 plan Algorithm:
  /// RoomClient): the strokes the server may have cut are marked first.
  void lose() {
    board = withUnsure(board, {...board.unsure, ...unsureStrokes(board, o)});
    o = lostConnection(o);
  }

  /// A stroke through [ps], 16 ms apart, released unless [release] is false.
  void drawLine(List<Offset> ps, {bool release = true}) {
    _step((b) => pressStroke(b, ps.first, now));
    for (final p in ps.skip(1)) {
      now += 16;
      _step((b) => moveStroke(b, p, now));
    }
    if (release) this.release();
  }

  /// One erase with [tool] and hit distance [hit] along [path] (a press,
  /// moves, a release) by the board's erase step, each step's removals and
  /// cuts queued as RoomClient queues them (005 FR-1, FR-28).
  void eraseWith(Tool tool, double hit, List<Offset> path) {
    void take(BoardStep r) {
      board = r.board;
      o = queueRemovals(o, r.removed, r.cut);
    }

    board = withEraser(
      board.tool == tool ? board : selectTool(board, tool),
      hit: hit,
    );
    take(pressBoard(board, path.first, now));
    for (final p in path.skip(1)) {
      take(moveBoard(board, p, now));
    }
    take(releaseBoard(board, null, now));
  }

  /// Every send until none is due, as wire strings.
  List<String> flushWire() {
    final out = <String>[];
    while (true) {
      now += strokeSpacingMs;
      final r = nextStrokeSend(o, now);
      o = r.outbox;
      if (r.send == null) return out;
      out.add(encode(r.send!));
    }
  }

  ({Board board, StrokeOutbox outbox}) rejoin(
    Board incoming, {
    bool sameLife = true,
    Returned? returned,
    bool noticeAtLoss = false,
    int? cutStroke,
    int? cutCount,
  }) => readmit(
    board,
    incoming,
    o,
    returned:
        returned ?? (sameLife ? const StayedAlive() : const LifeEnded()),
    noticeAtLoss: noticeAtLoss,
    cutStroke: cutStroke,
    cutCount: cutCount,
  );
}

/// A removal in the random test: [number] its identity (an own stroke's once
/// accepted), [local] an own stroke's.
class _Rem {
  _Rem(this.local, this.number);
  final int? local;
  int? number;
  int? availableAt, sentAt, droppedAt;

  /// What it erases (spec 005): null the whole stroke, else the union of
  /// the runs cut while unsent.
  List<int>? runs;
}
