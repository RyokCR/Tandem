import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/protocol.g.dart';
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
    held: const [],
    startSentMs: const {},
    nextSeq: 0,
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
Change answer(int local, int? number) =>
    (o) => answerStart(o, local, number);

/// A finished stroke on the board: another's (numbered) or the tab's own
/// ([local]; [number] once accepted).
Stroke other(int number) => (
  number: number,
  local: null,
  color: 3,
  width: 4,
  points: const [0, 0],
  done: true,
);
Stroke own(int local, [int? number]) => (
  number: number,
  local: local,
  color: 3,
  width: 4,
  points: const [0, 0],
  done: true,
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
String eraseJson(List<int> ns) =>
    '{"strokes":[${ns.join(',')}],"type":"erase"}';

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
      'when it started (FR-13, FR-30)', () {
    final r = drive([
      (0, queue([start(0, 0), end], 0)),
      (60, remove([own(0)])),
      (100, queue([start(1, 1), end], 1)),
      (150, remove([own(1)])),
      (200, queue([start(2, 2), end], 2)),
      (1000, answer(0, 7)),
      (1300, answer(1, 8)),
    ]);
    expect(r.expiredAt, isNull);
    expect(
      [for (final (t, m) in r.sent) (t, '${m.strokes ?? m.points}')],
      [
        (0, '[0.0, 0.0]'),
        (50, 'null'),
        (1000, '[7]'),
        (1050, '[1.0, 1.0]'),
        (1100, 'null'),
        (1300, '[8]'),
        (1350, '[2.0, 2.0]'),
        (1400, 'null'),
      ],
    );
  });

  test('expiry: exactly 5000 ms after the held stroke\'s start was sent (not '
      '4999), never while that start is unsent, with a wake at the deadline '
      '(FR-32)', () {
    // Queued and erased before anything was sent: no expiry however late.
    var o = queueRemovals(
      queueStroke(queueStroke(emptyOutbox, [start(0, 0)], 0), [end], null),
      [own(0)],
    );
    var r = nextStrokeSend(o, 1000000);
    expect(r.expired, isFalse);
    expect(r.send!.type, MessageType.START);
    expect(r.wakeAtMs, 1000050);
    r = nextStrokeSend(r.outbox, 1000050);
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
    expect(nextStrokeSend(answerStart(o, 0, 7), 1005000).expired, isFalse);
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
      'own removals after their end and acceptance, dropped on refusal; stroke '
      'messages all out once in order; no stroke send ahead of a removal '
      'pending when it started, its start within 50 ms of the later of their '
      'sending or dropping and the previous send (FR-12, FR-13, FR-30)', () {
    final random = Random(3);
    var heldAccepted = 0, heldDropped = 0, blockedStarts = 0, erases = 0;
    for (var round = 0; round < 300; round++) {
      var o = emptyOutbox;
      int? wake;
      final sent = <(int, Message)>[];
      final queuedStroke = <Message>[];
      final rems = <_Rem>[];
      final sendable = <_Rem>[]; // in the order they became sendable
      final heldBy = <int, _Rem>{};
      final blockers = <int, List<_Rem>>{};
      final queuedAt = <int, int>{}, endAt = <int, int>{};
      final numberOf = <int, int>{};
      final refused = <int>{}, erased = <int>{}, done = <int>[];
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
          }
        }
        final w = r.wakeAtMs;
        if (w != null) expect(w, greaterThan(now));
        wake = w;
      }

      void onAnswer(int t, int l, int? n) {
        if (n == null) {
          refused.add(l);
        } else {
          numberOf[l] = n;
        }
        o = answerStart(o, l, n);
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
          if (s.local != null && s.number == null) {
            heldBy[s.local!] = x;
          } else {
            x.availableAt = t;
            sendable.add(x);
          }
        }
        o = queueRemovals(o, ss.toList());
      }

      void draw(List<Message> ms, [int? l]) {
        queuedStroke.addAll(ms);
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
            script.add((t, () => draw([p])));
          }
          t += random.nextInt(60);
          script.add((
            t,
            () {
              draw([end]);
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
      expect(o.startSentMs, isEmpty);
      expect(
        rems.every((x) => (x.sentAt == null) != (x.droppedAt == null)),
        isTrue,
      );
      expect(
        tokens(sent.map((s) => s.$2).where((m) => m.type != MessageType.ERASE)),
        tokens(queuedStroke),
      );
    }
    // ignore: avoid_print
    print(
      'held accepted $heldAccepted, dropped $heldDropped, blocked starts '
      '$blockedStarts, erase sends $erases',
    );
    expect(heldAccepted, greaterThan(50));
    expect(heldDropped, greaterThan(10));
    expect(blockedStarts, greaterThan(50));
  });
}

/// A removal in the random test: [number] its identity (an own stroke's once
/// accepted), [local] an own stroke's.
class _Rem {
  _Rem(this.local, this.number);
  final int? local;
  int? number;
  int? availableAt, sentAt, droppedAt;
}
