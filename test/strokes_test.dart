import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/protocol.g.dart';
import 'package:tandem/stretches.dart';
import 'package:tandem/stroke_outbox.dart';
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
/// An erase as the server forwards it: [parts] parallel to [ns], `""` (a
/// whole removal) for each by default (005 FR-8, FR-22).
Message erase(List<int> ns, [List<String>? parts]) => Message(
  type: MessageType.ERASE,
  strokes: ns,
  parts: parts ?? [for (final _ in ns) ''],
);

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

/// The tab removes [gone] from its own board, as an erase does (T4's
/// gestures stand in; the notice is left as it is).
Board removeLocally(Board b, List<Stroke> gone) => (
  strokes: [
    for (final s in b.strokes)
      if (!gone.any((g) => identical(g, s))) s,
  ],
  drawing: b.drawing,
  lastPointMs: b.lastPointMs,
  nextLocal: b.nextLocal,
  color: b.color,
  width: b.width,
  notice: b.notice,
  tool: b.tool,
  eraser: b.eraser,
  erase: b.erase,
  unstarted: b.unstarted,
  unsure: b.unsure,
);

/// A board with finished numbered strokes 0, 1, … through [points] (flat
/// `[x0, y0, …]` each), all of width [w].
Board boardWith(List<List<double>> points, {double w = 4}) {
  var b = admittedBoard(0);
  for (final (i, p) in points.indexed) {
    b = applyStrokeMessage(applyStrokeMessage(b, start(i, 0, w, p)), end(i));
  }
  return b;
}

/// [b] with a finished one-point stroke numbered 3 (after 0 to 2).
Board boardWithDot(Board b) =>
    applyStrokeMessage(applyStrokeMessage(b, start(3, 0, 4, [7, 7])), end(3));

/// [b] with [tool] selected (spec 003's whole-stroke erasing is the Stroke
/// eraser's, 005 FR-28) and eraser hit distance [hit].
Board erasingWith(
  Board b, [
  double hit = 12,
  Tool tool = Tool.strokeErase,
]) => withEraser(b.tool == tool ? b : selectTool(b, tool), hit: hit);

Stroke strokeOf(List<double> points, double width) => (
  number: 0,
  local: null,
  color: 0,
  width: width,
  points: points,
  done: true,
  before: 0,
  parts: const [],
  exact: null,
  lengthBefore: 0,
);

/// A stroke on the model server: its runs (005 D1) change as removals of
/// parts are applied.
class ServerStroke {
  ServerStroke(this.color, this.width, this.points);
  final int color;
  final double width;
  final List<double> points;
  List<int> runs = const [];
}

/// Test model of the Room's stroke handling (server/src/index.ts, D3, 003
/// D2/D3, 005 Algorithm: Server): it gives starts identities in arrival
/// order (never reused), answers the drawer with `accepted`, forwards the
/// stroke with its identity to the others, discards a `points` that would
/// take a stroke's line past 10,000 px (005 FR-31), applies removals to
/// finished strokes on its board (whole, or runs that fit by union; full →
/// deleted; the rest ignored) and forwards only the applied ones, and sends
/// the board to a joiner, each cut stroke's runs in an `erase` after its
/// end (005 FR-10). A tab matches each `accepted`/`refused` to its oldest
/// start still awaiting an answer, in send order, and applies it with
/// [answerStroke] (004 D6). A tab's removal of its own unanswered stroke is
/// held until its `accepted`, cuts joining it by union (FR-13; 005 FR-14).
/// Each tab's messages to and from the server wait in queues that the test
/// delivers one at a time, in the order it chooses.
class Sim {
  final boards = <int, Board>{};
  final up = <int, List<Message>>{};
  final down = <int, List<Message>>{};
  final strokes = <int, ServerStroke>{};

  /// Per tab: held removals of own unanswered strokes by local, null runs
  /// for a whole removal.
  final held = <int, Map<int, List<int>?>>{};
  final awaiting = <int, List<int>>{};
  final _done = <int>{};
  final _drawing = <int, int>{};
  var _next = 0;

  /// Whole removals applied; removals of parts applied; strokes deleted
  /// because their parts became full; `points` discarded for the length;
  /// strokes finished longer than 9,000 px.
  var erased = 0, cutsApplied = 0, fullByParts = 0, discarded = 0, long = 0;

  void join(int tab) {
    boards[tab] = admittedBoard(tab);
    up[tab] = [];
    held[tab] = {};
    awaiting[tab] = [];
    down[tab] = [
      for (final MapEntry(key: n, value: s) in strokes.entries) ...[
        start(n, s.color, s.width, [...s.points]),
        if (_done.contains(n)) end(n),
        if (_done.contains(n) && s.runs.isNotEmpty)
          erase([n], [encodeRuns(s.runs)]),
      ],
    ];
  }

  void draw(int tab, StrokeStep Function(Board) step) {
    final r = step(boards[tab]!);
    boards[tab] = r.board;
    up[tab]!.addAll(r.send);
    if (r.send.any((m) => m.type == MessageType.START)) {
      awaiting[tab]!.add(r.board.drawing!);
    }
  }

  /// The tab erases its finished strokes that [pick] chooses, whole: removed
  /// from its board at once; numbered ones sent in one `erase`, own
  /// unanswered ones held (003 FR-7, FR-12, FR-13).
  void eraseOn(int tab, bool Function(Stroke) pick) {
    final gone = [
      for (final s in boards[tab]!.strokes)
        if (s.done && pick(s)) s,
    ];
    if (gone.isEmpty) return;
    boards[tab] = removeLocally(boards[tab]!, gone);
    _sendRemovals(tab, gone, const []);
  }

  /// One erase with [tool] and hit distance [hit] along [path] (a press,
  /// moves, a release), by the board's own erase step (005 FR-1, FR-28);
  /// ignored while the tab draws (003 FR-6). Returns whether it removed or
  /// cut anything.
  bool eraseAt(int tab, Tool tool, double hit, List<Offset> path) {
    var b = boards[tab]!;
    if (b.drawing != null) return false;
    final removed = <Stroke>[], cut = <Cut>[];
    void take(BoardStep r) {
      b = r.board;
      removed.addAll(r.removed);
      cut.addAll(r.cut);
      expect(r.send, isEmpty);
    }

    take(pressBoard(erasingWith(b, hit, tool), path.first, 0));
    for (final p in path.skip(1)) {
      take(moveBoard(b, p, 0));
    }
    take(releaseBoard(b, null, 0));
    boards[tab] = b;
    _sendRemovals(tab, removed, cut);
    return removed.isNotEmpty || cut.isNotEmpty;
  }

  /// Numbered strokes' cuts and removals go in one `erase` (cuts by their
  /// newly erased runs, whole removals as `""`); own unanswered ones are
  /// held, cuts joining the held runs.
  void _sendRemovals(int tab, List<Stroke> removed, List<Cut> cut) {
    final ns = <int>[], parts = <String>[];
    final h = held[tab]!;
    for (final c in cut) {
      final s = c.stroke;
      if (s.number != null) {
        ns.add(s.number!);
        parts.add(encodeRuns(c.runs));
      } else if (!h.containsKey(s.local)) {
        h[s.local!] = c.runs;
      } else if (h[s.local] != null) {
        h[s.local!] = unionRuns(h[s.local]!, c.runs);
      }
    }
    for (final s in removed) {
      if (s.number != null) {
        ns.add(s.number!);
        parts.add('');
      } else {
        h[s.local!] = null;
      }
    }
    if (ns.isNotEmpty) up[tab]!.add(erase(ns, parts));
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
        final n = _next++;
        strokes[n] = ServerStroke(m.color!, m.width!, [...m.points!]);
        _drawing[tab] = n;
        down[tab]!.add(accepted(n));
        others(() => start(n, m.color!, m.width!, [...m.points!]));
      case MessageType.POINTS:
        final n = _drawing[tab]!;
        final ps = strokes[n]!.points;
        if (lineLength([...ps, ...m.points!]) > maxLineLength) {
          discarded++;
          return;
        }
        ps.addAll(m.points!);
        others(() => pointsMsg(n, [...m.points!]));
      case MessageType.END:
        final n = _drawing.remove(tab)!;
        _done.add(n);
        if (lineLength(strokes[n]!.points) > 9000) long++;
        others(() => end(n));
      case MessageType.ERASE:
        final ns = <int>[], parts = <String>[];
        for (final (i, n) in m.strokes!.indexed) {
          final s = strokes[n];
          if (s == null || !_done.contains(n)) continue;
          final d = decodeParts(m.parts![i])!;
          if (d.whole) {
            strokes.remove(n);
            erased++;
          } else {
            if (!partsFit(d.runs, lineLength(s.points))) continue;
            s.runs = unionRuns(s.runs, d.runs);
            cutsApplied++;
            if (listEquals(s.runs, const [0, maxMarks])) {
              strokes.remove(n);
              fullByParts++;
            }
          }
          ns.add(n);
          parts.add(m.parts![i]);
        }
        if (ns.isNotEmpty) others(() => erase(ns, parts));
      default:
        fail('unexpected ${m.type}');
    }
  }

  void deliver(int tab) {
    final m = down[tab]!.removeAt(0);
    if (m.type != MessageType.ACCEPTED && m.type != MessageType.REFUSED) {
      boards[tab] = applyStrokeMessage(boards[tab]!, m);
      return;
    }
    final local = awaiting[tab]!.removeAt(0);
    final n = m.type == MessageType.ACCEPTED ? m.stroke : null;
    boards[tab] = answerStroke(boards[tab]!, local, n);
    final h = held[tab]!;
    if (h.containsKey(local)) {
      final runs = h.remove(local);
      if (n != null) {
        up[tab]!.add(erase([n], [runs == null ? '' : encodeRuns(runs)]));
      }
    }
  }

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

  /// Every board holds the server's strokes in identity order, with their
  /// identities, points, colors, widths and erased parts (005 FR-9); every
  /// own stroke was answered (P3, 002 FR-18, FR-14, FR-16, FR-29).
  void expectSameBoards() {
    for (final MapEntry(key: tab, value: b) in boards.entries) {
      expect(b.strokes.map((s) => s.number), strokes.keys, reason: 'tab $tab');
      expect(
        [
          for (final s in b.strokes)
            [s.color, s.width, s.points, s.done, s.parts, s.exact ?? []],
        ],
        [
          for (final s in strokes.values)
            [s.color, s.width, s.points, true, s.runs, <Span>[]],
        ],
        reason: 'tab $tab',
      );
      expect(awaiting[tab], isEmpty, reason: 'tab $tab');
      expect(held[tab], isEmpty, reason: 'tab $tab');
    }
  }
}

/// One room connection in the extended P3 model (spec 004): [alive] while
/// the network carries it; [up]/[down] the messages not yet served or
/// delivered; [drawing] the server's stroke in progress over it.
class Conn {
  Conn(this.tab, this.conn);
  final int tab;
  final int conn;
  bool alive = true;
  final up = <Message>[];
  final down = <Message>[];
  int? drawing;
}

class TabLogModel {
  TabLogModel(this.first);
  final int first;
  final answers = <int?>[];
  int? cutStroke, cutCount;

  /// Spec 006 FR-22: the tab has a record: a start answered, a removal
  /// applied, or it was read from storage.
  var record = false;
}

/// What the model's room has in storage (006 plan: Storage), always copied,
/// never shared with its memory: its room life, the finished strokes, a
/// record per tab, and the test's own bookkeeping of the same moment
/// ([LifeRoom.applied], [LifeRoom.cutPoints], [LifeRoom.counts],
/// [LifeRoom.cutIds]).
class KeptModel {
  KeptModel(this.life);
  final int life;
  final strokes = <int, ServerStroke>{};
  final logs = <int, TabLogModel>{};
  final applied = <(double, double)>{};
  final cutPoints = <(double, double)>{};
  final counts = <int, int>{};
  final cutIds = <int>{};
}

/// Model of the keyed Room (server/src/index.ts; 004 plan Algorithm: Join,
/// D2 to D5): a join removes the tab's earlier connections first (a stroke
/// in progress there ends at its last applied point and is logged as the
/// tab's cut), then sends `welcome` with the room life, the replayed answers
/// from `seen`, the board and `ready` with the cut. Nothing that arrives over
/// a removed connection is applied. The life ends when the last participant
/// is removed (not by a join's removal) or at a restart. Spec 005: removals
/// of parts are applied by union of runs (full -> deleted, impossible ones
/// ignored, only the applied ones forwarded), the board sent to a joiner
/// carries each cut stroke's runs after its end, and a `points` taking a
/// stroke past 10,000 px is discarded (005 Algorithm: Server). It also checks P3/P4
/// within a room life: every point coordinate the test draws is unique, so a
/// coordinate applied twice is an own change applied twice, except a second
/// part's start at a cut stroke's last applied point (FR-13, FR-14).
///
/// Spec 006, only if [saves]: every stroke's end and every erase message is
/// applied, saved, then forwarded ([save]); a save writes everything missed
/// or, while [savesWork] is false, nothing, and everyone gets `saving`
/// before anything later. A room whose memory is gone, after its last
/// participant or a restart, starts from [stored] at the next join, in the
/// same room life, with a new `wake` and identities above every one given;
/// a tab with an earlier `wake` gets no replay but its record, padded to its
/// `seen`, in `ready`. Without [saves] nothing is ever kept, as before spec
/// 006.
class LifeRoom {
  LifeRoom({this.saves = false});
  final bool saves;

  /// Storage, apart from everything below, which is memory.
  KeptModel? stored;
  var savesWork = true, failing = false;
  int? wake;
  var wakes = 0;

  /// Tabs whose record is not written as it is now.
  final dirty = <int>{};

  /// What the test knows, whatever the room remembers: the highest identity
  /// given in the room life; the points applied of each finished stroke of
  /// it (erased ones too) and which of them the server cut; the identity
  /// each served `start` got; every (life, identity) ever saved; strokes
  /// finished and erased with no save since.
  var given = -1;
  final counts = <int, int>{};
  final cutIds = <int>{};
  final idOf = Map<Message, (int, int)>.identity();
  final savedIds = <(int, int)>{};
  final goneUnsaved = <int>{};
  var failed = 0, caughtUp = 0, goneThenSaved = 0, broughtBack = 0;
  var deleted = 0, lostSaves = 0;

  final participants = <Conn>[];
  final conns = <Conn>[];
  final strokes = <int, ServerStroke>{};
  final done = <int>{};
  final logs = <int, TabLogModel>{};
  final applied = <(double, double)>{};
  final cutPoints = <(double, double)>{};
  var next = 0;
  int? life;
  var lives = 0;
  var twice = 0;
  var cuts = 0;
  var earlierRemoved = 0;
  var restarts = 0;
  var emptied = 0;
  var wholeApplied = 0, cutsApplied = 0, fullByParts = 0, discarded = 0;

  Conn join(int tab, int conn, int seen, [int lastWake = 0]) {
    final c = Conn(tab, conn);
    conns.add(c);
    for (final e in [
      for (final p in participants)
        if (p.tab == tab && p.conn < conn) p,
    ]) {
      earlierRemoved++;
      remove(e, keepLife: true);
    }
    if (life == null) _start();
    participants.add(c);
    c.down.add(
      Message(
        type: MessageType.WELCOME,
        color: tab,
        life: life,
        wake: saves ? wake : null,
        unsaved: saves ? failing : null,
      ),
    );
    final log = logs.putIfAbsent(tab, () => TabLogModel(seen));
    // 006 FR-31: the answers live, or what was saved, in `ready`.
    final replay = !saves || lastWake == 0 || lastWake == wake;
    if (!replay) {
      while (log.first + log.answers.length < seen) {
        log.answers.add(null);
      }
    }
    for (
      var i = max(seen, log.first) - log.first;
      replay && i < log.answers.length;
      i++
    ) {
      final a = log.answers[i];
      c.down.add(a == null ? refused : accepted(a));
    }
    for (final MapEntry(key: n, value: s) in strokes.entries) {
      c.down.add(start(n, s.color, s.width, [...s.points]));
      if (done.contains(n)) c.down.add(end(n));
      if (done.contains(n) && s.runs.isNotEmpty) {
        c.down.add(erase([n], [encodeRuns(s.runs)]));
      }
    }
    final told = !replay && log.record;
    c.down.add(
      Message(
        type: MessageType.READY,
        stroke: log.cutStroke,
        count: log.cutCount,
        first: told ? log.first : null,
        saved: told ? [for (final a in log.answers) a ?? -1] : const [],
      ),
    );
    return c;
  }

  /// A room with nothing in memory starts (006 plan, Server: join): from
  /// storage, or a new room life.
  void _start() {
    wake = ++wakes;
    failing = false;
    final k = stored;
    if (k == null) {
      life = ++lives;
      given = -1;
      return;
    }
    broughtBack++;
    life = k.life;
    next = given + 1000; // 006 FR-24
    for (final MapEntry(key: n, value: s) in k.strokes.entries) {
      strokes[n] = _copyStroke(s);
      done.add(n);
    }
    for (final MapEntry(key: t, value: l) in k.logs.entries) {
      logs[t] = _copyLog(l, (_) => true);
    }
    applied.addAll(k.applied);
    cutPoints.addAll(k.cutPoints);
    counts.addAll(k.counts);
    cutIds.addAll(k.cutIds);
  }

  static ServerStroke _copyStroke(ServerStroke s) =>
      ServerStroke(s.color, s.width, [...s.points])..runs = [...s.runs];

  /// A record as `encodeRecord` writes it: null for what [saved] denies.
  static TabLogModel _copyLog(TabLogModel l, bool Function(int) saved) {
    final cut = l.cutStroke != null && saved(l.cutStroke!);
    return TabLogModel(l.first)
      ..answers.addAll([
        for (final a in l.answers) a != null && saved(a) ? a : null,
      ])
      ..cutStroke = cut ? l.cutStroke : null
      ..cutCount = cut ? l.cutCount : null
      ..record = true;
  }

  void _all(Message m) {
    for (final p in participants) {
      if (p.alive) p.down.add(m);
    }
  }

  /// Everything not saved yet, or nothing (006 plan, Server: save).
  void save() {
    if (!saves) return;
    if (!savesWork) {
      failed++;
      if (!failing) _all(Message(type: MessageType.SAVING, unsaved: true));
      failing = true;
      return;
    }
    final drawing = {
      for (final p in participants)
        if (p.drawing != null) p.drawing!,
    };
    final was = stored;
    final k = stored = KeptModel(life!);
    for (final MapEntry(key: n, value: s) in strokes.entries) {
      if (done.contains(n)) k.strokes[n] = _copyStroke(s);
    }
    if (was != null) k.logs.addAll(was.logs);
    for (final t in dirty) {
      k.logs[t] = _copyLog(logs[t]!, (n) => !drawing.contains(n));
    }
    dirty.clear();
    k.applied.addAll(applied);
    for (final n in drawing) {
      final ps = strokes[n]!.points;
      for (var i = 0; i < ps.length; i += 2) {
        final pt = (ps[i], ps[i + 1]);
        if (!cutPoints.contains(pt)) k.applied.remove(pt);
      }
    }
    k.cutPoints.addAll(cutPoints);
    k.counts.addAll(counts);
    k.cutIds.addAll(cutIds);
    savedIds.addAll([for (final n in counts.keys) (life!, n)]);
    goneThenSaved += goneUnsaved.length;
    goneUnsaved.clear();
    if (failing) {
      caughtUp++;
      failing = false;
      _all(Message(type: MessageType.SAVING, unsaved: false));
    }
  }

  /// The timer: while saving fails, one more try (006 FR-25).
  void retry() {
    if (failing && participants.isNotEmpty) save();
  }

  /// Nobody came for 30 days (006 FR-12): only a room nobody is in.
  void deleteBoard() {
    if (participants.isNotEmpty || stored == null) return;
    deleted++;
    stored = null;
  }

  void _others(Conn from, Message m) {
    for (final p in participants) {
      if (p != from && p.alive) p.down.add(m);
    }
  }

  void _apply(List<double> ps, {required bool isStart}) {
    for (var i = 0; i < ps.length; i += 2) {
      final pt = (ps[i], ps[i + 1]);
      if (!applied.add(pt) && !(isStart && cutPoints.contains(pt))) twice++;
    }
  }

  void serve(Conn c) {
    final m = c.up.removeAt(0);
    if (!participants.contains(c)) return; // removed: never applied (FR-22)
    switch (m.type) {
      case MessageType.START:
        if (c.drawing != null) return;
        final n = next++;
        given = n;
        idOf[m] = (life!, n);
        logs[c.tab]!.record = true;
        _apply(m.points!, isStart: true);
        strokes[n] = ServerStroke(m.color!, m.width!, [...m.points!]);
        c.drawing = n;
        logs[c.tab]!.answers.add(n);
        if (c.alive) c.down.add(accepted(n));
        _others(c, start(n, m.color!, m.width!, [...m.points!]));
      case MessageType.POINTS:
        final n = c.drawing;
        if (n == null) return;
        final ps = strokes[n]!.points;
        if (lineLength([...ps, ...m.points!]) > maxLineLength) {
          discarded++;
          return;
        }
        _apply(m.points!, isStart: false);
        strokes[n]!.points.addAll(m.points!);
        _others(c, pointsMsg(n, [...m.points!]));
      case MessageType.END:
        if (c.drawing == null) return;
        _finish(c);
      case MessageType.ERASE:
        final ns = <int>[], parts = <String>[];
        for (final (i, n) in m.strokes!.indexed) {
          final s = strokes[n];
          if (s == null || !done.contains(n)) continue;
          final d = decodeParts(m.parts![i])!;
          if (d.whole) {
            wholeApplied++;
          } else {
            if (!partsFit(d.runs, lineLength(s.points))) continue;
            s.runs = unionRuns(s.runs, d.runs);
            cutsApplied++;
            if (!listEquals(s.runs, const [0, maxMarks])) {
              ns.add(n);
              parts.add(m.parts![i]);
              continue;
            }
            fullByParts++;
          }
          strokes.remove(n);
          done.remove(n);
          if (saves && !savedIds.contains((life!, n))) goneUnsaved.add(n);
          ns.add(n);
          parts.add(m.parts![i]);
        }
        if (ns.isEmpty) return;
        final log = logs[c.tab]!;
        if (!log.record) dirty.add(c.tab);
        log.record = true;
        save();
        _others(c, erase(ns, parts));
      default:
        fail('unexpected ${m.type}');
    }
  }

  void _finish(Conn c) {
    final n = c.drawing!;
    done.add(n);
    c.drawing = null;
    counts[n] = strokes[n]!.points.length ~/ 2;
    dirty.add(c.tab);
    save();
    _others(c, end(n));
  }

  void remove(Conn c, {bool keepLife = false}) {
    if (!participants.remove(c)) return;
    final n = c.drawing;
    if (n != null) {
      final ps = strokes[n]!.points;
      cuts++;
      logs[c.tab]!
        ..cutStroke = n
        ..cutCount = ps.length ~/ 2;
      cutPoints.add((ps[ps.length - 2], ps[ps.length - 1]));
      cutIds.add(n);
      _finish(c);
    }
    if (participants.isEmpty && !keepLife) {
      emptied++;
      if (failing) save(); // the last full save (006 FR-25)
      _endLife();
    }
  }

  /// The memory goes, and with it the room life unless something is stored.
  void _endLife() {
    if (failing) lostSaves++;
    failing = false;
    dirty.clear();
    counts.clear();
    cutIds.clear();
    goneUnsaved.clear();
    strokes.clear();
    done.clear();
    logs.clear();
    applied.clear();
    cutPoints.clear();
    next = 0;
    life = null;
  }

  /// Every connection is lost and the room keeps nothing (Q20) but what is
  /// stored (006 FR-3).
  void restart() {
    restarts++;
    for (final p in conns) {
      p
        ..alive = false
        ..up.clear()
        ..down.clear();
    }
    participants.clear();
    _endLife();
  }
}

/// A tab driven as the plan's RoomClient drives its board and outbox (004
/// plan Algorithm: RoomClient): one attempt at a time with `conn` and
/// `seen`; the first admission takes the board directly; a readmission
/// builds the room's board aside and merges it with [readmit] at `ready`;
/// answers through [takeAnswer] and [answerStroke]; sends only while
/// Connected and not downloading; a loss keeps in-flight sends apart until
/// the next `ready` (006 FR-23). Spec 006, in a room that [LifeRoom.saves]:
/// it joins with the `wake` of its last full connection, shows the notice as
/// `welcome` and `saving` say, and keeps the notice of the loss of its last
/// full connection until the next `ready`, where [fates] checks the merge.
class LossTab {
  LossTab(this.tab, this.room);
  final int tab;
  final LifeRoom room;
  Board board = emptyBoard;
  Board? incoming;
  StrokeOutbox o = emptyOutbox;
  Conn? conn;
  var conns = 0;
  var admitted = false;
  var connected = false;
  int? life, newLife;
  var sameLife = 0, newLives = 0, splits = 0, unstarted = 0, losses = 0;

  /// Spec 005: erases that cut a stroke in doubt (exact spans); own strokes
  /// the server cut with erased parts (before or after the loss) at a
  /// readmission; own strokes with exact spans resolved otherwise.
  var exactCuts = 0, resolvedCut = 0, resolvedWhole = 0;

  /// Spec 006: as RoomClient keeps them (plan, Client: a readmission).
  int wake = 0, newWake = 0;
  var unsaved = false, noticeAtLoss = false;

  /// Whether the current connection is a full one (Definitions: last full
  /// connection); how many answers were replayed on it before `ready`.
  var full = false;
  var replayed = 0;

  /// The check of what becomes of each own change, only in a room that saves.
  late final Fates? fates = room.saves ? Fates(this) : null;

  void join() {
    conn = room.join(tab, conns++, o.seen, wake);
    connected = false;
    replayed = 0;
  }

  /// The tab notices its connection is gone (watchdog, close, 003 FR-32):
  /// it closes it; what it already sent may still be served until the
  /// server removes it.
  void notice() {
    final c = conn;
    if (c == null) return;
    c
      ..alive = false
      ..down.clear();
    if (full) noticeAtLoss = unsaved;
    full = false;
    if (incoming != null && replayed > 0) {
      fates?.count('cut short');
      if (unsaved && !noticeAtLoss) fates?.count('cut short unsaved');
    }
    if (connected) {
      // RoomClient marks the strokes the server may have cut first (005 D5).
      board = withUnsure(board, {...board.unsure, ...unsureStrokes(board, o)});
      o = lostConnection(o);
    }
    connected = false;
    incoming = null;
    conn = null;
    losses++;
  }

  void deliver() {
    final m = conn!.down.removeAt(0);
    switch (m.type) {
      case MessageType.WELCOME:
        connected = true;
        unsaved = m.unsaved ?? false;
        if (!admitted) {
          admitted = true;
          board = admittedBoard(tab);
          life = m.life;
          wake = m.wake ?? 0;
          full = true;
        } else {
          incoming = emptyBoard;
          newLife = m.life;
          newWake = m.wake ?? 0;
        }
      case MessageType.SAVING:
        unsaved = m.unsaved!;
      case MessageType.ACCEPTED || MessageType.REFUSED:
        final n = m.type == MessageType.ACCEPTED ? m.stroke : null;
        final r = takeAnswer(o, n);
        o = r.outbox;
        if (incoming != null) replayed++;
        if (r.local != null) fates?.answered(r.local!, n);
        if (r.local != null) board = answerStroke(board, r.local!, n);
      case MessageType.READY:
        final into = incoming;
        if (into == null) return; // the first admission's
        final same = newLife == life;
        final back = same && newWake != wake;
        for (final s in board.strokes) {
          if (s.local == null) continue;
          if (same && s.number != null && s.number == m.stroke) {
            if (s.exact != null || s.parts.isNotEmpty) resolvedCut++;
          } else if (s.exact != null) {
            resolvedWhole++;
          }
        }
        final returned = !same
            ? const LifeEnded()
            : back
            ? BroughtBack(first: m.first, saved: m.saved ?? const [])
            : const StayedAlive();
        final r = readmit(
          board,
          into,
          o,
          returned: returned,
          noticeAtLoss: noticeAtLoss,
          cutStroke: m.stroke,
          cutCount: m.count,
        );
        fates?.check(into, returned, r.board, r.outbox);
        if (same) {
          sameLife++;
          if (r.board.nextLocal > board.nextLocal) splits++;
          if (r.board.unstarted != null && board.unstarted == null) unstarted++;
        } else {
          newLives++;
        }
        board = r.board;
        o = r.outbox;
        life = newLife;
        wake = newWake;
        full = true;
        incoming = null;
      default:
        if (incoming != null) {
          incoming = applyStrokeMessage(incoming!, m);
        } else {
          board = applyStrokeMessage(board, m);
        }
    }
  }

  void pump(int now) {
    final c = conn;
    if (c == null || !connected || incoming != null) return;
    final r = nextStrokeSend(o, now);
    if (r.expired) return notice();
    if (r.send != null) fates?.sent(r.outbox, r.send!);
    o = r.outbox;
    if (r.send != null && c.alive) c.up.add(r.send!);
  }

  void draw(StrokeStep Function(Board) f) {
    final before = board.drawing;
    final r = f(board);
    board = r.board;
    o = queueStroke(o, r.send, before ?? r.board.drawing);
  }

  /// One erase with [tool] and hit distance [hit] along [path] by the
  /// board's erase step, each step's removals and cuts queued as RoomClient
  /// queues them (005 FR-1, FR-18, FR-28).
  void eraseAt(Tool tool, double hit, List<Offset> path) {
    void take(BoardStep r) {
      board = r.board;
      o = queueRemovals(o, r.removed, r.cut);
      fates?.erased(r);
      for (final c in r.cut) {
        if (c.exact.isNotEmpty) exactCuts++;
      }
    }

    take(pressBoard(erasingWith(board, hit, tool), path.first, 0));
    for (final p in path.skip(1)) {
      take(moveBoard(board, p, 0));
    }
    take(releaseBoard(board, null, 0));
  }

  bool get settled =>
      connected &&
      conn!.alive &&
      incoming == null &&
      o.queue.isEmpty &&
      o.held.isEmpty &&
      o.awaiting.isEmpty &&
      conn!.up.isEmpty &&
      conn!.down.isEmpty;
}

/// One erasure a tab made on a stroke: the whole of it, or runs of cut marks
/// and exact spans; [sent]: the message it went out in, if any.
class Erasure {
  Erasure({
    this.whole = false,
    this.runs = const [],
    this.exact = const [],
  });
  final bool whole;
  final List<int> runs;
  final List<Span> exact;
  Message? sent;
}

/// What spec 006's tables say becomes of a tab's own changes at a `ready`
/// (FR-23: S1 to S5; FR-32: R1 to R4; FR-33), worked out from what the
/// room's model really applied and saved and from what the tab really sent
/// and was told, never from its outbox: [check] compares it with what
/// [readmit] made of them.
class Fates {
  Fates(this.t);
  final LossTab t;
  LifeRoom get room => t.room;

  /// How often each row and each kind of event happened.
  final counts = <String, int>{};
  void count(String what) =>
      counts.update(what, (n) => n + 1, ifAbsent: () => 1);

  /// Sent since the last `ready` and not known applied, in order.
  final _log = <({Message message, int? local})>[];

  /// By own stroke: its latest start sent; whether its end went out, and
  /// whether a later start answered live showed it applied (Q36: an answer
  /// before `ready` shows nothing about other changes).
  final _startOf = <int, Message>{};
  final _endSent = <int>{}, _endKnown = <int>{};
  final _localOf = <int, int>{};

  /// Erasures not known applied, by stroke: an own one's local as ~local,
  /// any other's identity.
  final _erasures = <int, List<Erasure>>{};

  static bool _full(List<int> runs) => listEquals(runs, const [0, maxMarks]);
  static List<int> _union(Iterable<Erasure> es) =>
      es.fold(const [], (a, e) => unionRuns(a, e.runs));

  void erased(BoardStep r) {
    int key(Stroke s) => s.local == null ? s.number! : ~s.local!;
    for (final s in r.removed) {
      (_erasures[key(s)] ??= []).add(Erasure(whole: true));
    }
    for (final c in r.cut) {
      (_erasures[key(c.stroke)] ??= []).add(
        Erasure(runs: c.runs, exact: c.exact),
      );
    }
  }

  /// [m] went out, leaving outbox [after].
  void sent(StrokeOutbox after, Message m) {
    final local = after.inFlight.last.local;
    _log.add((message: m, local: local));
    if (m.type == MessageType.START) _startOf[local!] = m;
    if (m.type == MessageType.END) _endSent.add(local!);
    for (final n in m.strokes ?? const <int>[]) {
      final own = _localOf[n];
      for (final e in _erasures[own == null ? n : ~own] ?? const <Erasure>[]) {
        e.sent ??= m;
      }
    }
  }

  /// Own stroke [local]'s start was answered: live, everything sent before
  /// it was applied, and saved unless the tab shows the notice (spec Q30).
  void answered(int local, int? number) {
    if (number != null) _localOf[number] = local;
    if (t.incoming != null) return;
    final at = _log.indexWhere(
      (l) => identical(l.message, _startOf[local]),
    );
    for (final l in _log.sublist(0, at)) {
      if (l.message.type == MessageType.END) _endKnown.add(l.local!);
      if (l.message.type != MessageType.ERASE) continue;
      for (final (i, n) in l.message.strokes!.indexed) {
        final there = room.stored?.strokes[n];
        if (t.unsaved || there == null) continue;
        final d = decodeParts(l.message.parts![i])!;
        if (d.whole || minusRuns(d.runs, there.runs).isNotEmpty) {
          fail('tab ${t.tab} knows a removal of $n that is not saved');
        }
      }
      for (final es in _erasures.values) {
        es.removeWhere((e) => identical(e.sent, l.message));
      }
    }
    _log.removeRange(0, at + 1);
  }

  /// Spec Q30, at every step: a tab without the notice knows as applied, or
  /// has seen finished, only strokes that were saved. Between a loss and the
  /// next `ready` the notice at the loss counts.
  void checkKnown() {
    if (!t.admitted || (t.full ? t.unsaved : t.noticeAtLoss)) return;
    for (final s in t.board.strokes) {
      final n = s.number;
      if (n == null || !s.done) continue;
      if (s.local != null && !_endKnown.contains(s.local)) continue;
      if (!room.savedIds.contains((t.life!, n))) {
        fail('tab ${t.tab} without the notice knows $n, which was not saved');
      }
    }
  }

  /// The identity own stroke [local] has in the room's life as it is now, if
  /// it is (or was, before being erased) one of its finished strokes.
  int? _idOf(int local) {
    final id = room.idOf[_startOf[local]];
    return id != null && id.$1 == room.life && room.counts.containsKey(id.$2)
        ? id.$2
        : null;
  }

  /// Before the merge is taken: [into] the room's board, [after] and [o] what
  /// [readmit] made of it, the tab's board and outbox still as they were.
  void check(Board into, Returned returned, Board after, StrokeOutbox o) {
    final alive = returned is StayedAlive;
    final ended = returned is LifeEnded;
    final lost = !alive && t.noticeAtLoss;
    final how = lost ? 'with' : 'without';
    void row(String r) {
      if (!alive) count('$r $how${ended ? ', new life' : ''}');
    }

    // Start numbers (Gap 1, Gap 2).
    final log = room.logs[t.tab]!;
    expect(o.seen, log.first + log.answers.length, reason: 'seen');
    expect(o.seen, greaterThanOrEqualTo(t.o.seen), reason: 'seen');
    expect(o.starts.first, o.seen);
    if (returned is BroughtBack) {
      count(returned.first == null ? 'no record' : 'record');
      if (o.seen > t.o.seen) count('ahead');
      if (returned.first != null &&
          t.o.seen + t.o.awaiting.length > o.seen) {
        count('beyond');
      }
    }

    final own = <List<Object?>>[]; // unsent strokes the tab still has
    final mine = <int, List<int>?>{}; // its removals left; null: whole
    void removals(int? id, List<Erasure> es) {
      if (es.isEmpty) return;
      final there = [
        for (final s in into.strokes)
          if (s.number == id) s.parts,
      ];
      if (id == null || there.isEmpty) return row('R1');
      if (es.any((e) => e.sent == null)) row('R2');
      final sent = es.where((e) => e.sent != null);
      if (sent.isEmpty) return;
      final shown =
          sent.every((e) => !e.whole) &&
          minusRuns(_union(sent), there.single).isEmpty;
      row(shown ? 'R3' : 'R4');
    }

    final visible = t.board;
    for (final s in visible.strokes) {
      final local = s.local;
      if (local == null) continue;
      final es = _erasures.remove(~local) ?? const <Erasure>[];
      final exact = s.exact ?? const <Span>[];
      if (!ended && local == visible.unstarted) {
        own.add([null, s.points, false, s.parts]);
        continue;
      }
      final id = _idOf(local);
      removals(id, es);
      final endSent = _endSent.contains(local);
      final all = unionRuns(s.parts, roundOut(exact, lineLength(s.points)));
      if (id == null) {
        if (_endKnown.contains(local)) {
          final was = room.idOf[_startOf[local]]!;
          if (!lost && !(ended && room.savedIds.contains(was))) {
            fail('tab ${t.tab}: known applied, no notice, not saved');
          }
          row('known, gone');
        } else if (lost && endSent) {
          row('S5');
        } else {
          row(endSent ? 'S5' : 'S1');
          if (!_full(all)) own.add([null, s.points, s.done, all]);
        }
        continue;
      }
      final a = room.counts[id]!, k = s.points.length ~/ 2;
      final cut = room.cutIds.contains(id);
      if (!cut) expect(a, k, reason: 'whole');
      row(!endSent ? 'S2' : cut ? 'S4' : 'S3');
      final kept = [
        for (final e in es)
          if (!lost || e.sent == null) e,
      ];
      final keptExact = [for (final e in kept) ...e.exact];
      if (a < k) {
        final e = splitErased(s.parts, exact, s.points, a);
        if (!(lost && endSent) && !e.secondWhole) {
          own.add([null, s.points.sublist(2 * (a - 1)), s.done, e.second]);
        }
        final m = splitErased(_union(kept), keptExact, s.points, a);
        mine[id] = m.firstWhole || m.first.isNotEmpty && e.firstWhole
            ? null
            : m.first;
      } else {
        if (visible.drawing == local) {
          own.add([null, s.points.sublist(2 * (a - 1)), false, const <int>[]]);
        }
        mine[id] = keptExact.isNotEmpty && _full(all)
            ? null
            : unionRuns(
                _union(kept),
                roundOut(keptExact, lineLength(s.points)),
              );
      }
    }
    for (final MapEntry(:key, value: es) in _erasures.entries) {
      final id = key < 0
          ? _idOf(~key)
          : ended
          ? null
          : key;
      removals(id, es);
      if (id == null) continue;
      final kept = es.where((e) => !lost || e.sent == null);
      mine[id] = kept.any((e) => e.whole) ? null : _union(kept);
    }

    List<int>? partsOf(Stroke s) {
      if (!mine.containsKey(s.number)) return s.parts;
      final runs = mine[s.number];
      final parts = runs == null ? null : unionRuns(s.parts, runs);
      return parts == null || _full(parts) ? null : parts;
    }

    expect(
      [
        for (final s in after.strokes) [s.number, s.points, s.done, s.parts],
      ],
      [
        for (final s in into.strokes)
          if (partsOf(s) case final parts?)
            [s.number, s.points, s.done, parts],
        ...own,
      ],
      reason: 'tab ${t.tab}, $returned, $how the notice at the loss',
    );
    expect(after.drawing == null, visible.drawing == null);

    // From here on: nothing was sent yet, and what is left is unsent.
    _erasures.clear();
    for (final s in into.strokes) {
      if (!mine.containsKey(s.number)) continue;
      final runs = mine[s.number];
      final rest = runs == null ? null : minusRuns(runs, s.parts);
      if (rest == null || rest.isNotEmpty) {
        _erasures[s.number!] = [
          Erasure(whole: rest == null, runs: rest ?? const []),
        ];
      }
    }
    for (final s in after.strokes) {
      if (s.local != null && s.parts.isNotEmpty) {
        _erasures[~s.local!] = [Erasure(runs: s.parts)];
      }
    }
    _log.clear();
    _startOf.clear();
    _endSent.clear();
    _endKnown.clear();
    _localOf.clear();
  }
}

void main() {
  test('emptyBoard and admittedBoard: no strokes; admission selects the own '
      'cursor color and Medium, drawing and the Medium eraser (FR-8, FR-12; '
      '003 FR-2, FR-24)', () {
    for (final b in [emptyBoard, admittedBoard(7)]) {
      expect(b.strokes, isEmpty);
      expect(b.drawing, isNull);
      expect(b.notice, isFalse);
      expect(b.tool, Tool.draw);
      expect(b.eraser, 12.0);
      expect(b.erase, isNull);
    }
    expect(eraserHits, [4.0, 12.0, 24.0]);
    expect(defaultEraserHit, 12.0);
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

    test('a start with an identity above the last is taken, gaps allowed '
        '(FR-29, 003 D4)', () {
      var b = applyStrokeMessage(admittedBoard(0), start(2, 3, 4, [1, 2]));
      b = drawn(b);
      b = applyStrokeMessage(b, start(7, 5, 8, [9, 9]));
      expect(b.strokes.map((s) => (s.number, s.local)), [
        (2, null),
        (7, null),
        (null, 0),
      ]);
    });

    test('a start at or below the last identity, or with missing fields, '
        'changes nothing (FR-29, 003 D4)', () {
      var b = applyStrokeMessage(admittedBoard(0), start(2, 3, 4, [1, 2]));
      b = applyStrokeMessage(b, start(5, 3, 4, [1, 2]));
      for (final m in [
        start(5, 3, 4, [1, 2]),
        start(4, 3, 4, [1, 2]),
        start(0, 3, 4, [1, 2]),
        start(6, 3, 4, []),
        start(6, 3, 4, [1, 2, 3]),
        Message(type: MessageType.START, stroke: 6, color: 3, points: [1, 2]),
        Message(type: MessageType.START, stroke: 6, width: 4, points: [1, 2]),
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

    test('points and end find strokes by identity, with gaps (FR-29, 003 '
        'D4)', () {
      var b = applyStrokeMessage(admittedBoard(0), start(2, 3, 4, [1, 2]));
      b = applyStrokeMessage(b, start(5, 3, 4, [7, 7]));
      for (final m in [
        pointsMsg(0, [3, 4]),
        pointsMsg(3, [3, 4]),
        end(1),
        end(4),
      ]) {
        expect(identical(applyStrokeMessage(b, m), b), isTrue);
      }
      b = applyStrokeMessage(b, pointsMsg(5, [8, 8]));
      b = applyStrokeMessage(b, pointsMsg(2, [3, 4]));
      b = applyStrokeMessage(b, end(2));
      expect(view(b), [
        [
          2,
          null,
          3,
          4.0,
          [1.0, 2.0, 3.0, 4.0],
          true,
        ],
        [
          5,
          null,
          3,
          4.0,
          [7.0, 7.0, 8.0, 8.0],
          false,
        ],
      ]);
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

    test('accepted numbers the own stroke being answered with an identity '
        'above the last, gaps allowed (D3, FR-18, FR-28, 003 D4; 004 D6: '
        'through answerStroke)', () {
      final two = drawn(drawn(admittedBoard(2)));
      final b = answerStroke(two, 0, 0);
      expect(b.strokes.map((s) => (s.number, s.local)), [(0, 0), (null, 1)]);
      final gap = answerStroke(b, 1, 4);
      expect(gap.strokes.map((s) => (s.number, s.local)), [(0, 0), (4, 1)]);
      final skip = answerStroke(two, 0, 3);
      expect(skip.strokes.map((s) => (s.number, s.local)), [(3, 0), (null, 1)]);
      final none = finished(1);
      expect(identical(answerStroke(none, 0, 1), none), isTrue);
      expect(identical(answerStroke(gap, 2, 5), gap), isTrue);
      // An identity at or below the last numbered one never numbers it.
      final low = answerStroke(drawn(finished(3)), 0, 2);
      expect(low.strokes.map((s) => s.number), [0, 1, 2, null]);
    });

    test('accepted for an own stroke already erased changes nothing on the '
        'board; the next accepted goes to the next own stroke (FR-13, FR-28, '
        '003 D4; 004 D6)', () {
      var b = drawn(drawn(admittedBoard(2)));
      b = removeLocally(b, [b.strokes.first]);
      b = applyStrokeMessage(b, start(0, 5, 4, [9, 9]));
      final a = answerStroke(b, 0, 1);
      expect(a.strokes, b.strokes);
      final c = answerStroke(a, 1, 2);
      expect(c.strokes.map((s) => (s.number, s.local)), [(0, null), (2, 1)]);
    });

    test('refused for an own stroke already erased shows the notice (FR-13, '
        '002 FR-24; 004 D6)', () {
      var b = drawn(drawn(admittedBoard(2)));
      b = removeLocally(b, [b.strokes.first]);
      final r = answerStroke(b, 0, null);
      expect(r.notice, isTrue);
      expect(r.strokes, b.strokes);
      final c = answerStroke(r, 1, 0);
      expect(c.strokes.map((s) => (s.number, s.local)), [(0, 1)]);
    });

    test('accepted while the own stroke is in progress: it keeps growing '
        '(FR-2)', () {
      var b = pressStroke(admittedBoard(2), const Offset(1, 1), 0).board;
      b = answerStroke(b, 0, 0);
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

    test('refused removes the own stroke, even if ended, and shows the notice '
        '(FR-24; 004 D6)', () {
      var b = applyStrokeMessage(admittedBoard(2), start(0, 5, 4, [9, 9]));
      b = pressed(drawn(b));
      b = answerStroke(b, 0, null);
      expect(b.notice, isTrue);
      expect(b.strokes.map((s) => (s.number, s.local)), [(0, null), (null, 1)]);
      expect(b.drawing, 1);
      // Refusing the stroke in progress ends it there: the held button draws
      // nothing more (FR-28).
      b = answerStroke(b, 1, null);
      expect(b.strokes.map((s) => s.number), [0]);
      expect(b.drawing, isNull);
      final move = moveStroke(b, const Offset(5, 5), 100);
      expect(identical(move.board, b), isTrue);
      expect(move.send, isEmpty);
      expect(releaseStroke(b, const Offset(5, 5), 100).send, isEmpty);
    });

    test('applyStrokeMessage ignores accepted and refused: answers go through '
        'answerStroke (004 D6)', () {
      final b = finished(1);
      expect(identical(applyStrokeMessage(b, refused), b), isTrue);
      final d = drawn(b);
      expect(identical(applyStrokeMessage(d, accepted(1)), d), isTrue);
      expect(identical(applyStrokeMessage(d, refused), d), isTrue);
    });

    test('answerStroke moves a numbered own stroke right after the numbered '
        'strokes, even when it is not the oldest own one (004 D6, 002 '
        'FR-18)', () {
      var b = applyStrokeMessage(admittedBoard(2), start(0, 5, 4, [9, 9]));
      b = drawn(drawn(drawn(b))); // own 0, 1, 2
      final a = answerStroke(b, 1, 3);
      expect(a.strokes.map((s) => (s.number, s.local)), [
        (0, null),
        (3, 1),
        (null, 0),
        (null, 2),
      ]);
      final c = answerStroke(a, 2, 5);
      expect(c.strokes.map((s) => (s.number, s.local)), [
        (0, null),
        (3, 1),
        (5, 2),
        (null, 0),
      ]);
      expect(c.drawing, isNull);
      expect(c.notice, isFalse);
    });

    test('answerStroke refusal removes that own stroke wherever it is, shows '
        'the notice and clears drawing only for it; a stroke not on the board '
        'changes nothing but the notice (004 D6, FR-16; 002 FR-24)', () {
      var b = drawn(drawn(admittedBoard(2)));
      b = pressed(b); // own 0, 1 ended, 2 in progress
      final r = answerStroke(b, 1, null);
      expect(r.strokes.map((s) => s.local), [0, 2]);
      expect(r.notice, isTrue);
      expect(r.drawing, 2);
      final gone = answerStroke(r, 1, null);
      expect(gone.strokes, r.strokes);
      expect(gone.drawing, 2);
      expect(b.notice, isFalse);
      final off = answerStroke(b, 7, null);
      expect(off.notice, isTrue);
      expect(off.strokes, b.strokes);
      expect(off.drawing, 2);
      expect(identical(answerStroke(r, 7, 4), r), isTrue);
    });

    test('erase removes the named strokes by identity and keeps the order of '
        'the rest; unknown names are ignored (FR-14, FR-16, FR-29)', () {
      var b = finished(4);
      b = applyStrokeMessage(b, start(6, 3, 4, [5, 5]));
      b = applyStrokeMessage(b, end(6));
      b = drawn(b);
      final e = applyStrokeMessage(b, erase([6, 1, 9]));
      expect(e.strokes.map((s) => (s.number, s.local)), [
        (0, null),
        (2, null),
        (3, null),
        (null, 0),
      ]);
      expect(e.notice, isFalse);
      // Later messages for the remaining ones still find them by identity.
      final p = answerStroke(
        applyStrokeMessage(e, start(7, 1, 4, [1, 1])),
        0,
        8,
      );
      expect(p.strokes.map((s) => s.number), [0, 2, 3, 7, 8]);
      for (final m in [
        erase([1, 6]),
        erase([5]),
        erase([]),
        Message(type: MessageType.ERASE),
      ]) {
        expect(identical(applyStrokeMessage(e, m), e), isTrue);
      }
    });

    test('erase hides the notice only when the board is left below 500 '
        'strokes (FR-18, FR-19)', () {
      Board noticed(Board b) => pressStroke(b, const Offset(1, 1), 0).board;
      final full = noticed(finished(500));
      expect(full.notice, isTrue);
      final hidden = applyStrokeMessage(full, erase([0]));
      expect(strokeCount(hidden), 499);
      expect(hidden.notice, isFalse);
      // 501 on the board (a stroke in progress from someone else).
      final over = noticed(
        applyStrokeMessage(finished(500), start(500, 0, 4, [1, 1])),
      );
      expect(over.notice, isTrue);
      final still = applyStrokeMessage(over, erase([3]));
      expect(strokeCount(still), 500);
      expect(still.notice, isTrue);
      expect(applyStrokeMessage(still, erase([4, 5])).notice, isFalse);
      // A refused stroke's notice with fewer than 500 on the board stays until
      // an erase removes something (FR-19, Q18).
      final refusedNotice = answerStroke(drawn(finished(3)), 0, null);
      expect(refusedNotice.notice, isTrue);
      expect(
        identical(applyStrokeMessage(refusedNotice, erase([7])), refusedNotice),
        isTrue,
      );
      expect(applyStrokeMessage(refusedNotice, erase([1])).notice, isFalse);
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

  group('second parts (004 FR-8, FR-14, D7)', () {
    /// A board whose numbered stroke 7 is followed by the own second part 1
    /// in progress, at [points] with [before] points in the first part;
    /// [unstarted]: its start is not made yet.
    Board part(
      List<double> points, {
      int before = 0,
      bool unstarted = true,
      double lengthBefore = 0,
    }) => (
          strokes: [
            (
              number: 7,
              local: null,
              color: 2,
              width: 4,
              points: const [0, 0, 5, 5],
              done: true,
              before: 0,
              parts: const [],
              exact: null,
              lengthBefore: 0,
            ),
            (
              number: null,
              local: 1,
              color: 2,
              width: 8,
              points: points,
              done: false,
              before: before,
              parts: const [],
              exact: null,
              lengthBefore: lengthBefore,
            ),
          ],
          drawing: 1,
          lastPointMs: 0,
          nextLocal: 2,
          color: 6,
          width: 2,
          notice: false,
          tool: Tool.draw,
          eraser: defaultEraserHit,
          erase: null,
          unstarted: unstarted ? 1 : null,
          unsure: const {},
        );

    test('new strokes have before 0, from a press and from the server', () {
      final b = pressStroke(admittedBoard(1), Offset.zero, 0).board;
      expect(b.strokes.single.before, 0);
      expect(b.unstarted, isNull);
      expect(finished(1).strokes.single.before, 0);
      expect(admittedBoard(1).unstarted, isNull);
      expect(emptyBoard.unstarted, isNull);
    });

    test('a second part ends where 500 points across both parts end: before '
        '+ its points reaching 500 (FR-8)', () {
      // 497 earlier + 2 here: the next point is the 500th.
      var r = moveStroke(
        part([5, 5, 6, 6], before: 497, unstarted: false),
        const Offset(7, 7),
        16,
      );
      expect(wire(r.send), [
        pointsWire([7, 7]),
        endWire,
      ]);
      expect(r.board.drawing, isNull);
      expect(r.board.strokes.last.done, isTrue);
      // 496 earlier: the stroke goes on.
      r = moveStroke(
        part([5, 5, 6, 6], before: 496, unstarted: false),
        const Offset(7, 7),
        16,
      );
      expect(wire(r.send), [
        pointsWire([7, 7]),
      ]);
      expect(r.board.drawing, 1);
      // A release that gives the 500th point ends it once.
      r = releaseStroke(
        part([5, 5, 6, 6], before: 497, unstarted: false),
        const Offset(7, 7),
        16,
      );
      expect(wire(r.send), [
        pointsWire([7, 7]),
        endWire,
      ]);
      expect(r.board.strokes.last.before, 497);
    });

    test('unstarted: a move within 16 ms records nothing; the first new point '
        'emits start at the part\'s point, in its color and width, then '
        'points (D7)', () {
      expect(wire(moveStroke(part([5, 5]), const Offset(9, 9), 15).send), []);
      final r = moveStroke(part([5, 5]), const Offset(9, 9), 16);
      expect(wire(r.send), [
        startWire(2, 8, [5, 5]),
        pointsWire([9, 9]),
      ]);
      expect(r.board.unstarted, isNull);
      expect(r.board.drawing, 1);
      expect(view(r.board).last, [
        null,
        1,
        2,
        8.0,
        [5, 5, 9, 9],
        false,
      ]);
      final e = releaseStroke(r.board, null, 30);
      expect(wire(e.send), [endWire]);
      expect(e.board.strokes.last.done, isTrue);
    });

    test('unstarted: a release with a new point emits start, points and end; '
        'the 500th point as the first new one too', () {
      var r = releaseStroke(part([5, 5]), const Offset(9, 9), 3);
      expect(wire(r.send), [
        startWire(2, 8, [5, 5]),
        pointsWire([9, 9]),
        endWire,
      ]);
      expect(r.board.unstarted, isNull);
      expect(r.board.drawing, isNull);
      expect(r.board.strokes.last.done, isTrue);
      r = moveStroke(part([5, 5], before: 498), const Offset(9, 9), 16);
      expect(wire(r.send), [
        startWire(2, 8, [5, 5]),
        pointsWire([9, 9]),
        endWire,
      ]);
      expect(r.board.unstarted, isNull);
      expect(r.board.drawing, isNull);
    });

    test('unstarted: a release with no new point, or leaving the board, '
        'removes the one-point part and emits nothing (FR-14)', () {
      for (final r in [
        releaseStroke(part([5, 5]), null, 30),
        releaseStroke(part([5, 5]), const Offset(5, 5), 30),
        releaseStroke(part([5, 5]), const Offset(5.04, 5), 30),
        moveStroke(part([5, 5]), null, 30),
      ]) {
        expect(r.send, isEmpty);
        expect(view(r.board), [
          [
            7,
            null,
            2,
            4.0,
            [0, 0, 5, 5],
            true,
          ],
        ]);
        expect(r.board.drawing, isNull);
        expect(r.board.unstarted, isNull);
        expect(r.board.nextLocal, 2);
      }
      final e = endOwnStroke(part([5, 5]));
      expect(e.strokes, hasLength(1));
      expect(e.unstarted, isNull);
      expect(e.drawing, isNull);
    });

    test('005 FR-30: a second part counts the line drawn since the press '
        'with lengthBefore; the cap comes before the 500-point rule', () {
      // 9,980 px before + 10 here: (20, 0) makes exactly 10,000 and is the
      // 500th point, so it is recorded and ends the stroke.
      var r = moveStroke(
        part(
          [0, 0, 10, 0],
          before: 497,
          unstarted: false,
          lengthBefore: 9980,
        ),
        const Offset(20, 0),
        16,
      );
      expect(wire(r.send), [
        pointsWire([20, 0]),
        endWire,
      ]);
      // (20.1, 0) would pass 10,000: the stroke ends at its previous point,
      // without the point, before the 500-point rule.
      r = moveStroke(
        part(
          [0, 0, 10, 0],
          before: 497,
          unstarted: false,
          lengthBefore: 9980,
        ),
        const Offset(20.1, 0),
        16,
      );
      expect(wire(r.send), [endWire]);
      expect(r.board.drawing, isNull);
      expect(r.board.strokes.last.points, [0, 0, 10, 0]);
      expect(r.board.strokes.last.done, isTrue);
      // An unstarted part whose first new point would pass it: removed, no
      // start, nothing sent (as with no new point, 004 FR-14).
      r = moveStroke(
        part([5, 5], lengthBefore: 9999),
        const Offset(7, 5),
        16,
      );
      expect(r.send, isEmpty);
      expect(r.board.strokes, hasLength(1));
      expect(r.board.drawing, isNull);
      expect(r.board.unstarted, isNull);
      r = moveStroke(
        part([5, 5], lengthBefore: 9998),
        const Offset(7, 5),
        16,
      );
      expect(wire(r.send), [
        startWire(2, 8, [5, 5]),
        pointsWire([7, 5]),
      ]);
    });

    test('a started second part ends as any stroke: release at its last '
        'point sends only the end', () {
      final r = releaseStroke(
        part([5, 5, 6, 6], unstarted: false),
        const Offset(6, 6),
        30,
      );
      expect(wire(r.send), [endWire]);
      expect(r.board.strokes, hasLength(2));
    });
  });

  test('withSelection changes only the selection given and selects drawing '
      '(FR-9, FR-13; 003 FR-4, FR-25)', () {
    final b = (
      strokes: pressed(admittedBoard(1)).strokes,
      drawing: 0,
      lastPointMs: 7,
      nextLocal: 1,
      color: 1,
      width: 4.0,
      notice: true,
      tool: Tool.strokeErase,
      eraser: 24.0,
      erase: null,
      unstarted: null,
      unsure: const <int>{},
    );
    final c = withSelection(b, color: 9);
    expect((c.color, c.width), (9, 4.0));
    expect(c.tool, Tool.draw);
    final w = withSelection(c, width: 8);
    expect((w.color, w.width), (9, 8.0));
    expect(
      (w.strokes, w.drawing, w.lastPointMs, w.nextLocal, w.notice),
      (b.strokes, 0, 7, 1, true),
    );
    expect((w.tool, w.eraser), (Tool.draw, 24.0));
    // The color or width already selected still selects drawing (FR-4).
    final same = withSelection(selectTool(w, Tool.erase), color: 9);
    expect((same.tool, same.color, same.width), (Tool.draw, 9, 8.0));
  });

  test('withEraser sets the eraser size, kept across tools; an erase in '
      'progress keeps its own size (003 FR-25; 005 FR-27 for the toggle)', () {
    final b = selectTool(admittedBoard(1), Tool.erase);
    expect((b.tool, b.eraser), (Tool.erase, 12.0));
    final large = withEraser(b, hit: 24);
    expect((large.tool, large.eraser), (Tool.erase, 24.0));
    final drawing = selectTool(large, Tool.erase);
    expect((drawing.tool, drawing.eraser), (Tool.draw, 24.0));
    expect(selectTool(drawing, Tool.erase).eraser, 24.0);
    final held = pressBoard(large, const Offset(5, 5), 0).board;
    final small = withEraser(held, hit: 4);
    expect(small.eraser, 4.0);
    expect(small.erase, (at: const Offset(5, 5), hit: 24.0, tool: Tool.erase));
    expect((small.color, small.width), (1, 4.0));
    expect(small.strokes, isEmpty);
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
    b = answerStroke(b, 0, 3);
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

  group('board gestures (003)', () {
    List<int?> numbers(Board b) => [for (final s in b.strokes) s.number];
    List<int?> removed(BoardStep r) => [for (final s in r.removed) s.number];

    test('with drawing selected, press, move and release draw as spec 002 '
        '(FR-5)', () {
      final b = admittedBoard(3);
      final p = pressBoard(b, const Offset(1, 1), 0);
      final s = pressStroke(b, const Offset(1, 1), 0);
      expect(view(p.board), view(s.board));
      expect(p.board.drawing, s.board.drawing);
      expect(wire(p.send), wire(s.send));
      expect(p.removed, isEmpty);
      final m = moveBoard(p.board, const Offset(2, 2), 16);
      expect(wire(m.send), [
        pointsWire([2, 2]),
      ]);
      final r = releaseBoard(m.board, null, 20);
      expect(wire(r.send), [endWire]);
      expect(r.board.drawing, isNull);
      expect(r.removed, isEmpty);
    });

    test('a press while erasing removes every finished stroke it touches, '
        'stacked ones too, own unanswered ones too, never one in progress; '
        'it starts no stroke and sends nothing (FR-7, FR-10)', () {
      var b = boardWith([
        [50, 50],
        [0, 0, 100, 100],
        [300, 300],
        [50, 0, 50, 100],
      ]);
      b = applyStrokeMessage(b, start(4, 0, 4, [50, 50])); // in progress
      b = drawn(b); // own, unanswered, at (1, 1)
      b = releaseStroke(
        pressStroke(b, const Offset(50, 52), 0).board,
        null,
        0,
      ).board; // own, unanswered, at (50, 52)
      final r = pressBoard(erasingWith(b), const Offset(50, 50), 0);
      expect(removed(r), [0, 1, 3, null]);
      expect(r.removed.last.local, 1);
      expect(numbers(r.board), [2, 4, null]);
      expect(r.board.strokes.last.local, 0);
      expect(r.send, isEmpty);
      expect(r.board.drawing, isNull);
      expect(r.board.nextLocal, 2);
      expect(
        r.board.erase,
        (at: const Offset(50, 50), hit: 12.0, tool: Tool.strokeErase),
      );
    });

    test('a press with nothing in reach removes nothing; the erase is in '
        'progress (edge case)', () {
      final b = erasingWith(
        boardWith([
          [100, 100],
        ]),
      );
      final r = pressBoard(b, const Offset(10, 10), 0);
      expect(r.removed, isEmpty);
      expect(r.send, isEmpty);
      expect(r.board.strokes, b.strokes);
      expect(
        r.board.erase,
        (at: const Offset(10, 10), hit: 12.0, tool: Tool.strokeErase),
      );
    });

    test('a press while erasing in a full room erases and never shows the '
        'notice (FR-5)', () {
      final full = erasingWith(
        boardWith([
          for (var i = 0; i < 500; i++) [i * 100.0, 0],
        ]),
      );
      final none = pressBoard(full, const Offset(50, 50), 0);
      expect(none.board.notice, isFalse);
      expect(none.send, isEmpty);
      final one = pressBoard(full, const Offset(200, 0), 0);
      expect(removed(one), [2]);
      expect(strokeCount(one.board), 499);
      expect(one.board.notice, isFalse);
    });

    test('a drag joins positions with straight lines: a fast move erases '
        'both strokes it passes, removed in board order (FR-8, eraser '
        'path)', () {
      final b = erasingWith(
        boardWith([
          [300, 100],
          [100, 100],
          [200, 300],
        ]),
      );
      final p = pressBoard(b, const Offset(0, 100), 0);
      expect(p.removed, isEmpty);
      final m = moveBoard(p.board, const Offset(400, 100), 5);
      expect(removed(m), [0, 1]);
      expect(numbers(m.board), [2]);
      expect(m.board.erase!.at, const Offset(400, 100));
      expect(m.send, isEmpty);
      // The next part starts where the last one ended.
      final back = moveBoard(m.board, const Offset(200, 300), 10);
      expect(removed(back), [2]);
      expect(back.board.strokes, isEmpty);
    });

    for (final hit in eraserHits) {
      for (final w in [2.0, 8.0]) {
        test('eraser $hit, stroke width $w: touched at exactly hit + width/2, '
            'not 0.1 beyond (FR-26)', () {
          final reach = hit + w / 2;
          final b = erasingWith(
            boardWith([
              [100, 100],
              [100, 300, 300, 300],
            ], w: w),
            hit,
          );
          final at = pressBoard(b, Offset(100 + reach, 100), 0);
          expect(removed(at), [0]);
          final beyond = pressBoard(b, Offset(100 + reach + 0.1, 100), 0);
          expect(beyond.removed, isEmpty);
          final seg = pressBoard(b, Offset(200, 300 - reach), 0);
          expect(removed(seg), [1]);
          final segBeyond = pressBoard(b, Offset(200, 300 - reach - 0.1), 0);
          expect(segBeyond.removed, isEmpty);
        });
      }
    }

    test('an erase keeps the size it started with; the new size applies to '
        'the next erase (FR-25)', () {
      final b = boardWith([
        [100, 100],
        [100, 300],
      ]);
      var r = pressBoard(erasingWith(b), const Offset(0, 0), 0);
      final small = withEraser(r.board, hit: 4);
      r = moveBoard(small, const Offset(100 + 14, 100), 5);
      expect(removed(r), [0]);
      r = releaseBoard(r.board, null, 10);
      expect(r.board.erase, isNull);
      final next = pressBoard(r.board, const Offset(100 + 14, 300), 20);
      expect(next.removed, isEmpty);
      expect(next.board.erase!.hit, 4.0);
      expect(removed(pressBoard(r.board, const Offset(100 + 6, 300), 20)), [1]);
    });

    test('moving off the board ends the erase; moving back with the button '
        'held, and releasing, erase nothing until a new press (FR-9)', () {
      final b = erasingWith(
        boardWith([
          [100, 100],
        ]),
      );
      final p = pressBoard(b, const Offset(0, 0), 0);
      final off = moveBoard(p.board, null, 5);
      expect(off.board.erase, isNull);
      expect(off.removed, isEmpty);
      expect(off.board.strokes, b.strokes);
      final back = moveBoard(off.board, const Offset(100, 100), 10);
      expect(identical(back.board, off.board), isTrue);
      expect(back.removed, isEmpty);
      final up = releaseBoard(off.board, const Offset(100, 100), 15);
      expect(identical(up.board, off.board), isTrue);
      expect(removed(pressBoard(up.board, const Offset(100, 100), 20)), [0]);
    });

    test('the release position adds nothing to the eraser path; release '
        'ends the erase (FR-9, eraser path)', () {
      final b = erasingWith(
        boardWith([
          [100, 100],
        ]),
      );
      final p = pressBoard(b, const Offset(0, 0), 0);
      final r = releaseBoard(p.board, const Offset(100, 100), 5);
      expect(r.removed, isEmpty);
      expect(r.send, isEmpty);
      expect(r.board.strokes, b.strokes);
      expect(r.board.erase, isNull);
    });

    test('a stroke that finishes under a part of the path already passed '
        'stays until the eraser passes over it again (FR-8, FR-10, Q14)', () {
      var b = erasingWith(
        applyStrokeMessage(admittedBoard(0), start(0, 0, 4, [100, 100])),
      );
      var r = pressBoard(b, const Offset(100, 100), 0);
      expect(r.removed, isEmpty);
      r = moveBoard(r.board, const Offset(500, 500), 5);
      expect(r.removed, isEmpty);
      b = applyStrokeMessage(r.board, end(0));
      r = moveBoard(b, const Offset(600, 600), 10);
      expect(r.removed, isEmpty);
      r = moveBoard(r.board, const Offset(100, 100), 15);
      expect(removed(r), [0]);
    });

    test('a tool change mid-stroke continues the stroke; the next press '
        'erases (FR-6)', () {
      final b = boardWith([
        [300, 300],
      ]);
      var r = pressBoard(b, const Offset(1, 1), 0);
      final switched = selectTool(r.board, Tool.strokeErase);
      r = moveBoard(switched, const Offset(300, 300), 16);
      expect(wire(r.send), [
        pointsWire([300, 300]),
      ]);
      expect(r.removed, isEmpty);
      r = releaseBoard(r.board, null, 20);
      expect(wire(r.send), [endWire]);
      r = pressBoard(r.board, const Offset(300, 300), 30);
      expect(r.send, isEmpty);
      expect(removed(r), [0, null]);
    });

    test('a tool change mid-erase continues the erase; the next press draws '
        '(FR-4, FR-6)', () {
      final b = erasingWith(
        boardWith([
          [100, 100],
          [200, 100],
        ]),
      );
      for (final change in [
        (Board b) => withSelection(b, color: 3),
        (Board b) => selectTool(b, Tool.strokeErase),
      ]) {
        var r = pressBoard(b, const Offset(0, 100), 0);
        final switched = change(r.board);
        expect(switched.tool, Tool.draw);
        r = moveBoard(switched, const Offset(100, 100), 5);
        expect(removed(r), [0]);
        expect(r.send, isEmpty);
        r = releaseBoard(r.board, const Offset(200, 100), 10);
        expect(numbers(r.board), [1]);
        r = pressBoard(r.board, const Offset(200, 100), 20);
        expect(r.removed, isEmpty);
        expect(r.send.single.type, MessageType.START);
      }
    });

    test('a second press during a stroke or an erase is ignored (FR-6)', () {
      final b = boardWith([
        [100, 100],
      ]);
      final drawing = pressBoard(b, const Offset(1, 1), 0).board;
      final d2 = pressBoard(
        selectTool(drawing, Tool.strokeErase),
        const Offset(100, 100),
        5,
      );
      expect(d2.removed, isEmpty);
      expect(d2.send, isEmpty);
      expect(d2.board.erase, isNull);
      final erasing = pressBoard(erasingWith(b), const Offset(0, 0), 0).board;
      final e2 = pressBoard(erasing, const Offset(100, 100), 5);
      expect(identical(e2.board, erasing), isTrue);
      expect(e2.removed, isEmpty);
      final e3 = pressBoard(
        selectTool(erasing, Tool.strokeErase),
        const Offset(5, 5),
        5,
      );
      expect(e3.send, isEmpty);
      expect(e3.board.drawing, isNull);
    });

    test('a move or release with nothing in progress does nothing', () {
      final b = erasingWith(
        boardWith([
          [100, 100],
        ]),
      );
      for (final r in [
        moveBoard(b, const Offset(100, 100), 0),
        releaseBoard(b, const Offset(100, 100), 0),
      ]) {
        expect(identical(r.board, b), isTrue);
        expect(r.send, isEmpty);
        expect(r.removed, isEmpty);
      }
    });

    test('an own erase hides the notice only when it leaves the board below '
        '500 strokes; an erase that removes nothing keeps it (FR-19)', () {
      var b = boardWith([
        for (var i = 0; i < 500; i++) [i * 100.0, 0],
      ]);
      b = applyStrokeMessage(b, start(500, 0, 4, [5, 5000])); // in progress
      b = pressBoard(b, const Offset(1, 1), 0).board;
      expect(b.notice, isTrue);
      b = selectTool(b, Tool.strokeErase);
      var r = pressBoard(b, const Offset(0, 0), 0);
      expect(removed(r), [0]);
      expect(strokeCount(r.board), 500);
      expect(r.board.notice, isTrue);
      r = moveBoard(r.board, const Offset(0, 50), 5);
      expect(r.board.notice, isTrue);
      r = moveBoard(r.board, const Offset(100, 10), 10);
      expect(removed(r), [1]);
      expect(r.board.notice, isFalse);
      // A refused stroke's notice with fewer than 500 on the board (Q18).
      final refusedNotice = erasingWith(
        answerStroke(
          drawn(
            boardWith([
              [100, 100],
            ]),
          ),
          0,
          null,
        ),
      );
      expect(refusedNotice.notice, isTrue);
      expect(
        pressBoard(refusedNotice, const Offset(0, 300), 0).board.notice,
        isTrue,
      );
      expect(
        pressBoard(refusedNotice, const Offset(100, 100), 0).board.notice,
        isFalse,
      );
    });

    test('starting a stroke hides the notice (FR-31); a press that starts '
        'none keeps it (002 FR-23)', () {
      final b = answerStroke(drawn(finished(3)), 0, null);
      expect(b.notice, isTrue);
      final r = pressStroke(b, const Offset(5, 5), 0);
      expect(r.send.single.type, MessageType.START);
      expect(r.board.notice, isFalse);
      expect(pressBoard(b, const Offset(5, 5), 0).board.notice, isFalse);
      final full = pressStroke(finished(500), const Offset(1, 1), 0).board;
      expect(pressStroke(full, const Offset(1, 1), 0).board.notice, isTrue);
    });

    test('endErase ends the erase in progress and keeps every stroke '
        '(FR-9)', () {
      final b = erasingWith(
        boardWith([
          [100, 100],
        ]),
      );
      final p = pressBoard(b, Offset.zero, 0).board;
      final e = endErase(p);
      expect(e.erase, isNull);
      expect(e.strokes, b.strokes);
      expect(e.tool, Tool.strokeErase);
      expect(identical(endErase(e), e), isTrue);
      expect(moveBoard(e, const Offset(100, 100), 5).removed, isEmpty);
    });

    test('erasingGesture: the current or next gesture erases (Definitions: '
        'over the board for erasing)', () {
      final b = admittedBoard(0);
      expect(erasingGesture(b), isFalse);
      for (final t in [Tool.erase, Tool.strokeErase]) {
        expect(erasingGesture(selectTool(b, t)), isTrue);
        final drawing = pressBoard(b, Offset.zero, 0).board;
        expect(erasingGesture(selectTool(drawing, t)), isFalse);
        final erasing = pressBoard(erasingWith(b, 12, t), Offset.zero, 0).board;
        expect(erasingGesture(selectTool(erasing, t)), isTrue);
      }
    });
  });

  group('touches (Definitions: touches, FR-26)', () {
    test('a one-point stroke: by a point and by a segment, inclusive', () {
      final s = strokeOf([0, 0], 4); // reach 12 + 2
      expect(touches(const Offset(14, 0), const Offset(14, 0), 12, s), isTrue);
      expect(
        touches(const Offset(14.1, 0), const Offset(14.1, 0), 12, s),
        isFalse,
      );
      expect(
        touches(const Offset(14, -50), const Offset(14, 50), 12, s),
        isTrue,
      );
      expect(
        touches(const Offset(-50, 14.1), const Offset(50, 14.1), 12, s),
        isFalse,
      );
      expect(touches(const Offset(-50, 0), const Offset(50, 0), 4, s), isTrue);
    });

    test('parallel segments, and past a round end', () {
      final s = strokeOf([0, 0, 100, 0], 4);
      expect(
        touches(const Offset(0, 14), const Offset(100, 14), 12, s),
        isTrue,
      );
      expect(
        touches(const Offset(0, 14.1), const Offset(100, 14.1), 12, s),
        isFalse,
      );
      expect(
        touches(const Offset(114, 0), const Offset(200, 0), 12, s),
        isTrue,
      );
      expect(
        touches(const Offset(114.1, 0), const Offset(200, 0), 12, s),
        isFalse,
      );
      expect(
        touches(const Offset(-14, 0), const Offset(-14, 0), 12, s),
        isTrue,
      );
    });

    test('crossing segments far from every end point', () {
      final s = strokeOf([0, 0, 1000, 0], 2);
      expect(
        touches(const Offset(500, -500), const Offset(500, 500), 4, s),
        isTrue,
      );
      expect(
        touches(const Offset(-500, 500), const Offset(1500, -500), 4, s),
        isTrue,
      );
      expect(
        touches(const Offset(500, 6), const Offset(500, 500), 4, s),
        isFalse,
      );
    });

    test('degenerate: an eraser point on a segment, a stroke of repeated '
        'points', () {
      final s = strokeOf([0, 0, 100, 0], 4);
      expect(
        touches(const Offset(50, 14), const Offset(50, 14), 12, s),
        isTrue,
      );
      expect(
        touches(const Offset(50, 14.1), const Offset(50, 14.1), 12, s),
        isFalse,
      );
      final dot = strokeOf([5, 5, 5, 5, 5, 5], 8); // reach 4 + 4
      expect(touches(const Offset(13, 5), const Offset(13, 5), 4, dot), isTrue);
      expect(
        touches(const Offset(13.1, 5), const Offset(13.1, 5), 4, dot),
        isFalse,
      );
    });

    test('any segment of a stroke counts', () {
      final s = strokeOf([0, 0, 100, 0, 100, 100, 0, 100], 4);
      expect(
        touches(const Offset(114, 50), const Offset(114, 50), 12, s),
        isTrue,
      );
      expect(
        touches(const Offset(114.1, 50), const Offset(114.1, 50), 12, s),
        isFalse,
      );
      expect(
        touches(const Offset(50, 86), const Offset(50, 86), 12, s),
        isTrue,
      );
      expect(
        touches(const Offset(50, 50), const Offset(50, 50), 12, s),
        isFalse,
      );
      expect(
        touches(const Offset(-200, 114), const Offset(300, 114), 12, s),
        isTrue,
      );
    });
  });

  test('strokeBounds: the points\' box inflated by half the width (D7)', () {
    expect(
      strokeBounds(strokeOf([10, 20, 30, 5, 15, 40], 4)),
      const Rect.fromLTRB(8, 3, 32, 42),
    );
    expect(strokeBounds(strokeOf([5, 5], 8)), const Rect.fromLTRB(1, 1, 9, 9));
  });

  test('samePicture: color, width and points by value; nothing else shows '
      '(004 D14)', () {
    final a = strokeOf([1, 2, 3, 4], 4);
    Stroke like({
      int? number = 7,
      int? local,
      int? color,
      double width = 4,
      List<double> points = const [1, 2, 3, 4],
      bool done = true,
      int before = 0,
      List<int> parts = const [],
      List<Span>? exact,
      double lengthBefore = 0,
    }) => (
      number: number,
      local: local,
      color: color ?? a.color,
      width: width,
      points: points,
      done: done,
      before: before,
      parts: parts,
      exact: exact,
      lengthBefore: lengthBefore,
    );

    expect(samePicture(a, a), isTrue);
    expect(samePicture(a, like(points: a.points)), isTrue);
    expect(samePicture(a, like(points: [1, 2, 3, 4])), isTrue);
    expect(samePicture(like(), like(number: null)), isTrue);
    expect(samePicture(like(), like(local: 3)), isTrue);
    expect(samePicture(like(), like(done: false)), isTrue);
    expect(samePicture(like(), like(before: 9)), isTrue);
    expect(samePicture(like(), like(lengthBefore: 9)), isTrue);
    // 005: erased parts and exact spans show (D12, FR-2).
    expect(samePicture(like(parts: [1, 2]), like(parts: [1, 2])), isTrue);
    expect(samePicture(like(), like(exact: const [])), isTrue);
    expect(samePicture(like(parts: [1, 2]), like(parts: [1, 3])), isFalse);
    expect(samePicture(like(), like(parts: [1, 2])), isFalse);
    expect(
      samePicture(
        like(exact: [(from: 1, to: 2)]),
        like(exact: [(from: 1, to: 2)]),
      ),
      isTrue,
    );
    expect(samePicture(like(), like(exact: [(from: 1, to: 2)])), isFalse);

    expect(samePicture(a, like(color: a.color + 1)), isFalse);
    expect(samePicture(a, like(width: 8)), isFalse);
    expect(samePicture(a, like(points: [1, 2])), isFalse);
    expect(samePicture(a, like(points: [1, 2, 3, 4, 5, 6])), isFalse);
    for (var i = 0; i < 4; i++) {
      final p = [...a.points];
      p[i] += 0.1;
      expect(samePicture(a, like(points: p)), isFalse, reason: 'number $i');
    }
  });

  test('planCache: append, removal, both, unchanged; null on a mismatch '
      '(D7)', () {
    // As [removed, kept] so the lists compare by content.
    List<Object>? p(List<int> c, List<int> pre) {
      final r = planCache(c, pre);
      return r == null ? null : [r.removed, r.kept];
    }

    expect(p([], [0, 1]), [<int>[], 0]);
    expect(p([0, 1], [0, 1, 2, 3]), [<int>[], 2]);
    expect(p([0, 1], [0, 1]), [<int>[], 2]);
    expect(p([0, 1, 2, 3], [0, 2, 3]), [
      [1],
      3,
    ]);
    expect(p([0, 1, 2], [0, 2, 5, 6]), [
      [1],
      2,
    ]);
    expect(p([0, 1], []), [
      [0, 1],
      0,
    ]);
    expect(p([0, 2], [0, 1, 2]), isNull);
    expect(p([2, 0], [0, 2]), isNull);
  });


  group('005: tools (FR-27, FR-29)', () {
    test('selectTool: every transition; switching erasers never passes '
        'through drawing; a color or width selects drawing; one size', () {
      final draw = admittedBoard(1);
      expect(draw.tool, Tool.draw);
      final erase = selectTool(draw, Tool.erase);
      final stroke = selectTool(draw, Tool.strokeErase);
      expect(erase.tool, Tool.erase);
      expect(stroke.tool, Tool.strokeErase);
      expect(selectTool(erase, Tool.erase).tool, Tool.draw);
      expect(selectTool(erase, Tool.strokeErase).tool, Tool.strokeErase);
      expect(selectTool(stroke, Tool.erase).tool, Tool.erase);
      expect(selectTool(stroke, Tool.strokeErase).tool, Tool.draw);
      for (final b in [erase, stroke]) {
        expect(withSelection(b, color: 1).tool, Tool.draw);
        expect(withSelection(b, width: 4).tool, Tool.draw);
      }
      // One size for both erasers (FR-29).
      final large = withEraser(stroke, hit: 24);
      expect(selectTool(large, Tool.erase).eraser, 24.0);
      final back = selectTool(selectTool(large, Tool.erase), Tool.erase);
      expect(back.eraser, 24.0);
      // Nothing else changes.
      final s = selectTool(large, Tool.erase);
      expect(
        (s.strokes, s.color, s.width, s.notice, s.erase, s.nextLocal),
        (large.strokes, 1, 4.0, false, null, 0),
      );
    });

    test('an erase keeps the tool and size it started with; the new ones '
        'apply from the next press (FR-27 last bullet)', () {
      final b = erasingWith(
        boardWith([
          [0, 0, 1000, 0],
          [0, 300, 1000, 300],
        ]),
        12,
        Tool.erase,
      );
      var r = pressBoard(b, const Offset(500, 0), 0);
      expect(
        r.board.erase,
        (at: const Offset(500, 0), hit: 12.0, tool: Tool.erase),
      );
      final switched = withEraser(
        selectTool(r.board, Tool.strokeErase),
        hit: 24,
      );
      expect((switched.tool, switched.eraser), (Tool.strokeErase, 24.0));
      r = moveBoard(switched, const Offset(600, 0), 5);
      expect(r.removed, isEmpty);
      expect(r.cut.single.runs, [514, 614]);
      expect(r.board.strokes.first.parts, [486, 614]);
      expect(
        r.board.erase,
        (at: const Offset(600, 0), hit: 12.0, tool: Tool.erase),
      );
      r = moveBoard(r.board, const Offset(700, 0), 10);
      expect(r.removed, isEmpty);
      expect(r.cut.single.runs, [614, 714]);
      r = releaseBoard(r.board, null, 10);
      r = pressBoard(r.board, const Offset(100, 300), 20);
      expect(r.board.erase!.tool, Tool.strokeErase);
      expect(r.removed.single.number, 1);
    });
  });

  group('005: the Eraser (FR-1 to FR-5, FR-20, FR-26)', () {
    final line = boardWith([
      [0, 0, 1000, 0],
    ]);
    Board eraser(Board b, [double hit = 12]) => erasingWith(b, hit, Tool.erase);

    test('a press in the middle cuts the stroke in place: runs rounded out, '
        'two pieces, nothing removed or sent (FR-1, FR-2, FR-5)', () {
      final r = pressBoard(eraser(line), const Offset(500, 0), 0);
      expect(r.removed, isEmpty);
      expect(r.send, isEmpty);
      final c = r.cut.single;
      expect(identical(c.stroke, line.strokes.single), isTrue);
      expect(c.runs, [486, 514]);
      expect(c.exact, isEmpty);
      final s = r.board.strokes.single;
      expect(s.number, 0);
      expect(s.points, [0, 0, 1000, 0]);
      expect(s.parts, [486, 514]);
      expect(s.exact, isNull);
      expect(remaining(s.parts, const [], 1000), [
        (from: 0.0, to: 486.0),
        (from: 514.0, to: 1000.0),
      ]);
    });

    test('005 FR-18: on a stroke the server may have cut, the Eraser keeps '
        'exactly what came within cutting distance, unrounded, adding each '
        'span; nothing left -> removed whole; the Stroke eraser removes it '
        'whole; a stroke not in doubt is rounded (D5, Q23)', () {
      var b = withSelection(admittedBoard(0), width: 4);
      b = pressStroke(b, Offset.zero, 0).board;
      b = moveStroke(b, const Offset(1000, 0), 16).board;
      b = releaseStroke(b, null, 16).board;
      b = answerStroke(b, 0, 7);
      b = applyStrokeMessage(
        applyStrokeMessage(b, start(8, 1, 4, [0, 50, 1000, 50])),
        end(8),
      );
      expect(b.unsure, isEmpty);
      b = withUnsure(b, {0});
      expect(b.unsure, {0});
      expect(b.strokes.map((s) => (s.number, s.local)), [(7, 0), (8, null)]);
      var r = pressBoard(eraser(b), const Offset(500.5, 0), 0);
      expect(r.removed, isEmpty);
      expect(r.cut.single.runs, isEmpty);
      expect(r.cut.single.exact, [(from: 486.5, to: 514.5)]);
      expect(identical(r.cut.single.stroke, b.strokes.first), isTrue);
      expect(r.board.strokes.first.parts, isEmpty);
      expect(r.board.strokes.first.exact, [(from: 486.5, to: 514.5)]);
      expect(r.board.unsure, {0});
      r = pressBoard(endErase(r.board), const Offset(100.5, 0), 0);
      expect(r.cut.single.exact, [(from: 86.5, to: 114.5)]);
      expect(r.board.strokes.first.exact, [
        (from: 486.5, to: 514.5),
        (from: 86.5, to: 114.5),
      ]);
      // Inside an exact gap: nothing (FR-4).
      expect(
        pressBoard(endErase(r.board), const Offset(500.5, 0), 0).cut,
        isEmpty,
      );
      final cut = endErase(r.board);
      // Not in doubt: rounded as any stroke.
      final other = pressBoard(cut, const Offset(500.5, 50), 0);
      expect(other.cut.single.runs, [486, 515]);
      expect(other.cut.single.exact, isEmpty);
      expect(other.board.strokes.last.exact, isNull);
      // Erasing all that remains removes it whole.
      final pressed = pressBoard(cut, const Offset(-20, 0), 0);
      expect(pressed.cut, isEmpty);
      final all = moveBoard(pressed.board, const Offset(1020, 0), 0);
      expect(all.removed.map((s) => s.number), [7]);
      expect(all.cut, isEmpty);
      expect(all.board.strokes.map((s) => s.number), [8]);
      // The Stroke eraser removes it whole at a touch (spec 004 FR-14).
      final whole = pressBoard(
        erasingWith(cut, 12, Tool.strokeErase),
        const Offset(300, 0),
        0,
      );
      expect(whole.removed.map((s) => s.number), [7]);
    });

    test('a press at an end shortens the stroke: one piece (edge case)', () {
      final r = pressBoard(eraser(line), Offset.zero, 0);
      expect(r.cut.single.runs, [0, 14]);
      expect(remaining(r.board.strokes.single.parts, const [], 1000), [
        (from: 14.0, to: 1000.0),
      ]);
    });

    test('nothing on erased parts, at exactly cutting distance, or beyond '
        '(FR-4)', () {
      final cut = pressBoard(eraser(line), const Offset(500, 0), 0).board;
      for (final p in [
        const Offset(500, 0), // inside the gap: only erased parts
        const Offset(500, 14), // d = c: an isolated point
        const Offset(300, 14.1),
      ]) {
        final r = pressBoard(endErase(cut), p, 0);
        expect(r.cut, isEmpty, reason: '$p');
        expect(r.removed, isEmpty, reason: '$p');
        expect(r.board.strokes, cut.strokes, reason: '$p');
      }
      // Small (c = 6) from inside the gap exactly at cutting distance of the
      // piece's end mark (486) erases nothing; closer, it cuts.
      final small = withEraser(endErase(cut), hit: 4);
      expect(pressBoard(small, const Offset(492, 0), 0).cut, isEmpty);
      expect(pressBoard(small, const Offset(491.5, 0), 0).cut, isNotEmpty);
    });

    test('a dot, and a stroke of repeated points, are removed whole; a cut '
        'leaving nothing removes the stroke whole (FR-3)', () {
      final b = eraser(
        boardWith([
          [50, 50],
          [300, 300, 300, 300],
          [600, 0, 610, 0],
        ]),
      );
      expect(
        pressBoard(b, const Offset(50, 60), 0).removed.map((s) => s.number),
        [0],
      );
      expect(
        pressBoard(b, const Offset(300, 310), 0).removed.map((s) => s.number),
        [1],
      );
      final r = pressBoard(b, const Offset(605, 0), 0);
      expect(r.removed.map((s) => s.number), [2]);
      expect(r.cut, isEmpty);
      expect(r.board.strokes.map((s) => s.number), [0, 1]);
      // The rest of a cut stroke: a drag over the remaining piece.
      final half = applyStrokeMessage(line, erase([0], [encodeRuns([0, 500])]));
      var e = pressBoard(eraser(half), const Offset(500, 0), 0);
      expect(e.removed, isEmpty);
      expect(e.board.strokes.single.parts, [0, 514]);
      e = moveBoard(e.board, const Offset(1000, 0), 5);
      expect(e.removed.single.number, 0);
      expect(e.cut, isEmpty);
      expect(e.board.strokes, isEmpty);
    });

    test('stacked strokes are all cut and keep their order; an own '
        'unanswered one too; a stroke in progress is untouched until a later '
        'segment passes it finished (FR-1, FR-5, FR-26)', () {
      var b = boardWith([
        [0, 0, 1000, 0],
        [500, -500, 500, 500],
        [0, 10, 1000, 10],
      ]);
      b = applyStrokeMessage(b, start(3, 0, 4, [0, 5, 1000, 5]));
      b = drawn(b); // own, unanswered, at (1, 1)
      final own = pressStroke(b, const Offset(400, 6), 0).board;
      b = releaseStroke(
        moveStroke(own, const Offset(600, 6), 16).board,
        null,
        20,
      ).board;
      final r = pressBoard(eraser(b), const Offset(500, 5), 0);
      expect(r.removed, isEmpty);
      expect(r.cut.map((c) => (c.stroke.number, c.stroke.local)), [
        (0, null),
        (1, null),
        (2, null),
        (null, 1),
      ]);
      expect(r.board.strokes.map((s) => s.number), [0, 1, 2, 3, null, null]);
      expect(r.board.strokes[1].parts, [491, 519]);
      expect(r.board.strokes[3].parts, isEmpty); // in progress
      // Finished during the erase: only later segments erase it.
      final m = moveBoard(
        applyStrokeMessage(r.board, end(3)),
        const Offset(500, 6),
        5,
      );
      expect(m.cut.map((c) => c.stroke.number), contains(3));
      expect(m.board.strokes[3].parts, isNotEmpty);
    });

    test('a cut never hides the notice; a whole removal below 500 does '
        '(FR-20)', () {
      var b = boardWith([
        for (var i = 0; i < 500; i++) [i * 100.0, 0, i * 100.0 + 50, 0],
      ]);
      b = pressStroke(b, const Offset(1, 1), 0).board;
      expect(b.notice, isTrue);
      var r = pressBoard(eraser(b, 4), const Offset(25, 0), 0);
      expect(r.cut, hasLength(1));
      expect(r.board.notice, isTrue);
      r = moveBoard(r.board, const Offset(-10, 0), 5);
      r = moveBoard(r.board, const Offset(60, 0), 10);
      expect(r.removed.single.number, 0);
      expect(r.board.notice, isFalse);
    });

    test('a drag cuts each touched stroke once per step, by what the new '
        'segment reaches', () {
      var r = pressBoard(eraser(line), const Offset(100, 0), 0);
      r = moveBoard(r.board, const Offset(200, 5), 5);
      expect(r.cut.single.runs, [114, 214]);
      expect(r.board.strokes.single.parts, [86, 214]);
    });
  });

  group('005: the Stroke eraser (FR-28)', () {
    final half = applyStrokeMessage(
      boardWith([
        [0, 0, 1000, 0],
      ]),
      erase([0], [encodeRuns([400, 600])]),
    );

    test('touching one piece removes the whole stroke, every piece', () {
      final r = pressBoard(
        erasingWith(half, 4, Tool.strokeErase),
        const Offset(100, 0),
        0,
      );
      expect(r.removed.single.number, 0);
      expect(r.cut, isEmpty);
      expect(r.board.strokes, isEmpty);
    });

    test('through a gap it touches nothing; pieceTouches inclusive at a '
        'piece\'s round end', () {
      final b = erasingWith(half, 4, Tool.strokeErase);
      final r = pressBoard(b, const Offset(500, 0), 0);
      expect(r.removed, isEmpty);
      expect(r.cut, isEmpty);
      final s = half.strokes.single;
      expect(
        pieceTouches(const Offset(406, 0), const Offset(406, 0), 4, s),
        isTrue,
      );
      expect(
        pieceTouches(const Offset(406.1, 0), const Offset(406.1, 0), 4, s),
        isFalse,
      );
      expect(
        pieceTouches(const Offset(594, 0), const Offset(594, 0), 4, s),
        isTrue,
      );
      expect(
        pieceTouches(const Offset(450, -50), const Offset(550, 50), 4, s),
        isFalse,
      );
      expect(
        pieceTouches(const Offset(550, -10), const Offset(650, 10), 4, s),
        isTrue,
      );
      // Without erased parts: touches itself.
      final whole = boardWith([
        [0, 0, 1000, 0],
      ]).strokes.single;
      expect(
        pieceTouches(const Offset(500, 6), const Offset(500, 6), 4, whole),
        isTrue,
      );
      expect(
        pieceTouches(const Offset(500, 6.1), const Offset(500, 6.1), 4, whole),
        isFalse,
      );
    });
  });

  group('005: received removals (FR-3, FR-8, FR-9, FR-12, FR-19, FR-20)', () {
    final line = boardWith([
      [0, 0, 1000, 0],
      [0, 100, 1000, 100],
    ]);
    List<List<int>> partsOf(Board b) => [for (final s in b.strokes) s.parts];
    String e(List<int> runs) => encodeRuns(runs);

    test('removals of parts are united, in any order and repeated', () {
      final a = erase([0], [e([100, 200])]), b = erase([0], [e([150, 300])]);
      final c = erase([0, 1], [e([500, 501]), e([0, 10])]);
      final orders = [
        [a, b, c],
        [c, b, a],
        [b, a, a, c, b],
      ];
      for (final ms in orders) {
        var x = line;
        for (final m in ms) {
          x = applyStrokeMessage(x, m);
        }
        expect(partsOf(x), [
          [100, 300, 500, 501],
          [0, 10],
        ]);
        expect(x.strokes.map((s) => s.number), [0, 1]);
      }
    });

    test('parts that together leave nothing remove the stroke and free its '
        'count; several removals of one stroke in one message', () {
      for (final ms in [
        [erase([0], [e([0, 500])]), erase([0], [e([500, 1000])])],
        [erase([0], [e([500, 1000])]), erase([0], [e([0, 500])])],
        [erase([0, 0], [e([0, 600]), e([400, 1000])])],
        [erase([0, 0], [e([0, 10]), ''])],
      ]) {
        var x = line;
        for (final m in ms) {
          x = applyStrokeMessage(x, m);
        }
        expect(x.strokes.map((s) => s.number), [1]);
        expect(strokeCount(x), 1);
      }
    });

    test('a whole removal after parts, and parts after a whole removal', () {
      var x = applyStrokeMessage(line, erase([0], [e([10, 20])]));
      x = applyStrokeMessage(x, erase([0]));
      expect(x.strokes.map((s) => s.number), [1]);
      final late = applyStrokeMessage(x, erase([0], [e([30, 40])]));
      expect(identical(late, x), isTrue);
    });

    test('impossible removals are ignored, the rest applied (FR-12)', () {
      var b = applyStrokeMessage(line, start(2, 0, 4, [0, 200, 1000, 200]));
      b = boardWithDot(b);
      for (final (n, entry) in [
        (9, e([0, 10])), // not on the board
        (2, e([0, 10])), // in progress
        (3, e([0, 10])), // a part of a one-point stroke
        (0, '0:A'), // no bit
        (0, '999:_'), // beyond mark 1000
        (0, '01:A'), // not well-formed
      ]) {
        final x = applyStrokeMessage(b, erase([n, 1], [entry, e([5, 6])]));
        expect(partsOf(x), [
          const <int>[],
          [5, 6],
          const <int>[],
          const <int>[],
        ], reason: '$n $entry');
      }
      // Parts not parallel to the identities: the message is ignored.
      for (final m in [
        erase([0, 1], [e([5, 6])]),
        Message(type: MessageType.ERASE, strokes: [0]),
      ]) {
        expect(identical(applyStrokeMessage(b, m), b), isTrue);
      }
    });

    test('the notice hides only on a whole removal leaving fewer than 500 '
        '(FR-20)', () {
      Board noticed(Board b) => pressStroke(b, const Offset(1, 1), 0).board;
      final full = noticed(
        boardWith([
          for (var i = 0; i < 500; i++) [i * 100.0, 0, i * 100.0 + 50, 0],
        ]),
      );
      expect(full.notice, isTrue);
      final cut = applyStrokeMessage(full, erase([0], [e([0, 500])]));
      expect(cut.notice, isTrue);
      expect(strokeCount(cut), 500);
      final gone = applyStrokeMessage(cut, erase([0], [e([500, 1000])]));
      expect(gone.notice, isFalse);
      expect(strokeCount(gone), 499);
      // A refused stroke's notice with fewer than 500 on the board stays
      // through a cut, and hides at a whole removal (003 FR-19, Q18).
      final refusedNotice = answerStroke(drawn(line), 0, null);
      expect(refusedNotice.notice, isTrue);
      final kept = applyStrokeMessage(refusedNotice, erase([0], [e([0, 9])]));
      expect(kept.strokes.first.parts, [0, 9]);
      expect(kept.notice, isTrue);
      expect(applyStrokeMessage(kept, erase([1])).notice, isFalse);
    });
  });

  group('005 FR-30: the 10,000 px cap', () {
    test('a stroke ends at its previous point when the next would pass '
        '10,000 px; exactly 10,000 goes on; a new press continues', () {
      var r = pressStroke(admittedBoard(0), Offset.zero, 0);
      var t = 0;
      for (var k = 1; k <= 10; k++) {
        r = moveStroke(r.board, Offset(k * 1000.0, 0), t += 16);
        expect(wire(r.send), [
          pointsWire([k * 1000.0, 0]),
        ]);
      }
      expect(lineLength(r.board.strokes.single.points), 10000);
      expect(r.board.drawing, 0);
      final at = r.board;
      for (final p in [const Offset(10000.1, 0), const Offset(9999.9, 0)]) {
        final m = moveStroke(at, p, t + 16);
        expect(wire(m.send), [endWire]);
        expect(m.board.drawing, isNull);
        expect(m.board.strokes.single.points, at.strokes.single.points);
        expect(m.board.strokes.single.done, isTrue);
        final rel = releaseStroke(at, p, t + 16);
        expect(wire(rel.send), [endWire]);
        expect(rel.board.strokes.single.points, at.strokes.single.points);
      }
      final ended = moveStroke(at, const Offset(10000.1, 0), t + 16).board;
      final next = pressStroke(ended, const Offset(10000.1, 0), t + 32);
      expect(wire(next.send), [
        startWire(0, 4, [10000.1, 0]),
      ]);
      expect(next.board.strokes.last.lengthBefore, 0);
      expect(next.board.drawing, 1);
    });
  });

  group('005: cutBounds (D12)', () {
    Stroke s0({List<int> parts = const [], List<Span>? exact, int color = 0}) =>
        (
          number: 0,
          local: null,
          color: color,
          width: 4,
          points: const [0, 0, 100, 0, 100, 100],
          done: true,
          before: 0,
          parts: parts,
          exact: exact,
          lengthBefore: 0,
        );

    test('the newly erased line\'s box, inflated by half the width + 1', () {
      // Line length 200: mark i at i/5 px along the line.
      expect(
        cutBounds(s0(), s0(parts: [100, 150])),
        const Rect.fromLTRB(17, -3, 33, 3),
      );
      // Across the turn: 90 to 110 px along the line.
      expect(
        cutBounds(s0(), s0(parts: [450, 550])),
        const Rect.fromLTRB(87, -3, 103, 13),
      );
      // Only what is new.
      expect(
        cutBounds(s0(parts: [100, 150]), s0(parts: [100, 150, 900, 1000])),
        const Rect.fromLTRB(97, 77, 103, 103),
      );
      expect(
        cutBounds(s0(), s0(exact: [(from: 10, to: 20)])),
        const Rect.fromLTRB(7, -3, 23, 3),
      );
      expect(
        cutBounds(
          s0(exact: [(from: 10, to: 20)]),
          s0(exact: [(from: 10, to: 20), (from: 150, to: 160)]),
        ),
        const Rect.fromLTRB(97, 47, 103, 63),
      );
    });

    test('null unless only erased parts grew', () {
      expect(cutBounds(s0(), s0()), isNull);
      expect(cutBounds(s0(parts: [100, 150]), s0(parts: [100, 150])), isNull);
      expect(cutBounds(s0(parts: [100, 150]), s0()), isNull);
      expect(cutBounds(s0(parts: [100, 150]), s0(parts: [200, 250])), isNull);
      expect(cutBounds(s0(), s0(parts: [1, 2], color: 1)), isNull);
      expect(cutBounds(s0(exact: [(from: 10, to: 20)]), s0()), isNull);
      expect(
        cutBounds(
          s0(exact: [(from: 10, to: 20)]),
          s0(exact: [(from: 150, to: 160)]),
        ),
        isNull,
      );
      expect(cutBounds(s0(), strokeOf(const [0, 0, 100, 0], 4)), isNull);
    });
  });

  group(
    'P3 order test: drawers who also erase, an observer and a joiner end '
    'with the same board (P3, P9, 002 FR-17 to FR-19, FR-14, FR-16, FR-29)',
    () {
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

      test('erases: an own stroke before its answer, the same stroke by two, '
          'another\'s stroke while a joiner arrives', () {
        final sim = Sim()
          ..join(0)
          ..join(1)
          ..join(2);
        // A (tab 0) draws two strokes and erases the first before any answer.
        sim.draw(0, (b) => pressStroke(b, const Offset(10, 10), 0));
        sim.draw(0, (b) => releaseStroke(b, const Offset(12, 12), 10));
        sim.draw(0, (b) => pressStroke(b, const Offset(20, 20), 20));
        sim.draw(0, (b) => releaseStroke(b, null, 30));
        sim.eraseOn(0, (s) => s.local == 0);
        expect(sim.boards[0]!.strokes.map((s) => s.local), [1]);
        expect(sim.up[0]!.where((m) => m.type == MessageType.ERASE), isEmpty);
        // B (tab 1) draws one; everything reaches the server and B, not A.
        sim.draw(1, (b) => pressStroke(b, const Offset(30, 30), 0));
        sim.draw(1, (b) => releaseStroke(b, null, 10));
        while (sim.up.values.any((q) => q.isNotEmpty)) {
          for (final t in [0, 1]) {
            if (sim.up[t]!.isNotEmpty) sim.serve(t);
          }
        }
        while (sim.down[1]!.isNotEmpty) {
          sim.deliver(1);
        }
        // The server gave A's strokes 0 and 2 and B's 1; B has them all.
        expect(sim.boards[1]!.strokes.map((s) => s.number), [0, 1, 2]);
        // B erases A's stroke 0 and its own 1 in one message.
        sim.eraseOn(1, (s) => s.number != 2);
        sim.serve(1);
        expect(sim.strokes.keys, [2]);
        expect(sim.erased, 2);
        // A's first answer releases its held removal of its own stroke 0.
        for (var i = 0; i < 3; i++) {
          sim.deliver(0); // accepted(0), start(1), end(1)
        }
        expect(sim.awaiting[0], [1]);
        expect(sim.up[0]!.single.strokes, [0]);
        sim.serve(0); // A's erase of 0: already erased by B, ignored
        expect(sim.erased, 2);
        sim.join(3);
        sim.flush();
        expect(sim.strokes.keys, [2]);
        sim.expectSameBoards();
      });

      test('005: two tabs erase the two halves of a stroke at once, or cut it '
          'while the other removes it whole: every board and the server end '
          'the same, in either order (FR-3, FR-9, FR-19, FR-28)', () {
        for (final order in [
          [0, 1],
          [1, 0],
        ]) {
          for (final second in [Tool.erase, Tool.strokeErase]) {
            final sim = Sim()
              ..join(0)
              ..join(1)
              ..join(2);
            sim.draw(0, (b) => pressStroke(b, const Offset(100, 100), 0));
            sim.draw(0, (b) => moveStroke(b, const Offset(300, 100), 16));
            sim.draw(0, (b) => releaseStroke(b, null, 20));
            sim.flush();
            // Tab 0 erases the left half, tab 1 the right half (or all of it
            // with the Stroke eraser), neither having the other's removal.
            expect(
              sim.eraseAt(0, Tool.erase, 24, [
                const Offset(90, 100),
                const Offset(200, 100),
              ]),
              isTrue,
            );
            expect(
              sim.eraseAt(1, second, 24, [
                const Offset(200, 100),
                const Offset(310, 100),
              ]),
              isTrue,
            );
            expect(sim.strokes.values.single.runs, isEmpty);
            for (final t in order) {
              sim.serve(t);
            }
            expect(sim.strokes, isEmpty);
            if (second == Tool.erase) expect(sim.fullByParts, 1);
            sim.join(3);
            sim.flush();
            sim.expectSameBoards();
            for (final b in sim.boards.values) {
              expect(strokeCount(b), 0);
            }
          }
        }
      });

      test(
        'random interleavings of drawing, erasing (whole, and with both '
        'erasers: cuts and Stroke eraser removals by two tabs, sometimes at '
        'the same place), serving and delivering; strokes capped at '
        '10,000 px (005 FR-9, FR-28, FR-30, FR-31)',
        () {
          var erasedTotal = 0, cuts = 0, byParts = 0, long = 0, gestures = 0;
          for (var seed = 0; seed < 300; seed++) {
            final random = Random(seed);
            final sim = Sim()
              ..join(0)
              ..join(1)
              ..join(2);
            final joinAt = random.nextInt(80);
            var now = 0;
            // Some moves far enough that strokes often reach the 10,000 px
            // cap.
            Offset? pos() => random.nextInt(8) == 0
                ? null
                : Offset(
                    (random.nextDouble() *
                            (random.nextBool() ? 60000 : 10000))
                        .round() /
                        10,
                    (random.nextDouble() * 6000).round() / 10,
                  );

            /// A random place on one of [tab]'s finished strokes.
            Offset? onStroke(int tab) {
              final done = [
                for (final s in sim.boards[tab]!.strokes)
                  if (s.done) s,
              ];
              if (done.isEmpty) return null;
              final ps = done[random.nextInt(done.length)].points;
              final i = random.nextInt(ps.length ~/ 2);
              final j = min(i + 1, ps.length ~/ 2 - 1);
              final t = random.nextDouble();
              return Offset(
                ps[2 * i] + (ps[2 * j] - ps[2 * i]) * t,
                ps[2 * i + 1] + (ps[2 * j + 1] - ps[2 * i + 1]) * t,
              );
            }
            for (var step = 0; step < 80; step++) {
              if (step == joinAt) sim.join(3);
              now += random.nextInt(30);
              final tab = random.nextInt(2);
              switch (random.nextInt(5)) {
                case 0:
                  final width = [2.0, 4.0, 8.0][random.nextInt(3)];
                  if (sim.boards[tab]!.drawing == null &&
                      random.nextInt(3) == 0) {
                    // A short stroke, which two erases can share out.
                    final at = pos() ?? Offset.zero;
                    final to = at.translate(10 + random.nextDouble() * 40, 0);
                    sim.draw(
                      tab,
                      (b) =>
                          pressStroke(withSelection(b, width: width), at, now),
                    );
                    sim.draw(tab, (b) => moveStroke(b, to, now + 16));
                    sim.draw(tab, (b) => releaseStroke(b, null, now + 16));
                  } else if (sim.boards[tab]!.drawing == null) {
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
                case 2:
                  // An erase near one of this tab's finished strokes (own or
                  // another's, answered or not), mostly with the Eraser;
                  // sometimes the other drawer erases at the same place at
                  // once.
                  final at = onStroke(tab);
                  if (at == null) break;
                  final tool = random.nextInt(3) == 0
                      ? Tool.strokeErase
                      : Tool.erase;
                  final hit = eraserHits[random.nextInt(3)];
                  Offset near(Offset o) => o.translate(
                    random.nextDouble() * 40 - 20,
                    random.nextDouble() * 40 - 20,
                  );
                  final path = [
                    near(at),
                    for (var k = random.nextInt(3); k > 0; k--) near(at),
                  ];
                  if (sim.eraseAt(tab, tool, hit, path)) gestures++;
                  if (random.nextBool()) {
                    // Near the same place, so the two often meet or
                    // together erase a whole stroke.
                    final dx = random.nextDouble() * 80 - 40;
                    sim.eraseAt(1 - tab, Tool.erase, hit, [
                      for (final p in path) p.translate(dx, 0),
                    ]);
                  }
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
            expect(sim.discarded, 0, reason: 'seed $seed');
            erasedTotal += sim.erased;
            cuts += sim.cutsApplied;
            byParts += sim.fullByParts;
            long += sim.long;
          }
          // ignore: avoid_print
          print(
            'P3 with cuts: gestures $gestures, whole $erasedTotal, cuts '
            '$cuts, full by parts $byParts, strokes over 9,000 px $long',
          );
          // The interleavings did erase and cap (not a vacuous pass).
          expect(erasedTotal, greaterThan(300));
          expect(cuts, greaterThan(300));
          expect(byParts, greaterThan(0));
          expect(long, greaterThan(30));
        },
      );

      test(
        'extended (004, 005): random losses, readmissions before and after '
        'the server noticed, and restarts, with partial and whole erasing by '
        'both erasers while Connected and Reconnecting; every board ends '
        'with the server\'s strokes and remaining pieces and no own change '
        'is applied twice in a room life (P3, P4, FR-8, FR-12 to FR-19, '
        'FR-23, FR-24; 005 FR-8 to FR-18, FR-23)',
        () {
          var losses = 0, before = 0, same = 0, lives = 0, restarts = 0;
          var cuts = 0, splits = 0, unstarted = 0, emptied = 0, strokes = 0;
          var whole = 0, parts = 0, byParts = 0, exact = 0, withParts = 0;
          var resolvedCut = 0, resolvedWhole = 0;
          for (var seed = 0; seed < 300; seed++) {
            final random = Random(seed);
            // Erasing draws from its own stream, so the other events keep
            // spec 004's mix.
            final erasing = Random(seed + 7919);
            final room = LifeRoom();
            final tabs = [for (var t = 0; t < 4; t++) LossTab(t, room)];
            for (final t in tabs.take(3)) {
              t.join();
            }
            final joinAt = random.nextInt(200);
            // Some runs draw slowly, so a loss can find every point applied.
            final pace = 1 + random.nextInt(6);
            var now = 0;
            var x = 0.0;
            Offset? pos() => random.nextInt(10) == 0
                ? null
                : Offset(++x, (random.nextDouble() * 600 * 10).round() / 10);

            void drawOn(LossTab t) {
              if (!t.admitted) return;
              final b = t.board;
              if (b.drawing != null && random.nextInt(pace) != 0) return;
              if (b.drawing == null) {
                final width = [2.0, 4.0, 8.0][random.nextInt(3)];
                t.draw(
                  (b) => pressStroke(
                    withSelection(b, width: width),
                    Offset(++x, random.nextDouble() * 600),
                    now,
                  ),
                );
              } else if (random.nextInt(6) == 0) {
                t.draw((b) => releaseStroke(b, pos(), now));
              } else {
                t.draw((b) => moveStroke(b, pos(), now));
              }
            }

            void eraseOn(LossTab t) {
              // A press while a stroke is in progress is ignored (003 FR-6).
              if (!t.admitted || t.board.drawing != null) return;
              final done = [
                for (final s in t.board.strokes)
                  if (s.done) s,
              ];
              if (done.isEmpty) return;
              // An erase near a random place on a finished stroke (own or
              // another's, in doubt or not; in doubt half the time when
              // there is one), mostly with the Eraser.
              final doubt = [
                for (final s in done)
                  if (t.board.unsure.contains(s.local)) s,
              ];
              final pick = doubt.isNotEmpty && erasing.nextBool()
                  ? doubt
                  : done;
              final ps = pick[erasing.nextInt(pick.length)].points;
              final i = erasing.nextInt(ps.length ~/ 2);
              final j = min(i + 1, ps.length ~/ 2 - 1);
              final f = erasing.nextDouble();
              final at = Offset(
                ps[2 * i] + (ps[2 * j] - ps[2 * i]) * f,
                ps[2 * i + 1] + (ps[2 * j + 1] - ps[2 * i + 1]) * f,
              );
              Offset near() => at.translate(
                erasing.nextDouble() * 30 - 15,
                erasing.nextDouble() * 30 - 15,
              );
              t.eraseAt(
                erasing.nextInt(4) == 0 ? Tool.strokeErase : Tool.erase,
                eraserHits[erasing.nextInt(3)],
                [for (var k = 1 + erasing.nextInt(3); k > 0; k--) near()],
              );
            }

            for (var step = 0; step < 200; step++) {
              if (step == joinAt) tabs[3].join();
              now += random.nextInt(30);
              final t = tabs[random.nextInt(2)];
              final any = tabs[random.nextInt(tabs.length)];
              // Erases also come between the other events, while
              // Connected, Reconnecting and downloading alike.
              if (erasing.nextInt(6) == 0) eraseOn(tabs[erasing.nextInt(2)]);
              switch (random.nextInt(24)) {
                case 0 || 1 || 2 || 3 || 4 || 5:
                  drawOn(t);
                case 6:
                  eraseOn(t);
                case 7 || 8:
                  t.pump(now);
                case 9 || 22:
                  any.pump(now);
                case 10 || 11 || 12:
                  final ready = [
                    for (final c in room.conns)
                      if (c.up.isNotEmpty) c,
                  ];
                  if (ready.isNotEmpty) {
                    room.serve(ready[random.nextInt(ready.length)]);
                  }
                case 13 || 14 || 15:
                  final ready = [
                    for (final t in tabs)
                      if (t.conn != null && t.conn!.down.isNotEmpty) t,
                  ];
                  if (ready.isNotEmpty) {
                    ready[random.nextInt(ready.length)].deliver();
                  }
                case 16:
                  // The network drops the connection: what it carries is
                  // lost; the server sometimes notices at once.
                  final c = any.conn;
                  if (c != null && c.alive) {
                    c
                      ..alive = false
                      ..up.clear()
                      ..down.clear();
                    if (random.nextInt(3) == 0) room.remove(c);
                  }
                case 17:
                  final dead = [
                    for (final c in room.participants)
                      if (!c.alive) c,
                  ];
                  if (dead.isNotEmpty) {
                    room.remove(dead[random.nextInt(dead.length)]);
                  }
                case 18 || 19:
                  // The tab notices (or, its connection still up, ends it
                  // itself, 003 FR-32).
                  if (any.conn != null &&
                      (!any.conn!.alive || random.nextInt(4) == 0)) {
                    any.notice();
                  }
                case 20 || 21:
                  if (any.conn == null && (any.tab < 3 || step > joinAt)) {
                    any.join();
                  }
                default:
                  if (random.nextInt(16) == 0) room.restart();
              }
            }
            // Settle: strokes released, every tab back in, everything sent.
            for (final t in tabs.take(2)) {
              if (t.board.drawing != null) {
                t.draw((b) => releaseStroke(b, null, now));
              }
            }
            if (tabs[3].conn == null && !tabs[3].admitted) tabs[3].join();
            var rounds = 0;
            while (!tabs.every((t) => t.settled)) {
              if (++rounds > 5000) fail('seed $seed never settles');
              for (final t in tabs) {
                if (t.conn != null && !t.conn!.alive) t.notice();
                if (t.conn == null) t.join();
              }
              for (final c in [...room.conns]) {
                while (c.up.isNotEmpty) {
                  room.serve(c);
                }
              }
              for (final t in tabs) {
                while (t.conn != null && t.conn!.down.isNotEmpty) {
                  t.deliver();
                }
              }
              now += strokeSpacingMs;
              for (final t in tabs) {
                t.pump(now);
              }
            }
            final server = [
              for (final MapEntry(key: n, value: s) in room.strokes.entries)
                [n, s.color, s.width, s.points, true, s.runs, null],
            ];
            for (final t in tabs) {
              expect(
                [
                  for (final s in t.board.strokes)
                    [
                      s.number,
                      s.color,
                      s.width,
                      s.points,
                      s.done,
                      s.parts,
                      s.exact,
                    ],
                ],
                server,
                reason: 'seed $seed, tab ${t.tab}',
              );
              expect(t.board.drawing, isNull, reason: 'seed $seed');
              expect(t.board.unstarted, isNull, reason: 'seed $seed');
              expect(t.board.unsure, isEmpty, reason: 'seed $seed');
            }
            expect(room.twice, 0, reason: 'seed $seed: applied twice');
            expect(room.discarded, 0, reason: 'seed $seed: past 10,000 px');
            whole += room.wholeApplied;
            parts += room.cutsApplied;
            byParts += room.fullByParts;
            withParts += [
              for (final s in room.strokes.values)
                if (s.runs.isNotEmpty) s,
            ].length;
            for (final t in tabs) {
              losses += t.losses;
              same += t.sameLife;
              lives += t.newLives;
              splits += t.splits;
              unstarted += t.unstarted;
              exact += t.exactCuts;
              resolvedCut += t.resolvedCut;
              resolvedWhole += t.resolvedWhole;
            }
            before += room.earlierRemoved;
            restarts += room.restarts;
            cuts += room.cuts;
            emptied += room.emptied;
            strokes += room.strokes.length;
          }
          // ignore: avoid_print
          print(
            'P3 extended: losses $losses, readmissions $same same life '
            '($before before the server noticed), $lives into a new life; '
            'restarts $restarts, lives emptied $emptied; cuts $cuts, split '
            '$splits, unstarted $unstarted; strokes at the end $strokes; '
            'removals applied: whole $whole, of parts $parts (full '
            '$byParts); cuts of strokes in doubt $exact, resolved cut '
            '$resolvedCut, not cut $resolvedWhole; strokes with erased '
            'parts at the end $withParts',
          );
          // Not a vacuous pass: each kind of event happened many times.
          expect(losses, greaterThan(300));
          expect(same, greaterThan(300));
          expect(before, greaterThan(100));
          expect(lives, greaterThan(50));
          expect(restarts, greaterThan(20));
          expect(cuts, greaterThan(50));
          expect(splits, greaterThan(20));
          expect(unstarted, greaterThan(2));
          expect(strokes, greaterThan(300));
          expect(whole, greaterThan(30));
          expect(parts, greaterThan(150));
          expect(exact, greaterThan(100));
          expect(resolvedCut, greaterThan(10));
          expect(resolvedWhole, greaterThan(20));
          expect(withParts, greaterThan(100));
        },
      );

      test(
        'extended (006): the same with saving that fails and works again, '
        'restarts, everyone leaving, deletion, and readmissions cut short '
        'after a replayed answer; at every ready each own change ends as '
        'FR-23\'s and FR-32\'s tables say for the first loss, and seen is the '
        'number of the next start; at every step a tab without the notice '
        'knows as applied only what is saved; no change is applied twice; '
        'every board ends the same, and the same again brought back (P3, P4, '
        'P9; FR-1, FR-4, FR-5, FR-7, FR-8, FR-15, FR-22 to FR-24, FR-31 to '
        'FR-33; Q30, Q36)',
        () {
          final n = <String, int>{};
          void add(String what, int by) =>
              n.update(what, (v) => v + by, ifAbsent: () => by);
          for (var seed = 0; seed < 300; seed++) {
            final random = Random(seed);
            final room = LifeRoom(saves: true);
            final tabs = [for (var t = 0; t < 4; t++) LossTab(t, room)];
            for (final t in tabs.take(3)) {
              t.join();
            }
            final joinAt = random.nextInt(200);
            final pace = 1 + random.nextInt(6);
            var now = 0;
            var x = 0.0;
            Offset at() => Offset(++x, (random.nextDouble() * 6000).round() / 10);
            Offset? pos() => random.nextInt(10) == 0 ? null : at();
            T? any<T>(Iterable<T> of) =>
                of.isEmpty ? null : of.elementAt(random.nextInt(of.length));

            void drawOn(LossTab t) {
              if (!t.admitted) return;
              final b = t.board;
              if (b.drawing != null && random.nextInt(pace) != 0) return;
              if (b.drawing == null) {
                final width = [2.0, 4.0, 8.0][random.nextInt(3)];
                t.draw(
                  (b) => pressStroke(withSelection(b, width: width), at(), now),
                );
              } else if (random.nextInt(4) == 0) {
                t.draw((b) => releaseStroke(b, pos(), now));
              } else {
                t.draw((b) => moveStroke(b, pos(), now));
              }
            }

            // Near a random place on a finished stroke, half the time an own
            // one, mostly with the Eraser.
            void eraseOn(LossTab t) {
              if (!t.admitted || t.board.drawing != null) return;
              final done = t.board.strokes.where((s) => s.done);
              var own = done.where((s) => s.local != null);
              // While Reconnecting, mostly one the server may have cut.
              final unsure = own.where((s) => t.board.unsure.contains(s.local));
              if (unsure.isNotEmpty && random.nextInt(4) != 0) own = unsure;
              final s = any(own.isNotEmpty && random.nextBool() ? own : done);
              if (s == null) return;
              final ps = s.points;
              final i = random.nextInt(ps.length ~/ 2);
              final j = min(i + 1, ps.length ~/ 2 - 1);
              final from = Offset(ps[2 * i], ps[2 * i + 1]);
              final on = Offset.lerp(
                from,
                Offset(ps[2 * j], ps[2 * j + 1]),
                random.nextDouble(),
              )!;
              Offset near() => on.translate(
                random.nextDouble() * 30 - 15,
                random.nextDouble() * 30 - 15,
              );
              t.eraseAt(
                random.nextInt(5) == 0 ? Tool.strokeErase : Tool.erase,
                any(eraserHits)!,
                [for (var k = 1 + random.nextInt(3); k > 0; k--) near()],
              );
            }

            /// The network drops [c]; what it carries is lost.
            void drop(Conn c) => c
              ..alive = false
              ..up.clear()
              ..down.clear();
            void everyoneLeaves() {
              for (final c in room.participants) {
                for (var k = random.nextInt(6); k > 0; k--) {
                  if (c.alive && c.up.isNotEmpty) room.serve(c);
                }
                drop(c);
              }
              while (room.participants.isNotEmpty) {
                room.remove(room.participants.first);
              }
            }

            for (var step = 0; step < 900; step++) {
              if (step == joinAt) tabs[3].join();
              now += random.nextInt(30);
              final t = tabs[random.nextInt(2)];
              final other = tabs[random.nextInt(tabs.length)];
              switch (random.nextInt(60)) {
                case < 14:
                  drawOn(t);
                case < 22:
                  eraseOn(tabs[random.nextInt(3)]);
                case < 29:
                  // One send, or everything that waits.
                  final t = tabs[random.nextInt(3)];
                  for (var k = random.nextInt(4) == 0 ? 20 : 1; k > 0; k--) {
                    t.pump(now);
                    if (k > 1) now += strokeSpacingMs;
                  }
                case < 37:
                  final c = any(room.conns.where((c) => c.up.isNotEmpty));
                  if (c != null) room.serve(c);
                case < 46:
                  final t = any(
                    tabs.where((t) => t.conn?.down.isNotEmpty ?? false),
                  );
                  for (var k = random.nextInt(4); k >= 0; k--) {
                    if (t?.conn?.down.isNotEmpty ?? false) t!.deliver();
                  }
                case 46:
                  final c = other.conn;
                  if (c != null && c.alive) {
                    // What was on its way to the server still arrives, half
                    // the time.
                    while (random.nextBool() && c.up.isNotEmpty) {
                      room.serve(c);
                    }
                    drop(c);
                    if (random.nextInt(3) == 0) room.remove(c);
                  }
                case 47:
                  final c = any(room.participants.where((c) => !c.alive));
                  if (c != null) room.remove(c);
                case 48 || 49:
                  if (other.conn != null &&
                      (!other.conn!.alive || random.nextInt(8) == 0)) {
                    other.notice();
                  }
                case < 54:
                  final t = any(
                    tabs.where(
                      (t) => t.conn == null && (t.tab < 3 || step > joinAt),
                    ),
                  );
                  t?.join();
                case 54 || 55:
                  room.savesWork = random.nextInt(5) < 2;
                case 56:
                  room.retry();
                case 57:
                  switch (random.nextInt(room.failing ? 6 : 12)) {
                    case 0 || 1:
                      room.restart();
                    case 2:
                      everyoneLeaves();
                    case 3:
                      if (random.nextBool()) everyoneLeaves();
                      room.deleteBoard();
                    case 4:
                      // The last save, at the last leave, catches up.
                      room.savesWork = true;
                      everyoneLeaves();
                  }
                default:
                  // Cut short once an answer was replayed (Q36).
                  final t = any(
                    tabs.where((t) => t.incoming != null && t.replayed > 0),
                  );
                  if (t != null) {
                    drop(t.conn!);
                    t.notice();
                  }
              }
              for (final t in tabs) {
                t.fates!.checkKnown();
              }
            }

            // Settle: saving works again, strokes released, every tab back
            // in, everything sent.
            room
              ..savesWork = true
              ..retry();
            for (final t in tabs.take(2)) {
              if (t.board.drawing != null) {
                t.draw((b) => releaseStroke(b, null, now));
              }
            }
            void settle() {
              var rounds = 0;
              while (!tabs.every((t) => t.settled)) {
                if (++rounds > 5000) fail('seed $seed never settles');
                for (final t in tabs) {
                  if (t.conn != null && !t.conn!.alive) t.notice();
                  if (t.conn == null) t.join();
                }
                for (final c in [...room.conns]) {
                  while (c.up.isNotEmpty) {
                    room.serve(c);
                  }
                }
                for (final t in tabs) {
                  while (t.conn != null && t.conn!.down.isNotEmpty) {
                    t.deliver();
                  }
                  t.fates!.checkKnown();
                }
                now += strokeSpacingMs;
                for (final t in tabs) {
                  t.pump(now);
                }
              }
            }

            List<List<Object?>> strokesOf(Map<int, ServerStroke> strokes) => [
              for (final MapEntry(key: n, value: s) in strokes.entries)
                [n, s.color, s.width, s.points, true, s.runs, null],
            ];
            void expectBoards(List<List<Object?>> server, String when) {
              for (final t in tabs) {
                expect(
                  [
                    for (final s in t.board.strokes)
                      [
                        s.number,
                        s.color,
                        s.width,
                        s.points,
                        s.done,
                        s.parts,
                        s.exact,
                      ],
                  ],
                  server,
                  reason: 'seed $seed, tab ${t.tab}, $when',
                );
                expect(t.board.drawing, isNull, reason: 'seed $seed');
                expect(t.board.unstarted, isNull, reason: 'seed $seed');
                expect(t.board.unsure, isEmpty, reason: 'seed $seed');
                expect(t.unsaved, isFalse, reason: 'seed $seed');
              }
            }

            settle();
            final server = strokesOf(room.strokes);
            expectBoards(server, 'settled');
            expect(
              strokesOf(room.stored?.strokes ?? const {}),
              server,
              reason: 'seed $seed: stored',
            );
            everyoneLeaves();
            settle();
            expectBoards(server, 'brought back');
            expect(room.twice, 0, reason: 'seed $seed: applied twice');
            expect(room.discarded, 0, reason: 'seed $seed: past 10,000 px');

            add('strokes', room.strokes.length);
            add('restarts', room.restarts);
            add('emptied', room.emptied);
            add('deleted', room.deleted);
            add('failed saves', room.failed);
            add('caught up', room.caughtUp);
            add('unsaved changes gone', room.lostSaves);
            add('erased before the catch-up', room.goneThenSaved);
            for (final t in tabs) {
              add('losses', t.losses);
              t.fates!.counts.forEach(add);
            }
          }
          // ignore: avoid_print
          print(
            'P3 with saving: ${[for (final k in n.keys.toList()..sort()) '$k ${n[k]}'].join(', ')}',
          );
          // Each kind of event and each row of both tables, with and without
          // the notice at the loss, happened often enough.
          const floors = {
            'losses': 3000,
            'cut short': 35,
            'cut short unsaved': 12,
            'restarts': 400,
            'emptied': 600,
            'deleted': 80,
            'failed saves': 1200,
            'caught up': 200,
            'unsaved changes gone': 200,
            'erased before the catch-up': 18,
            'record': 850,
            'no record': 600,
            'ahead': 100,
            'beyond': 250,
            'S1 with': 500,
            'S1 without': 1200,
            'S2 with': 12,
            'S2 without': 50,
            'S3 with': 120,
            'S3 without': 2000,
            'S4 with': 24,
            'S4 without': 70,
            'S5 with': 250,
            'S5 without': 500,
            'S5 with, new life': 250,
            'S5 without, new life': 600,
            'R1 with': 350,
            'R1 without': 800,
            'R2 with': 120,
            'R2 without': 270,
            'R3 with': 25,
            'R3 without': 370,
            'R4 with': 130,
            'R4 without': 240,
          };
          floors.forEach(
            (what, floor) =>
                expect(n[what] ?? 0, greaterThanOrEqualTo(floor), reason: what),
          );
        },
      );
    },
  );
}
