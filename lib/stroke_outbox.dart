import 'protocol.g.dart';
import 'strokes.dart';

/// A queued send: a `start`/`points`/`end` ([seq]: removals with a smaller
/// seq go first, 003 FR-30; [local]: its own stroke) or an `erase` naming
/// one stroke ([seq]: the removal's own number; [local] null). 003 plan D5,
/// 004 D6.
typedef OutboxItem = ({Message message, int seq, int? local});

/// [queue]: the tab's stroke and erase sends not yet sent, oldest first;
/// [inFlight]: items sent on the current connection, unmerged, oldest first
/// (004 D6); [held]: removals of own unanswered strokes (003 FR-13);
/// [awaiting]: locals of starts sent and not yet answered, in send order,
/// kept across losses; [startSentMs]: when each own unanswered start was
/// sent on the current connection, by local (003 FR-32); [nextSeq]: the next
/// removal's number; [seen]: answers taken since page load; [lastSentMs]:
/// when the last stroke send went out.
typedef StrokeOutbox = ({
  List<OutboxItem> queue,
  List<OutboxItem> inFlight,
  List<({int local, int seq})> held,
  List<int> awaiting,
  Map<int, int> startSentMs,
  int nextSeq,
  int seen,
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
  inFlight: [],
  held: [],
  awaiting: [],
  startSentMs: {},
  nextSeq: 0,
  seen: 0,
  lastSentMs: null,
);
const strokeSpacingMs = 50; // FR-15: at most 20 sends per second
const maxPointsPerSend = 10; // FR-15
const maxErasePerSend = 10; // 003 FR-12
const answerTimeoutMs = 5000; // 003 FR-32

StrokeOutbox _with(
  StrokeOutbox o, {
  List<OutboxItem>? queue,
  List<OutboxItem>? inFlight,
  List<({int local, int seq})>? held,
  List<int>? awaiting,
  Map<int, int>? startSentMs,
  int? nextSeq,
  int? seen,
  int? lastSentMs,
}) => (
  queue: queue ?? o.queue,
  inFlight: inFlight ?? o.inFlight,
  held: held ?? o.held,
  awaiting: awaiting ?? o.awaiting,
  startSentMs: startSentMs ?? o.startSentMs,
  nextSeq: nextSeq ?? o.nextSeq,
  seen: seen ?? o.seen,
  lastSentMs: lastSentMs ?? o.lastSentMs,
);

/// Appends the messages of own stroke [local] (or of none, null), waiting
/// for every removal made so far (003 FR-30); every item carries [local]
/// (004 D6).
StrokeOutbox queueStroke(StrokeOutbox o, List<Message> send, int? local) =>
    send.isEmpty
    ? o
    : _with(
        o,
        queue: [
          ...o.queue,
          for (final m in send) (message: m, seq: o.nextSeq, local: local),
        ],
      );

/// Each removal gets the next seq: an own unanswered stroke's is held until
/// [takeAnswer] (003 FR-13, 004 FR-23), any other waits as an `erase` item
/// (FR-12). An own unanswered stroke whose start is still queued and not
/// awaiting an answer has had none of its changes sent: its items leave the
/// queue and its removal is dropped (004 FR-24, Q26, Q32).
StrokeOutbox queueRemovals(StrokeOutbox o, List<Stroke> removed) {
  if (removed.isEmpty) return o;
  var queue = [...o.queue];
  final held = [...o.held];
  var seq = o.nextSeq;
  for (final s in removed) {
    final local = s.local;
    if (local != null && s.number == null) {
      final unsent =
          !o.awaiting.contains(local) &&
          queue.any(
            (i) => i.local == local && i.message.type == MessageType.START,
          );
      if (unsent) {
        queue = [
          for (final i in queue)
            if (i.local != local) i,
        ];
      } else {
        held.add((local: local, seq: seq++));
      }
    } else {
      queue.add((message: _erase(s.number!), seq: seq++, local: null));
    }
  }
  return _with(o, queue: queue, held: held, nextSeq: seq);
}

/// The next `accepted` ([number]) or `refused` (null), live or replayed, is
/// for the oldest start awaiting one: [local] is that stroke (null if none
/// awaits, a stray answer, ignored). Counts [StrokeOutbox.seen], forgets the
/// start's send time, appends its held removal with its own seq (accepted)
/// or drops it (refused), and drops from [StrokeOutbox.inFlight] every item
/// up to and including that start (the server handles a connection's
/// messages in order). 003 FR-13; 004 FR-13, FR-23, D6.
({StrokeOutbox outbox, int? local}) takeAnswer(StrokeOutbox o, int? number) {
  if (o.awaiting.isEmpty) return (outbox: o, local: null);
  final local = o.awaiting.first;
  final h = o.held.where((h) => h.local == local).firstOrNull;
  final at = o.inFlight.indexWhere(
    (i) => i.local == local && i.message.type == MessageType.START,
  );
  return (
    outbox: _with(
      o,
      awaiting: o.awaiting.sublist(1),
      seen: o.seen + 1,
      startSentMs: {...o.startSentMs}..remove(local),
      held: h == null ? null : ([...o.held]..remove(h)),
      queue: h == null || number == null
          ? null
          : [...o.queue, (message: _erase(number), seq: h.seq, local: null)],
      inFlight: at < 0 ? null : o.inFlight.sublist(at + 1),
    ),
    local: local,
  );
}

/// The connection is lost (004 FR-13, FR-23): what was sent on it goes back
/// in front of the queue in send order, with its seqs; 003 FR-32's clocks
/// stop; the next send may go at once. [StrokeOutbox.awaiting] and
/// [StrokeOutbox.held] are kept.
StrokeOutbox lostConnection(StrokeOutbox o) => (
  queue: [...o.inFlight, ...o.queue],
  inFlight: const [],
  held: o.held,
  awaiting: o.awaiting,
  startSentMs: const {},
  nextSeq: o.nextSeq,
  seen: o.seen,
  lastSentMs: null,
);

/// Unsent changes: queued or held; in-flight ones don't count (004 FR-20,
/// Q29, Q31).
bool hasUnsent(StrokeOutbox o) => o.queue.isNotEmpty || o.held.isNotEmpty;

Message _erase(int number) =>
    Message(type: MessageType.ERASE, strokes: [number]);

/// The next send (003 plan: Algorithm, outbox; 002 FR-15, FR-16; 003 FR-12,
/// FR-13, FR-30, FR-32): [OutboxStep.expired] once a held removal's stroke
/// start has gone 5 s unanswered; else the first sendable item (an `erase`,
/// or a stroke message no pending removal with a smaller seq holds back)
/// with the following sendable items of its kind merged (≤ 10 removals or
/// ≤ 10 points), at least 50 ms after the last send. The items taken move to
/// [StrokeOutbox.inFlight] unmerged, and a sent own `start` joins
/// [StrokeOutbox.awaiting] (004 D6). Wakes at the next spacing or at the
/// expiry deadline. [nowMs] is a monotonic millisecond clock.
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
  final ownStart = type == MessageType.START && local != null;
  return (
    outbox: _with(
      o,
      queue: rest,
      inFlight: [
        ...o.inFlight,
        for (final i in taken) q[i],
      ],
      awaiting: ownStart ? [...o.awaiting, local] : null,
      lastSentMs: nowMs,
      startSentMs: ownStart ? {...o.startSentMs, local: nowMs} : null,
    ),
    send: send,
    wakeAtMs: soonest(rest.isEmpty ? null : nowMs + strokeSpacingMs),
    expired: false,
  );
}
