import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/protocol.g.dart';
import 'package:tandem/stroke_outbox.dart';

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

StrokeOutbox queued(List<Message> q, [int? lastSentMs]) =>
    (queue: q, lastSentMs: lastSentMs);

/// Drives [nextStrokeSend] like RoomClient's pump: each batch is queued at its
/// time and pumped, with a pump at every wakeAtMs before the next batch.
/// Returns the sends as (time, message).
List<(int, Message)> run(List<(int, List<Message>)> batches) {
  var o = emptyOutbox;
  int? wake;
  final sent = <(int, Message)>[];
  var steps = 0;
  final total = batches.fold(0, (n, b) => n + b.$2.length);
  void pump(int now) {
    // A wake that never sends would loop forever; fail instead of hanging.
    if (++steps > 10 * total + 10) fail('outbox never settles');
    final r = nextStrokeSend(o, now);
    o = r.outbox;
    if (r.send != null) sent.add((now, r.send!));
    wake = r.wakeAtMs;
  }

  for (final (t, ms) in batches) {
    while (wake != null && wake! < t) {
      pump(wake!);
    }
    o = (queue: [...o.queue, ...ms], lastSentMs: o.lastSentMs);
    pump(t);
  }
  while (wake != null) {
    pump(wake!);
  }
  return sent;
}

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
}
