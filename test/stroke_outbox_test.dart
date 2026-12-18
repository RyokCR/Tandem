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

  test('10 identities of 9007199254740991 encode to <= 1024 bytes (FR-12)', () {
    final big = [for (var i = 0; i < 12; i++) other(9007199254740991)];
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

  test('random drawing and erasing: sends >= 50 ms apart; erases of <= 10 '
      'strokes and <= 1024 bytes, in the order removals became sendable, each '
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
    var unsentDropped = 0, refusedCut = 0;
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

      void onErase(int t) {
        final cands = <Stroke>[
          for (final n in others) other(n),
          for (final l in done)
            if (!erased.contains(l) && !refused.contains(l))
              own(l, numberOf[l]),
        ]..shuffle(random);
        if (cands.isEmpty) return;
        final ss = cands.take(1 + random.nextInt(min(12, cands.length)));
        for (final s in ss) {
          final x = _Rem(s.local, s.number);
          rems.add(x);
          if (s.local == null) {
            others.remove(s.number);
          } else {
            erased.add(s.local!);
          }
          if (s.local != null &&
              s.number == null &&
              !startSent.contains(s.local)) {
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
        o = queueRemovals(o, ss.toList());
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
      'refused with items dropped $refusedCut',
    );
    expect(heldAccepted, greaterThan(50));
    expect(heldDropped, greaterThan(10));
    expect(blockedStarts, greaterThan(50));
    expect(unsentDropped, greaterThan(5));
    expect(refusedCut, greaterThan(5));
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

    test('lostConnection puts inFlight back in front in send order with its '
        'seqs; a held stroke still waits and later removals still pass it; '
        'the next send goes 50 ms after the last one before the loss (FR-12, '
        'FR-13; 003 FR-30, Q17)', () {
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
      expect(o.held, [(local: 0, seq: 0)]);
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
      expect([for (final i in lost.queue) i.local], [1, 1]);
      expect(encoded(lost.queue), [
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
      o = lostConnection(o);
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
      expect(encoded(o.queue), [startJson, endJson]);
      expect([for (final i in o.queue) i.local], [0, 0]);
      expect(o.held, isEmpty);
    });

    test('an own stroke whose start is awaiting is held, not dropped, even '
        'with the start back in the queue after a loss (003 FR-13, FR-23)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0);
      o = sendAt(o, 0);
      final held = queueRemovals(o, [own(0)]);
      expect(held.held, [(local: 0, seq: 0)]);
      expect(held.queue, hasLength(1));
      final lost = queueRemovals(lostConnection(o), [own(0)]);
      expect(lost.held, [(local: 0, seq: 0)]);
      expect(encoded(lost.queue), [startJson, endJson]);
    });

    test('a stroke whose start was sent and answered is not dropped as '
        'unsent, even if the board left it unnumbered (FR-24 applies only to '
        'a start still queued)', () {
      var o = queueStroke(emptyOutbox, [start(0, 0), end], 0);
      o = sendAt(o, 0);
      o = takeAnswer(o, 7).outbox; // the end still queued
      final r = queueRemovals(o, [own(0)]);
      expect(encoded(r.queue), [endJson]);
      expect(r.held, [(local: 0, seq: 0)]);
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
      );
      final again = readmit(
        r.board,
        room({
          4: [4, 4],
        }),
        o,
        sameLife: true,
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
        final r = readmit(b, room({}), t.o, sameLife: true).board;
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
      );
      expect(
        readmit(t.board, room({}), o, sameLife: false).outbox.lastSentMs,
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

  void lose() => o = lostConnection(o);

  ({Board board, StrokeOutbox outbox}) rejoin(
    Board incoming, {
    bool sameLife = true,
    int? cutStroke,
    int? cutCount,
  }) => readmit(
    board,
    incoming,
    o,
    sameLife: sameLife,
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
}
