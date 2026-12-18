import 'dart:convert';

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
/// A held removal of own unanswered stroke [local] (003 FR-13): [seq] its
/// place in the order; [runs] what it erases: null the whole stroke, empty
/// none yet (only exact spans, never sent: 005 D5), else runs (005 D6).
typedef HeldRemoval = ({int local, int seq, List<int>? runs});

typedef StrokeOutbox = ({
  List<OutboxItem> queue,
  List<OutboxItem> inFlight,
  List<HeldRemoval> held,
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
const maxEraseBytes = 1024; // 005 FR-13, FR-22
const answerTimeoutMs = 5000; // 003 FR-32

StrokeOutbox _with(
  StrokeOutbox o, {
  List<OutboxItem>? queue,
  List<OutboxItem>? inFlight,
  List<HeldRemoval>? held,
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

/// What a removal erases: null the whole stroke, empty none yet (only
/// exact spans: 005 D5), else runs. Uniting is harmless (005 FR-9).
List<int>? _unite(List<int>? a, List<int>? b) =>
    a == null || b == null ? null : unionRuns(a, b);

/// What queued `erase` item [m] erases, as [_unite] takes it.
List<int>? _runsOf(Message m) {
  final p = m.parts ?? const [];
  if (p.isEmpty) return const [];
  final d = decodeParts(p.single)!;
  return d.whole ? null : d.runs;
}

/// One stroke's unsent removal per stroke (005 D6): [removed] strokes are
/// removed whole, [cut] ones lose the cut's runs, in that order.
///
/// A removal of an own unanswered stroke is held until [takeAnswer] (003
/// FR-13, 004 FR-23), any other waits as an `erase` item (FR-12). Each
/// joins the stroke's unsent removal (queued item or held entry) where it
/// already is, a whole removal replacing it, a cut uniting with it (005
/// FR-13, FR-14); a stroke with none gets a new one with the next seq. A
/// cut is held also when none of its stroke's changes was sent (005 FR-15);
/// one with only exact spans makes or keeps an entry with no runs, never
/// sent (005 D5). An own unanswered stroke removed whole whose start is
/// still queued and not awaiting an answer has had none of its changes
/// sent: its items and held removal are dropped (004 FR-24, Q26, Q32).
StrokeOutbox queueRemovals(
  StrokeOutbox o,
  List<Stroke> removed, [
  List<Cut> cut = const [],
]) {
  if (removed.isEmpty && cut.isEmpty) return o;
  var queue = [...o.queue];
  final held = [...o.held];
  var seq = o.nextSeq;
  void add(Stroke s, List<int>? runs) {
    final local = s.local;
    if (local != null && s.number == null) {
      final unsent =
          runs == null &&
          !o.awaiting.contains(local) &&
          queue.any(
            (i) => i.local == local && i.message.type == MessageType.START,
          );
      final at = held.indexWhere((h) => h.local == local);
      if (unsent) {
        queue = [
          for (final i in queue)
            if (i.local != local) i,
        ];
        if (at >= 0) held.removeAt(at);
      } else if (at >= 0) {
        final h = held[at];
        held[at] = (local: local, seq: h.seq, runs: _unite(h.runs, runs));
      } else {
        held.add((local: local, seq: seq++, runs: runs));
      }
      return;
    }
    final n = s.number!;
    final at = queue.indexWhere(
      (i) =>
          i.message.type == MessageType.ERASE && i.message.strokes!.single == n,
    );
    if (at >= 0) {
      final i = queue[at];
      queue[at] = (
        message: _erase(n, _unite(_runsOf(i.message), runs)),
        seq: i.seq,
        local: null,
      );
    } else {
      queue.add((message: _erase(n, runs), seq: seq++, local: null));
    }
  }

  for (final s in removed) {
    add(s, null);
  }
  for (final c in cut) {
    add(c.stroke, c.runs);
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
          : [
              ...o.queue,
              (message: _erase(number, h.runs), seq: h.seq, local: null),
            ],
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
/// stop. A returned `erase` item absorbs the later unsent ones of its
/// stroke, at the earlier place and seq, so a stroke keeps one unsent
/// removal (005 FR-13, D6). [StrokeOutbox.awaiting], [StrokeOutbox.held]
/// and [StrokeOutbox.lastSentMs] are kept: the next send is still at least
/// 50 ms after the last one (FR-12).
StrokeOutbox lostConnection(StrokeOutbox o) {
  final queue = <OutboxItem>[];
  final erasing = <int, int>{}; // stroke -> index of its removal in queue
  for (final i in [...o.inFlight, ...o.queue]) {
    if (i.message.type != MessageType.ERASE) {
      queue.add(i);
      continue;
    }
    final n = i.message.strokes!.single;
    final at = erasing[n];
    if (at == null) {
      erasing[n] = queue.length;
      queue.add(i);
    } else {
      final e = queue[at];
      queue[at] = (
        message: _erase(n, _unite(_runsOf(e.message), _runsOf(i.message))),
        seq: e.seq,
        local: null,
      );
    }
  }
  return (
    queue: queue,
    inFlight: const [],
    held: o.held,
    awaiting: o.awaiting,
    startSentMs: const {},
    nextSeq: o.nextSeq,
    seen: o.seen,
    lastSentMs: o.lastSentMs,
  );
}

/// Unsent changes: queued or held; in-flight ones don't count (004 FR-20,
/// Q29, Q31).
bool hasUnsent(StrokeOutbox o) => o.queue.isNotEmpty || o.held.isNotEmpty;

/// A removal of stroke [number] (005 plan: Protocol): [runs] null → `""`,
/// the whole stroke (non-empty, so [encodeClientMessage] keeps it); else
/// its canonical entry; no runs → no entry, never sendable (005 D5).
Message _erase(int number, [List<int>? runs]) => Message(
  type: MessageType.ERASE,
  strokes: [number],
  parts: runs == null
      ? const ['']
      : runs.isEmpty
      ? const []
      : [encodeRuns(runs)],
);

/// The text RoomClient sends for [m]: the server rejects any key it doesn't
/// expect, so absent fields (written as null by the generated code, or as
/// `[]` for lists) are dropped. No valid client message carries an empty
/// list.
String encodeClientMessage(Message m) => jsonEncode(
  m.toJson()..removeWhere((_, v) => v == null || (v is List && v.isEmpty)),
);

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
  // A removal with no runs yet keeps its place but is never sent (005 D5).
  bool sendable(OutboxItem i) => i.message.type == MessageType.ERASE
      ? i.message.parts?.isNotEmpty ?? false
      : pending.every((s) => s >= i.seq);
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
  if (type == MessageType.POINTS) {
    final merged = [...send.points!];
    for (var i = first + 1; i < q.length; i++) {
      if (!sendable(q[i])) continue;
      if (q[i].message.type != type) break;
      final more = q[i].message.points!;
      if (merged.length + more.length > 2 * maxPointsPerSend) break;
      merged.addAll(more);
      taken.add(i);
    }
    send = Message(type: type, points: merged);
  } else if (type == MessageType.ERASE) {
    // One item per stroke is ever queued (005 D6), so one removal of a
    // stroke per message; at most 10 removals and 1024 bytes (005 FR-13).
    final strokes = [...send.strokes!], parts = [...send.parts!];
    for (var i = first + 1; i < q.length; i++) {
      if (!sendable(q[i])) continue;
      if (q[i].message.type != type) break;
      if (strokes.length + 1 > maxErasePerSend) break;
      final more = Message(
        type: type,
        strokes: [...strokes, ...q[i].message.strokes!],
        parts: [...parts, ...q[i].message.parts!],
      );
      if (utf8.encode(encodeClientMessage(more)).length > maxEraseBytes) {
        break;
      }
      strokes.addAll(q[i].message.strokes!);
      parts.addAll(q[i].message.parts!);
      taken.add(i);
    }
    send = Message(type: type, strokes: strokes, parts: parts);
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
