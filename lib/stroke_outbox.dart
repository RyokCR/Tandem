import 'dart:convert';
import 'dart:math' show max;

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
/// removal's number; [seen]: answers taken since page load, so the number of
/// the next one; [lastSentMs]: when the tab's last stroke send went out, on
/// any connection (004 FR-12); [sent]: what was in flight when the last full
/// connection was lost and is not known applied, oldest first, kept apart
/// from [queue] until the next `ready` (006 FR-23, FR-34); [starts]: the own
/// strokes whose starts went out since the last full connection began, in
/// send order, refused ones included, [first] the first one's number (006
/// FR-31).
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
  List<OutboxItem> sent,
  ({int first, List<int> locals}) starts,
});

/// What became of the room while a readmitted tab was away (006 FR-23,
/// FR-31).
sealed class Returned {
  const Returned();
}

/// The room stayed alive for the tab (006 Definitions).
class StayedAlive extends Returned {
  const StayedAlive();
}

/// The tab's room life ended.
class LifeEnded extends Returned {
  const LifeEnded();
}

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
  sent: [],
  starts: (first: 0, locals: []),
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
  List<OutboxItem>? sent,
  ({int first, List<int> locals})? starts,
}) => (
  queue: queue ?? o.queue,
  inFlight: inFlight ?? o.inFlight,
  held: held ?? o.held,
  awaiting: awaiting ?? o.awaiting,
  startSentMs: startSentMs ?? o.startSentMs,
  nextSeq: nextSeq ?? o.nextSeq,
  seen: seen ?? o.seen,
  lastSentMs: lastSentMs ?? o.lastSentMs,
  sent: sent ?? o.sent,
  starts: starts ?? o.starts,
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
/// FR-13, FR-14); a stroke with none gets a new one with the next seq.
/// Strokes started afterwards wait for it either way (003 FR-30): the next
/// seq ends above every removal touched (a new room life's removals start
/// at it, 005 FR-17). A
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
        seq = max(seq, h.seq + 1);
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
      seq = max(seq, i.seq + 1);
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
/// unsent change, FR-20). From [StrokeOutbox.sent] an answer replayed after a
/// loss takes, accepted, that start itself and nothing else, not even what
/// was sent before it (006 Q36); refused, every item of that stroke.
/// [StrokeOutbox.starts] keeps the start's place. 003 FR-13; 004 FR-12,
/// FR-13, FR-20, FR-23, D6; 006 FR-34.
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
      sent: [
        for (final i in o.sent)
          if (i.local != local ||
              (number != null && i.message.type != MessageType.START))
            i,
      ],
    ),
    local: local,
  );
}

/// The connection is lost (004 FR-13, FR-23): what was in flight on it is
/// kept in [StrokeOutbox.sent], in send order with its seqs, until the next
/// `ready` says what became of it (006 FR-23); nothing is sent before that,
/// so a second loss adds nothing to it. 003 FR-32's clocks stop.
/// [StrokeOutbox.awaiting], [StrokeOutbox.held], [StrokeOutbox.starts] and
/// [StrokeOutbox.lastSentMs] are kept: the next send is still at least 50 ms
/// after the last one (FR-12).
StrokeOutbox lostConnection(StrokeOutbox o) => _with(
  o,
  sent: [...o.sent, ...o.inFlight],
  inFlight: const [],
  startSentMs: const {},
);

/// What is unsent once the room stayed alive: [StrokeOutbox.sent] back in
/// front of the queue in send order, with its seqs. A returned `erase` item
/// absorbs the later unsent ones of its stroke, at the earlier place and
/// seq, so a stroke keeps one unsent removal (005 FR-13, D6).
List<OutboxItem> _returned(StrokeOutbox o) {
  final queue = <OutboxItem>[];
  final erasing = <int, int>{}; // stroke -> index of its removal in queue
  for (final i in [...o.sent, ...o.queue]) {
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
  return queue;
}

/// The own strokes on [b] the server may have cut (005 Definitions: stroke
/// the server may have cut; D5), by local: whose start may have been applied
/// (numbered, or sent and awaiting its answer) and whose end is not known
/// applied (in progress, or its `end` still queued or in flight; an end the
/// server applied before answering a later start is trimmed from
/// [StrokeOutbox.inFlight] by [takeAnswer]). Called at a loss, before
/// [lostConnection].
Set<int> unsureStrokes(Board b, StrokeOutbox o) {
  final ending = {
    for (final i in [...o.inFlight, ...o.queue])
      if (i.message.type == MessageType.END) i.local,
  };
  return {
    for (final s in b.strokes)
      if (s.local case final local?)
        if ((s.number != null || o.awaiting.contains(local)) &&
            (b.drawing == local || ending.contains(local)))
          local,
  };
}

/// The own strokes [readmit] sends whole into a new room life (004 FR-17,
/// FR-24; 005 FR-17): those on [visible] not fully applied (unnumbered, with
/// items queued or in [StrokeOutbox.sent] (006 FR-34), or in progress),
/// numbers cleared, each showing erased what [visible] shows, rounded to its
/// own cut marks (exact spans included, 005 D5); a stroke that rounding
/// leaves with nothing is never sent (005 FR-15). For the leave confirmation
/// of a tab showing the updated message (005 FR-33).
List<Stroke> unsentWhole(Board visible, StrokeOutbox o) {
  final unsent = {
    for (final i in [...o.sent, ...o.queue]) i.local,
  };
  return [
    for (final s in visible.strokes)
      if (s.local case final local?)
        if (s.number == null ||
            unsent.contains(local) ||
            visible.drawing == local)
          if (_rounded(s) case final parts when !_full(parts))
            _settled(s, null, parts),
  ];
}

/// What [s] shows erased, rounded to its own cut marks: its runs and its
/// exact spans rounded out (005 FR-18, FR-23).
List<int> _rounded(Stroke s) {
  final exact = s.exact;
  if (exact == null || exact.isEmpty) return s.parts;
  return unionRuns(s.parts, roundOut(exact, lineLength(s.points)));
}

/// Runs that erase the whole line (005 FR-3).
bool _full(List<int> runs) =>
    runs.length == 2 && runs[0] == 0 && runs[1] == maxMarks;

/// [s] numbered [number] showing [parts] erased, with no exact spans.
Stroke _settled(Stroke s, int? number, List<int> parts) => (
  number: number,
  local: s.local,
  color: s.color,
  width: s.width,
  points: s.points,
  done: s.done,
  before: s.before,
  parts: parts,
  exact: null,
  lengthBefore: s.lengthBefore,
);

/// Unsent changes: queued, held, or in flight at the loss and not known
/// applied; in-flight ones on the current connection don't count (004 FR-20,
/// Q29, Q31; 006 FR-34).
bool hasUnsent(StrokeOutbox o) =>
    o.queue.isNotEmpty || o.held.isNotEmpty || o.sent.isNotEmpty;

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
/// [StrokeOutbox.awaiting] (004 D6) and [StrokeOutbox.starts]. Wakes at the
/// next spacing or at the expiry deadline. [nowMs] is a monotonic
/// millisecond clock.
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
      starts: ownStart
          ? (first: o.starts.first, locals: [...o.starts.locals, local])
          : null,
    ),
    send: send,
    wakeAtMs: soonest(rest.isEmpty ? null : nowMs + strokeSpacingMs),
    expired: false,
  );
}

/// The merge at a readmission's `ready` (004 plan D7, Algorithm: readmit;
/// 005 plan Algorithm: readmit): [visible] is the board the participant kept
/// using, [incoming] the room's board downloaded since `welcome`, [o] the
/// outbox after the replayed answers; [returned]: what became of the room
/// meanwhile; [noticeAtLoss]: the tab had the notice at the loss (006
/// Definitions); [cutStroke], [cutCount]: `ready`'s stroke the server ended
/// at its last applied point and how many points it kept. A stroke's
/// `parts` is what the board shows erased of it. 004 FR-8, FR-12 to FR-19,
/// FR-23, FR-24; 005 FR-8 to FR-18, FR-23; 006 FR-23, FR-32 to FR-34.
///
/// Stayed alive: whatever the notice, nothing is lost, and what was in
/// flight at the loss is unsent again ([_returned]). Starts still awaiting
/// an answer were never applied (Q32): they go out again; erased completely
/// (gone from [visible]), with their held removal and every item dropped;
/// erased in part, as drawn and then their held removal, of what [visible]
/// shows rounded (005 FR-14, Q18). An own
/// numbered stroke drops its first a points (the applied ones: [cutCount],
/// else its points on [incoming], else all) and its end if no point remains;
/// remaining points become a second part whose start, at point a, goes right
/// before them (FR-14, FR-12); erased while one stroke, they are dropped; a
/// stroke in progress with no remaining point continues as an unstarted
/// second part. What [visible] shows erased of such a stroke (its runs and
/// the exact spans of a stroke the server may have cut) becomes its removal,
/// rounded to its marks; for a cut stroke, each part's, by [splitErased]:
/// part 1 by number in the stroke's removal's place (removed whole if
/// nothing is left of it), part 2 held at that place (never sent, nor its
/// items, if nothing is left of it) (005 FR-18, Q23, Q26). An own stroke no
/// longer on [visible] otherwise (refused, or numbered and erased) sends
/// nothing more. Every removal keeps only what [incoming] lacks: one of a
/// stroke gone from [incoming], or all of whose parts it shows, was applied
/// and is dropped (005 FR-9, FR-13, D6). The board is [incoming] with the
/// remaining removals applied (FR-10), plus the own strokes not fully
/// applied, in [visible]'s order.
///
/// Room life ended: [unsentWhole] is sent whole, except, with the notice at
/// the loss, a stroke whose end had been sent, which is lost with all that is
/// its own (006 FR-23: S5; FR-34); every removal, sent, held or queued, is
/// dropped (006 FR-32: R1); each of those strokes with erased parts gets a
/// new removal of them, held until its start is accepted, in the order of
/// the stroke's first erasure (its old removal's place), then the others; no
/// stroke sent whole or in progress waits for them. The board is [incoming]
/// plus those strokes (004 FR-17 to FR-19, FR-24, Q15, Q27; 005 FR-17, Q19).
///
/// Either way nothing is left in doubt ([Board.unsure] and
/// [StrokeOutbox.sent] empty), [StrokeOutbox.seen] stays,
/// [StrokeOutbox.starts] begins again at it, and
/// [StrokeOutbox.lastSentMs] is kept: the outbox's first send goes at once,
/// or 50 ms after the tab's last one if that is later (FR-12).
({Board board, StrokeOutbox outbox}) readmit(
  Board visible,
  Board incoming,
  StrokeOutbox o, {
  required Returned returned,
  required bool noticeAtLoss,
  int? cutStroke,
  int? cutCount,
}) {
  final own = [
    for (final s in visible.strokes)
      if (s.local != null) s,
  ];
  int eraseAt(List<OutboxItem> q, int n) => q.indexWhere(
    (i) =>
        i.message.type == MessageType.ERASE && i.message.strokes!.single == n,
  );
  if (returned is LifeEnded) {
    final lost = {
      if (noticeAtLoss)
        for (final i in o.sent)
          if (i.message.type == MessageType.END) i.local,
    };
    final whole = [
      for (final s in unsentWhole(visible, o))
        if (!lost.contains(s.local)) s,
    ];
    // The place of each stroke's first erasure: its old removal's seq.
    final numbers = {for (final s in own) s.local!: s.number};
    int? place(int local) {
      for (final h in o.held) {
        if (h.local == local) return h.seq;
      }
      final n = numbers[local];
      if (n == null) return null;
      final sent = eraseAt(o.sent, n), queued = eraseAt(o.queue, n);
      return sent >= 0
          ? o.sent[sent].seq
          : queued >= 0
          ? o.queue[queued].seq
          : null;
    }

    // In the order of each stroke's first erasure, then the others.
    final erased =
        [
          for (final (k, s) in whole.indexed)
            if (s.parts.isNotEmpty) (k: k, s: s, at: place(s.local!)),
        ]..sort((x, y) {
          final a = x.at, b = y.at;
          if (a != null && b != null && a != b) return a.compareTo(b);
          if (a == null && b != null) return 1;
          if (a != null && b == null) return -1;
          return x.k.compareTo(y.k);
        });
    return (
      board: _board(
        visible,
        strokes: [...incoming.strokes, ...whole],
        unstarted: null,
      ),
      outbox: (
        queue: [for (final s in whole) ..._whole(s, o.nextSeq)],
        inFlight: const [],
        // At the next seq, which no stroke queued or in progress exceeds: none
        // waits for them (FR-17), and [queueRemovals] raises the next seq
        // past one a later erase touches (003 FR-30).
        held: [
          for (final e in erased)
            (local: e.s.local!, seq: o.nextSeq, runs: e.s.parts),
        ],
        awaiting: const [],
        startSentMs: const {},
        nextSeq: o.nextSeq,
        seen: o.seen,
        lastSentMs: o.lastSentMs,
        sent: const [],
        starts: (first: o.seen, locals: const []),
      ),
    );
  }

  final unknown = o.awaiting.toSet();
  final onBoard = {for (final s in own) s.local!: s};
  // A held removal of a start never applied goes with its stroke only when
  // the stroke was erased completely (gone from [visible]); erased in part,
  // it is resent as drawn and then its removal (005 FR-14, Q18; 004 FR-23,
  // FR-24, Q32).
  final held = [
    for (final h in o.held)
      if (!unknown.contains(h.local) || onBoard.containsKey(h.local)) h,
  ];
  var queue = _returned(o);
  var nextLocal = visible.nextLocal;
  var drawing = visible.drawing;
  var unstarted = visible.unstarted;
  // Own local -> what the board shows for it: its second part, or the
  // stroke rounded; null: nothing of its own (shown from incoming, or gone).
  final replaced = <int, Stroke?>{};
  final locals = {
    for (final i in queue)
      if (i.local != null) i.local!,
    ?visible.drawing,
  };
  void drop(int local) => queue = [
    for (final i in queue)
      if (i.local != local) i,
  ];
  // Stroke n's removal: null runs the whole stroke; in its place, or new.
  // The next seq never changes here: a stroke in progress keeps its seq for
  // every item, so none is held back behind a removal of it (FR-12).
  void setRemoval(int n, List<int>? runs) {
    final at = eraseAt(queue, n);
    if (at >= 0) {
      queue = [...queue]
        ..[at] = (message: _erase(n, runs), seq: queue[at].seq, local: null);
    } else if (runs == null || runs.isNotEmpty) {
      queue = [
        ...queue,
        (message: _erase(n, runs), seq: o.nextSeq, local: null),
      ];
    }
  }

  for (final local in locals) {
    final s = onBoard[local];
    if (s == null) {
      // Erased (numbered: only its removal goes, FR-14; unknown: nothing),
      // or refused.
      drop(local);
      continue;
    }
    final n = s.number;
    if (n == null) {
      // Never sent, or unknown: goes out (again), then its held removal of
      // what the board shows, rounded (005 FR-14, FR-15, FR-18).
      if (s.exact == null) continue;
      final parts = _rounded(s);
      final at = held.indexWhere((h) => h.local == local);
      if (_full(parts)) {
        drop(local); // erased completely: never sent (004 FR-24)
        if (at >= 0) held.removeAt(at);
        replaced[local] = null;
        continue;
      }
      replaced[local] = _settled(s, null, parts);
      if (at >= 0) {
        held[at] = (local: local, seq: held[at].seq, runs: parts);
      } else {
        held.add((local: local, seq: o.nextSeq, runs: parts));
      }
      continue;
    }
    final k = s.points.length ~/ 2;
    final a = cutStroke == n ? cutCount! : _pointsOf(incoming, n) ?? k;
    if (a < k) {
      // Cut: each part keeps erased what the board shows of it, rounded to
      // its own marks (005 FR-18, Q23, Q26).
      final at = eraseAt(queue, n);
      final place = at < 0 ? null : queue[at].seq;
      final e = splitErased(s.parts, s.exact ?? const [], s.points, a);
      setRemoval(n, e.firstWhole ? null : e.first);
      if (e.secondWhole) {
        // Nothing left of part 2, never sent: nor its removal (004 FR-24).
        drop(local);
        replaced[local] = null;
        continue;
      }
      // A second part from point a (FR-14): the items keep their places,
      // its start goes right before its first point (FR-12).
      final l2 = nextLocal++;
      replaced[local] = (
        number: null,
        local: l2,
        color: s.color,
        width: s.width,
        points: s.points.sublist(2 * (a - 1)),
        done: s.done,
        before: s.before + a - 1,
        parts: e.second,
        exact: null,
        // The line drawn since the press counts across both parts (005
        // FR-30, D18).
        lengthBefore: s.lengthBefore + lineLength(s.points.sublist(0, 2 * a)),
      );
      if (e.second.isNotEmpty) {
        held.add((local: l2, seq: place ?? o.nextSeq, runs: e.second));
      }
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
    drop(local);
    if (drawing == local) {
      final l2 = nextLocal++;
      replaced[local] = (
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
      replaced[local] = null; // fully applied: shown from incoming
      if (s.exact != null) {
        // Not cut: what the board shows erased, rounded (005 FR-18).
        final parts = _rounded(s);
        setRemoval(n, _full(parts) ? null : parts);
      }
    }
  }

  // Each removal keeps what the room's board lacks: of a stroke gone from
  // it, or all shown, it was applied (005 FR-9, FR-13, D6).
  final shown = {for (final s in incoming.strokes) s.number: s.parts};
  queue = [
    for (final i in queue)
      if (i.message.type != MessageType.ERASE) i else ?_lacking(i, shown),
  ];
  final unsent = {
    for (final i in queue)
      if (i.message.type == MessageType.ERASE)
        i.message.strokes!.single: _runsOf(i.message),
  };
  return (
    board: _board(
      visible,
      strokes: [
        for (final s in incoming.strokes) ?_withRemoval(s, unsent),
        for (final s in own)
          if (replaced.containsKey(s.local))
            ?replaced[s.local]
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
      held: held,
      awaiting: const [],
      startSentMs: const {},
      nextSeq: o.nextSeq,
      seen: o.seen,
      lastSentMs: o.lastSentMs,
      sent: const [],
      starts: (first: o.seen, locals: const []),
    ),
  );
}

/// Queued `erase` item [i] reduced to what the room's board ([shown]: each
/// stroke's parts) lacks: null if its stroke is not there or it shows all of
/// it (applied); a whole removal stays whole.
OutboxItem? _lacking(OutboxItem i, Map<int?, List<int>> shown) {
  final n = i.message.strokes!.single;
  final there = shown[n];
  if (there == null) return null;
  final runs = _runsOf(i.message);
  if (runs == null) return i;
  final rest = minusRuns(runs, there);
  if (rest.isEmpty) return null;
  return (message: _erase(n, rest), seq: i.seq, local: null);
}

/// Room stroke [s] as the tab shows it with its unsent removal applied
/// (FR-10): null when hidden (a whole removal, or nothing left).
Stroke? _withRemoval(Stroke s, Map<int, List<int>?> unsent) {
  if (!unsent.containsKey(s.number)) return s;
  final runs = unsent[s.number];
  if (runs == null) return null;
  final parts = unionRuns(s.parts, runs);
  return _full(parts) ? null : _settled(s, s.number, parts);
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
  unsure: const {}, // resolved (005 D5)
);
