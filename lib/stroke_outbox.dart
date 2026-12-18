import 'protocol.g.dart';
import 'stretches.dart';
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
/// when the tab's last stroke send went out, on any connection (004 FR-12).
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
/// or drops it and every queued item of that stroke, its points and end
/// (refused: dropped changes, never sent, 004 FR-12), and drops from
/// [StrokeOutbox.inFlight] every item up to and including that start (the
/// server handles a connection's messages in order) and, refused, every
/// later item of that stroke (dropped, so never unsent: 004 Definitions:
/// unsent change, FR-20). 003 FR-13; 004 FR-12, FR-13, FR-20, FR-23, D6.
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
      queue: number == null
          ? [
              for (final i in o.queue)
                if (i.local != local) i,
            ]
          : h == null
          ? null
          : [...o.queue, (message: _erase(number), seq: h.seq, local: null)],
      inFlight: number == null
          ? [
              for (final i in o.inFlight.sublist(at + 1))
                if (i.local != local) i,
            ]
          : at < 0
          ? null
          : o.inFlight.sublist(at + 1),
    ),
    local: local,
  );
}

/// The connection is lost (004 FR-13, FR-23): what was sent on it goes back
/// in front of the queue in send order, with its seqs; 003 FR-32's clocks
/// stop. [StrokeOutbox.awaiting], [StrokeOutbox.held] and
/// [StrokeOutbox.lastSentMs] are kept: the next send is still at least 50 ms
/// after the last one (FR-12).
StrokeOutbox lostConnection(StrokeOutbox o) => (
  queue: [...o.inFlight, ...o.queue],
  inFlight: const [],
  held: o.held,
  awaiting: o.awaiting,
  startSentMs: const {},
  nextSeq: o.nextSeq,
  seen: o.seen,
  lastSentMs: o.lastSentMs,
);

/// Unsent changes: queued or held; in-flight ones don't count (004 FR-20,
/// Q29, Q31).
bool hasUnsent(StrokeOutbox o) => o.queue.isNotEmpty || o.held.isNotEmpty;

/// A whole removal: spec 005 FR-22 requires `parts`, and `""` is the whole
/// stroke (non-empty, so RoomClient's encoding keeps it).
Message _erase(int number) =>
    Message(type: MessageType.ERASE, strokes: [number], parts: const ['']);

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
        ? Message(
            type: type,
            strokes: [for (final n in merged) n as int],
            parts: [
              for (final i in taken.toList()..sort()) ...?q[i].message.parts,
            ],
          )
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
      inFlight: [...o.inFlight, for (final i in taken) q[i]],
      awaiting: ownStart ? [...o.awaiting, local] : null,
      lastSentMs: nowMs,
      startSentMs: ownStart ? {...o.startSentMs, local: nowMs} : null,
    ),
    send: send,
    wakeAtMs: soonest(rest.isEmpty ? null : nowMs + strokeSpacingMs),
    expired: false,
  );
}

/// The merge at a readmission's `ready` (004 plan D7, Algorithm: readmit):
/// [visible] is the board the participant kept using, [incoming] the room's
/// board downloaded since `welcome`, [o] the outbox after the replayed
/// answers; [sameLife]: the `welcome`'s room life is the tab's; [cutStroke],
/// [cutCount]: `ready`'s stroke the server ended at its last applied point
/// and how many points it kept. FR-8, FR-12 to FR-19, FR-23, FR-24.
///
/// Same life: starts still awaiting an answer were never applied (Q32):
/// they go out again, unless their stroke was erased (its held removal and
/// every item dropped). An own numbered stroke drops its first a points (the
/// applied ones: [cutCount], else its points on [incoming], else all) and
/// its end if no point remains; remaining points become a second part whose
/// start, at point a, goes right before them (FR-14, FR-12); erased while
/// one stroke, they are dropped; a stroke in progress with no remaining point
/// continues as an unstarted second part. An own stroke no longer on
/// [visible] otherwise (refused, or numbered and erased) sends nothing more.
/// Removals of strokes gone from [incoming] were applied and are dropped; the
/// others keep their strokes hidden. The board is [incoming] plus the own
/// strokes not fully applied, in [visible]'s order.
///
/// New life: every own stroke on [visible] not fully applied (unnumbered,
/// with items queued, or in progress) is sent whole, numbers cleared; every
/// removal, held or queued, is dropped; the board is [incoming] plus those
/// strokes (FR-17 to FR-19, FR-24, Q15, Q27).
///
/// Either way [StrokeOutbox.lastSentMs] is kept: the outbox's first send goes
/// at once, or 50 ms after the tab's last one if that is later (FR-12).
({Board board, StrokeOutbox outbox}) readmit(
  Board visible,
  Board incoming,
  StrokeOutbox o, {
  required bool sameLife,
  int? cutStroke,
  int? cutCount,
}) {
  final own = [
    for (final s in visible.strokes)
      if (s.local != null) s,
  ];
  bool queued(int local) => o.queue.any((i) => i.local == local);
  if (!sameLife) {
    final whole = [
      for (final s in own)
        if (s.number == null || queued(s.local!) || visible.drawing == s.local)
          _unnumbered(s),
    ];
    return (
      board: _board(
        visible,
        strokes: [...incoming.strokes, ...whole],
        unstarted: null,
      ),
      outbox: (
        queue: [for (final s in whole) ..._whole(s, o.nextSeq)],
        inFlight: const [],
        held: const [],
        awaiting: const [],
        startSentMs: const {},
        nextSeq: o.nextSeq,
        seen: o.seen,
        lastSentMs: o.lastSentMs,
      ),
    );
  }

  // A held removal of a start never applied is dropped; its stroke, erased
  // and so not on [visible], is dropped with every item below (FR-23,
  // FR-24, Q32).
  final unknown = o.awaiting.toSet();
  final gone = {
    for (final h in o.held)
      if (unknown.contains(h.local)) h.local,
  };
  var queue = o.queue;
  var nextLocal = visible.nextLocal;
  var drawing = visible.drawing;
  var unstarted = visible.unstarted;
  final parts = <int, Stroke?>{}; // own numbered local -> its second part
  final onBoard = {for (final s in own) s.local!: s};
  final locals = {
    for (final i in queue)
      if (i.local != null) i.local!,
    ?visible.drawing,
  };
  for (final local in locals) {
    final s = onBoard[local];
    if (s == null) {
      // Erased (numbered: only its removal goes, FR-14; unknown: nothing),
      // or refused.
      queue = [
        for (final i in queue)
          if (i.local != local) i,
      ];
      continue;
    }
    final n = s.number;
    if (n == null) continue; // never sent, or unknown: goes out (again)
    final k = s.points.length ~/ 2;
    final a = cutStroke == n ? cutCount! : _pointsOf(incoming, n) ?? k;
    if (a < k) {
      // A second part from point a (FR-14): the items keep their places,
      // its start goes right before its first point (FR-12).
      final l2 = nextLocal++;
      parts[local] = (
        number: null,
        local: l2,
        color: s.color,
        width: s.width,
        points: s.points.sublist(2 * (a - 1)),
        done: s.done,
        before: s.before + a - 1,
        parts: const [],
        exact: null,
        // The line drawn since the press counts across both parts (005
        // FR-30, D18).
        lengthBefore: s.lengthBefore + lineLength(s.points.sublist(0, 2 * a)),
      );
      if (drawing == local) drawing = l2;
      // The items carrying points are the stroke's last ones.
      var index = k - _carrying(queue, local);
      final split = <OutboxItem>[];
      for (final i in queue) {
        if (i.local != local) {
          split.add(i);
        } else if (i.message.type == MessageType.END || ++index > a) {
          if (split.every((j) => j.local != l2)) {
            split.add((
              message: Message(
                type: MessageType.START,
                color: s.color,
                width: s.width,
                points: s.points.sublist(2 * (a - 1), 2 * a),
              ),
              seq: i.seq,
              local: l2,
            ));
          }
          split.add((message: i.message, seq: i.seq, local: l2));
        }
      }
      queue = split;
      continue;
    }
    // Every point applied: its end, if queued, stands as the server's.
    queue = [
      for (final i in queue)
        if (i.local != local) i,
    ];
    if (drawing == local) {
      final l2 = nextLocal++;
      parts[local] = (
        number: null,
        local: l2,
        color: s.color,
        width: s.width,
        points: s.points.sublist(2 * (a - 1), 2 * a),
        done: false,
        before: s.before + a - 1,
        parts: const [],
        exact: null,
        // The line drawn since the press counts across both parts (005
        // FR-30, D18).
        lengthBefore: s.lengthBefore + lineLength(s.points.sublist(0, 2 * a)),
      );
      drawing = l2;
      unstarted = l2; // its first new point makes its start (D7)
    } else {
      parts[local] = null; // fully applied: shown from incoming
    }
  }

  // Removals of strokes gone from the room's board were applied.
  final erases = [
    for (final i in queue)
      if (i.message.type == MessageType.ERASE) i.message.strokes!.single,
  ];
  final hidden = {
    for (final n in erases)
      if (_pointsOf(incoming, n) != null) n,
  };
  queue = [
    for (final i in queue)
      if (i.message.type != MessageType.ERASE ||
          hidden.contains(i.message.strokes!.single))
        i,
  ];
  return (
    board: _board(
      visible,
      strokes: [
        for (final s in incoming.strokes)
          if (!hidden.contains(s.number)) s,
        for (final s in own)
          if (parts.containsKey(s.local))
            ?parts[s.local]
          else if (s.number == null)
            s,
      ],
      drawing: drawing,
      nextLocal: nextLocal,
      unstarted: unstarted,
    ),
    outbox: (
      queue: queue,
      inFlight: const [],
      held: [
        for (final h in o.held)
          if (!gone.contains(h.local)) h,
      ],
      awaiting: const [],
      startSentMs: const {},
      nextSeq: o.nextSeq,
      seen: o.seen,
      lastSentMs: o.lastSentMs,
    ),
  );
}

/// How many items of own stroke [local] carry a point (its start and
/// points).
int _carrying(List<OutboxItem> q, int local) => q
    .where(
      (i) =>
          i.local == local &&
          (i.message.type == MessageType.START ||
              i.message.type == MessageType.POINTS),
    )
    .length;

/// How many points stroke [n] has on [b], or null if it is not there.
int? _pointsOf(Board b, int n) {
  for (final s in b.strokes) {
    if (s.number == n) return s.points.length ~/ 2;
  }
  return null;
}

Stroke _unnumbered(Stroke s) => (
  number: null,
  local: s.local,
  color: s.color,
  width: s.width,
  points: s.points,
  done: s.done,
  before: s.before,
  parts: s.parts,
  exact: s.exact,
  lengthBefore: s.lengthBefore,
);

/// Own stroke [s] as sends: its start, each point, its end if done.
List<OutboxItem> _whole(Stroke s, int seq) => [
  (
    message: Message(
      type: MessageType.START,
      color: s.color,
      width: s.width,
      points: s.points.sublist(0, 2),
    ),
    seq: seq,
    local: s.local,
  ),
  for (var i = 2; i + 1 < s.points.length; i += 2)
    (
      message: Message(
        type: MessageType.POINTS,
        points: s.points.sublist(i, i + 2),
      ),
      seq: seq,
      local: s.local,
    ),
  if (s.done)
    (message: Message(type: MessageType.END), seq: seq, local: s.local),
];

Board _board(
  Board b, {
  required List<Stroke> strokes,
  int? drawing,
  int? nextLocal,
  required int? unstarted,
}) => (
  strokes: strokes,
  drawing: drawing ?? b.drawing,
  lastPointMs: b.lastPointMs,
  nextLocal: nextLocal ?? b.nextLocal,
  color: b.color,
  width: b.width,
  notice: b.notice,
  tool: b.tool,
  eraser: b.eraser,
  erase: b.erase,
  unstarted: unstarted,
  unsure: b.unsure,
);
