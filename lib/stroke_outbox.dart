import 'protocol.g.dart';
import 'strokes.dart';

/// A queued send: a `start`/`points`/`end` ([seq]: removals with a smaller
/// seq go first, 003 FR-30; [local] on an own `start`) or an `erase` naming
/// one stroke ([seq]: the removal's own number). 003 plan D5.
typedef OutboxItem = ({Message message, int seq, int? local});

/// [queue]: the tab's stroke and erase sends not yet sent, oldest first;
/// [held]: removals of own unanswered strokes (003 FR-13); [startSentMs]:
/// when each own unanswered start was sent, by local (003 FR-32);
/// [nextSeq]: the next removal's number; [lastSentMs]: when the last stroke
/// send went out.
typedef StrokeOutbox = ({
  List<OutboxItem> queue,
  List<({int local, int seq})> held,
  Map<int, int> startSentMs,
  int nextSeq,
  int? lastSentMs,
});

/// [send]: send this now, if not null; [wakeAtMs]: call [nextStrokeSend]
/// again at this time, if not null; [expired]: 003 FR-32's 5 s passed, end
/// the connection.
typedef OutboxStep = ({
  StrokeOutbox outbox,
  Message? send,
  int? wakeAtMs,
  bool expired,
});

const StrokeOutbox emptyOutbox = (
  queue: [],
  held: [],
  startSentMs: {},
  nextSeq: 0,
  lastSentMs: null,
);
const strokeSpacingMs = 50; // FR-15: at most 20 sends per second
const maxPointsPerSend = 10; // FR-15
const maxErasePerSend = 10; // 003 FR-12
const answerTimeoutMs = 5000; // 003 FR-32

StrokeOutbox _with(
  StrokeOutbox o, {
  List<OutboxItem>? queue,
  List<({int local, int seq})>? held,
  Map<int, int>? startSentMs,
  int? nextSeq,
  int? lastSentMs,
}) => (
  queue: queue ?? o.queue,
  held: held ?? o.held,
  startSentMs: startSentMs ?? o.startSentMs,
  nextSeq: nextSeq ?? o.nextSeq,
  lastSentMs: lastSentMs ?? o.lastSentMs,
);

/// Appends stroke messages waiting for every removal made so far (003 FR-30);
/// [local] marks the own stroke a `start` among them begins.
StrokeOutbox queueStroke(StrokeOutbox o, List<Message> send, int? local) =>
    send.isEmpty
    ? o
    : _with(
        o,
        queue: [
          ...o.queue,
          for (final m in send)
            (
              message: m,
              seq: o.nextSeq,
              local: m.type == MessageType.START ? local : null,
            ),
        ],
      );

/// Each removal gets the next seq: an own unanswered stroke's is held until
/// [answerStart] (003 FR-13), any other waits as an `erase` item (FR-12).
StrokeOutbox queueRemovals(StrokeOutbox o, List<Stroke> removed) {
  if (removed.isEmpty) return o;
  final queue = [...o.queue];
  final held = [...o.held];
  var seq = o.nextSeq;
  for (final s in removed) {
    if (s.local != null && s.number == null) {
      held.add((local: s.local!, seq: seq++));
    } else {
      queue.add((message: _erase(s.number!), seq: seq++, local: null));
    }
  }
  return _with(o, queue: queue, held: held, nextSeq: seq);
}

/// `accepted` ([number]) or `refused` (null) for own stroke [local]: forgets
/// its send time; its held removal, if any, is appended with its own seq
/// (accepted) or dropped (refused). 003 FR-13.
StrokeOutbox answerStart(StrokeOutbox o, int local, int? number) {
  final h = o.held.where((h) => h.local == local).firstOrNull;
  return _with(
    o,
    startSentMs: {...o.startSentMs}..remove(local),
    held: h == null ? null : ([...o.held]..remove(h)),
    queue: h == null || number == null
        ? null
        : [...o.queue, (message: _erase(number), seq: h.seq, local: null)],
  );
}

Message _erase(int number) =>
    Message(type: MessageType.ERASE, strokes: [number]);

/// The next send (003 plan: Algorithm, outbox; 002 FR-15, FR-16; 003 FR-12,
/// FR-13, FR-30, FR-32): [OutboxStep.expired] once a held removal's stroke
/// start has gone 5 s unanswered; else the first sendable item (an `erase`,
/// or a stroke message no pending removal with a smaller seq holds back)
/// with the following sendable items of its kind merged (≤ 10 removals or
/// ≤ 10 points), at least 50 ms after the last send. Wakes at the next
/// spacing or at the expiry deadline. [nowMs] is a monotonic millisecond
/// clock.
OutboxStep nextStrokeSend(StrokeOutbox o, int nowMs) {
  int? deadline;
  for (final h in o.held) {
    final sent = o.startSentMs[h.local];
    if (sent == null) continue;
    final d = sent + answerTimeoutMs;
    if (nowMs >= d) {
      return (outbox: o, send: null, wakeAtMs: null, expired: true);
    }
    if (deadline == null || d < deadline) deadline = d;
  }
  int? soonest(int? a) =>
      a == null || (deadline != null && deadline < a) ? deadline : a;
  OutboxStep wait(int? at) =>
      (outbox: o, send: null, wakeAtMs: at, expired: false);

  final q = o.queue;
  final pending = [
    for (final h in o.held) h.seq,
    for (final i in q)
      if (i.message.type == MessageType.ERASE) i.seq,
  ];
  bool sendable(OutboxItem i) =>
      i.message.type == MessageType.ERASE || pending.every((s) => s >= i.seq);
  final first = q.indexWhere(sendable);
  if (first < 0) return wait(deadline);
  final last = o.lastSentMs;
  if (last != null && nowMs - last < strokeSpacingMs) {
    return wait(soonest(last + strokeSpacingMs));
  }

  final head = q[first];
  final type = head.message.type;
  final taken = {first};
  var send = head.message;
  if (type == MessageType.POINTS || type == MessageType.ERASE) {
    final erase = type == MessageType.ERASE;
    final merged = [...?(erase ? send.strokes : send.points)];
    final cap = erase ? maxErasePerSend : 2 * maxPointsPerSend;
    for (var i = first + 1; i < q.length; i++) {
      if (!sendable(q[i])) continue;
      if (q[i].message.type != type) break;
      final more = erase ? q[i].message.strokes! : q[i].message.points!;
      if (merged.length + more.length > cap) break;
      merged.addAll(more);
      taken.add(i);
    }
    send = erase
        ? Message(type: type, strokes: [for (final n in merged) n as int])
        : Message(type: type, points: [for (final p in merged) p as double]);
  }
  final rest = [
    for (var i = 0; i < q.length; i++)
      if (!taken.contains(i)) q[i],
  ];
  final local = head.local;
  return (
    outbox: _with(
      o,
      queue: rest,
      lastSentMs: nowMs,
      startSentMs: type == MessageType.START && local != null
          ? {...o.startSentMs, local: nowMs}
          : null,
    ),
    send: send,
    wakeAtMs: soonest(rest.isEmpty ? null : nowMs + strokeSpacingMs),
    expired: false,
  );
}
