import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;

import 'protocol.g.dart';

/// [number]: the stroke's identity given by the server (003 D2), null while
/// the tab's own stroke is unanswered; [local]: an id for the tab's own strokes; [points]: flat
/// `[x0, y0, x1, y1, …]` board positions; [before]: points drawn in an
/// earlier part of the same press (0, or k − 1 for the second part of a
/// stroke cut after its k-th point, 004 FR-8, FR-14).
typedef Stroke = ({
  int? number,
  int? local,
  int color,
  double width,
  List<double> points,
  bool done,
  int before,
});

/// [strokes] in paint order: numbered strokes by ascending identity (gaps
/// allowed), then the tab's own unanswered strokes, oldest first (D3, 003
/// D4). [drawing]: `local` of the own stroke in progress (answers are
/// matched to own strokes by the outbox, 004 D6); [color], [width]: the
/// selection; [notice]: the stroke-limit notice shows (FR-23,
/// FR-24); [erasing]: the tool (003 FR-3); [eraser]: the selected hit distance
/// (003 FR-25); [erase]: the erase in progress, its path's last position and
/// its hit distance (003 D8); [unstarted]: the local of a second part in
/// progress whose start is not made yet: its first new point makes it (004
/// D7).
typedef Board = ({
  List<Stroke> strokes,
  int? drawing,
  int? lastPointMs,
  int nextLocal,
  int color,
  double width,
  bool notice,
  bool erasing,
  double eraser,
  ({Offset at, double hit})? erase,
  int? unstarted,
});

/// [send]: the messages to queue, each `points` carrying one point.
typedef StrokeStep = ({Board board, List<Message> send});

/// [removed]: the strokes an erase removed from the board, in removal order.
typedef BoardStep = ({Board board, List<Message> send, List<Stroke> removed});

const eraserHits = [4.0, 12.0, 24.0]; // Small, Medium, Large (003 FR-26)
const defaultEraserHit = 12.0; // 003 FR-24

const maxStrokePoints = 500; // FR-22
const maxStrokes = 500; // FR-23
const pointSpacingMs = 16; // Definitions: point

const Board emptyBoard = (
  strokes: [],
  drawing: null,
  lastPointMs: null,
  nextLocal: 0,
  color: 0,
  width: 4,
  notice: false,
  erasing: false,
  eraser: defaultEraserHit,
  erase: null,
  unstarted: null,
);

/// No strokes; the own cursor color and Medium selected (FR-8, FR-12);
/// drawing and the Medium eraser (003 FR-2, FR-24).
Board admittedBoard(int ownColor) => (
  strokes: const [],
  drawing: null,
  lastPointMs: null,
  nextLocal: 0,
  color: ownColor,
  width: 4,
  notice: false,
  erasing: false,
  eraser: defaultEraserHit,
  erase: null,
  unstarted: null,
);

/// The selection changed (RoomClient's selectColor/selectWidth); strokes
/// already started keep theirs (FR-9, FR-13); selects drawing (003 FR-4).
Board withSelection(Board b, {int? color, double? width}) =>
    _copy(b, color: color, width: width, erasing: false);

/// The eraser control ([erasing]) and the eraser size controls ([hit]); an
/// erase in progress keeps its own hit distance (003 FR-3, FR-4, FR-25).
Board withEraser(Board b, {bool? erasing, double? hit}) =>
    _copy(b, erasing: erasing, eraser: hit);

/// A server `start`/`points`/`end`/`erase` (plan: Algorithm, client board;
/// 003 D4); anything else, `accepted`/`refused` included (see [answerStroke],
/// 004 D6), or anything that doesn't fit returns [b] unchanged (002 FR-17 to
/// FR-20; FR-14, FR-16, FR-19, FR-29).
Board applyStrokeMessage(Board b, Message m) {
  final n = m.stroke;
  final ps = m.points;
  final numbered = b.strokes.takeWhile((s) => s.number != null).length;
  final last = numbered == 0 ? -1 : b.strokes[numbered - 1].number!;
  final i = n == null ? -1 : b.strokes.indexWhere((s) => s.number == n);
  final s = i < 0 ? null : b.strokes[i];
  bool pointsOk() => ps != null && ps.isNotEmpty && ps.length.isEven;
  return switch (m.type) {
    MessageType.START
        when n != null &&
            n > last &&
            m.color != null &&
            m.width != null &&
            pointsOk() =>
      _copy(
        b,
        strokes: [...b.strokes]
          ..insert(numbered, (
            number: n,
            local: null,
            color: m.color!,
            width: m.width!,
            points: ps!,
            done: false,
            before: 0,
          )),
      ),
    MessageType.POINTS when s != null && !s.done && pointsOk() => _copy(
      b,
      strokes: _replace(
        b.strokes,
        i,
        _stroke(s, points: [...s.points, ...ps!]),
      ),
    ),
    MessageType.END when s != null => _copy(
      b,
      strokes: _replace(b.strokes, i, _stroke(s, done: true)),
    ),
    MessageType.ERASE => _erase(b, m.strokes ?? const []),
    _ => b,
  };
}

/// The answer to own stroke [local]'s start, on the board or not (004 D6):
/// [number] numbers it and moves it right after the numbered strokes, if
/// above the last of them (stacking by identity, 002 FR-18, FR-28; 003 D4);
/// null (refused) removes it, ends it if in progress and shows the notice
/// (002 FR-24; 004 FR-16).
Board answerStroke(Board b, int local, int? number) {
  final o = b.strokes.indexWhere((s) => s.local == local);
  if (number == null) {
    return _copy(
      b,
      strokes: o >= 0 ? ([...b.strokes]..removeAt(o)) : null,
      drawing: o >= 0 && b.drawing == local ? null : b.drawing,
      notice: true,
    );
  }
  if (o < 0) return b;
  final rest = [...b.strokes]..removeAt(o);
  final numbered = rest.takeWhile((s) => s.number != null).length;
  final last = numbered == 0 ? -1 : rest[numbered - 1].number!;
  if (number <= last) return b;
  return _copy(
    b,
    strokes: rest..insert(numbered, _stroke(b.strokes[o], number: number)),
  );
}

/// Removes the numbered strokes named in [ns] (FR-14).
Board _erase(Board b, List<int> ns) =>
    _removeWhere(b, (s) => s.number != null && ns.contains(s.number)).board;

/// Removes the strokes [gone] picks, in board order; the notice hides if any
/// was removed and fewer than 500 remain (003 FR-19). [b] itself if none.
({Board board, List<Stroke> removed}) _removeWhere(
  Board b,
  bool Function(Stroke) gone,
) {
  final removed = <Stroke>[], kept = <Stroke>[];
  for (final s in b.strokes) {
    (gone(s) ? removed : kept).add(s);
  }
  if (removed.isEmpty) return (board: b, removed: const []);
  return (
    board: _copy(
      b,
      strokes: kept,
      notice: b.notice && kept.length >= maxStrokes,
    ),
    removed: removed,
  );
}

/// A press over the board (for erasing, [erasingGesture]) at [p]: starts a
/// stroke or an erase by the tool; ignored while either is in progress (a
/// second finger, 003 FR-5 to FR-7).
BoardStep pressBoard(Board b, Offset p, int nowMs) {
  if (b.drawing != null || b.erase != null) return _none(b);
  if (!b.erasing) return _drawn(pressStroke(b, p, nowMs));
  return _along(_copy(b, erase: (at: p, hit: b.eraser)), p);
}

/// A pointer move; [p] null when not over the board, which ends the stroke or
/// the erase in progress (003 FR-6, FR-8, FR-9).
BoardStep moveBoard(Board b, Offset? p, int nowMs) {
  if (b.drawing != null) return _drawn(moveStroke(b, p, nowMs));
  if (b.erase == null) return _none(b);
  if (p == null) return _none(endErase(b));
  return _along(b, p);
}

/// The button released; the release position adds nothing to the eraser
/// path (003 FR-9, Definitions: eraser path).
BoardStep releaseBoard(Board b, Offset? p, int nowMs) {
  if (b.drawing != null) return _drawn(releaseStroke(b, p, nowMs));
  return _none(endErase(b));
}

/// The erase in progress ends (connection lost, 003 FR-9, FR-32).
Board endErase(Board b) => b.erase == null ? b : _copy(b, erase: null);

/// The current or next gesture erases, so "over the board for erasing"
/// applies (003 Definitions).
bool erasingGesture(Board b) =>
    b.erase != null || (b.drawing == null && b.erasing);

/// Removes every finished stroke the eraser path's new part (from the erase's
/// last position to [p]) touches, then moves the erase to [p] (003 FR-7,
/// FR-8, FR-10).
BoardStep _along(Board b, Offset p) {
  final e = b.erase!;
  final r = _removeWhere(b, (s) => s.done && touches(e.at, p, e.hit, s));
  return (
    board: _copy(r.board, erase: (at: p, hit: e.hit)),
    send: const [],
    removed: r.removed,
  );
}

BoardStep _none(Board b) => (board: b, send: const [], removed: const []);
BoardStep _drawn(StrokeStep r) =>
    (board: r.board, send: r.send, removed: const []);

/// The segment [a]–[b] (a point when equal) comes within [hit] + half the
/// stroke's width of its centre line, inclusive (003 Definitions: touches,
/// FR-26).
// ponytail: scans every segment of every stroke (plan D6, about 250,000
// cheap comparisons on a full board); add a grid index if NFR-4 fails.
bool touches(Offset a, Offset b, double hit, Stroke s) {
  final r = hit + s.width / 2;
  final r2 = r * r;
  final ps = s.points;
  if (ps.length == 2) return _pointSegment2(Offset(ps[0], ps[1]), a, b) <= r2;
  final left = (a.dx < b.dx ? a.dx : b.dx) - r;
  final right = (a.dx > b.dx ? a.dx : b.dx) + r;
  final top = (a.dy < b.dy ? a.dy : b.dy) - r;
  final bottom = (a.dy > b.dy ? a.dy : b.dy) + r;
  for (var i = 2; i + 1 < ps.length; i += 2) {
    final px = ps[i - 2], py = ps[i - 1], qx = ps[i], qy = ps[i + 1];
    if (px < left && qx < left ||
        px > right && qx > right ||
        py < top && qy < top ||
        py > bottom && qy > bottom) {
      continue;
    }
    if (_segmentSegment2(a, b, Offset(px, py), Offset(qx, qy)) <= r2) {
      return true;
    }
  }
  return false;
}

/// Squared distance from [p] to the segment [a]–[b].
double _pointSegment2(Offset p, Offset a, Offset b) {
  final d = b - a;
  final len2 = d.dx * d.dx + d.dy * d.dy;
  var t = len2 == 0 ? 0.0 : ((p - a).dx * d.dx + (p - a).dy * d.dy) / len2;
  t = t.clamp(0.0, 1.0);
  return (p - (a + d * t)).distanceSquared;
}

/// Squared distance between the segments [a]–[b] and [p]–[q]: 0 if they
/// cross, else the least end-point-to-segment distance.
double _segmentSegment2(Offset a, Offset b, Offset p, Offset q) {
  double cross(Offset o, Offset u, Offset v) =>
      (u.dx - o.dx) * (v.dy - o.dy) - (u.dy - o.dy) * (v.dx - o.dx);
  if (cross(a, b, p) * cross(a, b, q) < 0 &&
      cross(p, q, a) * cross(p, q, b) < 0) {
    return 0;
  }
  final ds = [
    _pointSegment2(a, p, q),
    _pointSegment2(b, p, q),
    _pointSegment2(p, a, b),
    _pointSegment2(q, a, b),
  ];
  return ds.reduce((x, y) => x < y ? x : y);
}

/// The bounding box of the stroke's points, inflated by half its width (D7).
Rect strokeBounds(Stroke s) {
  final ps = s.points;
  var l = ps[0], t = ps[1], r = ps[0], btm = ps[1];
  for (var i = 2; i + 1 < ps.length; i += 2) {
    if (ps[i] < l) l = ps[i];
    if (ps[i] > r) r = ps[i];
    if (ps[i + 1] < t) t = ps[i + 1];
    if (ps[i + 1] > btm) btm = ps[i + 1];
  }
  return Rect.fromLTRB(l, t, r, btm).inflate(s.width / 2);
}

/// Whether [a] and [b] are drawn alike: equal color, width and points, by
/// value (at once when both hold the same list object). The other fields
/// don't show (004 D14, FR-14 to FR-17).
bool samePicture(Stroke a, Stroke b) =>
    a.color == b.color && a.width == b.width && listEquals(a.points, b.points);

/// The image cache's plan, both lists of identities in paint order: the
/// [cached] ones no longer in [prefix] (removed) and how many leading
/// [prefix] strokes the cache already holds (kept); null if the cache must be
/// rebuilt (D7).
({List<int> removed, int kept})? planCache(List<int> cached, List<int> prefix) {
  final inPrefix = prefix.toSet();
  final removed = [
    for (final id in cached)
      if (!inPrefix.contains(id)) id,
  ];
  final kept = [
    for (final id in cached)
      if (inPrefix.contains(id)) id,
  ];
  for (var i = 0; i < kept.length; i++) {
    if (kept[i] != prefix[i]) return null;
  }
  return (removed: removed, kept: kept.length);
}

/// A press over the board at [p]: starts an own stroke in the selected color
/// and width, unless one is in progress or the board has 500 strokes (FR-1,
/// FR-9, FR-13, FR-23); starting one hides the notice (003 FR-31).
StrokeStep pressStroke(Board b, Offset p, int nowMs) {
  if (b.drawing != null) return (board: b, send: const []);
  if (strokeCount(b) >= maxStrokes) {
    return (board: _copy(b, notice: true), send: const []);
  }
  final pt = _round(p);
  final stroke = (
    number: null,
    local: b.nextLocal,
    color: b.color,
    width: b.width,
    points: pt,
    done: false,
    before: 0,
  );
  return (
    board: _copy(
      b,
      strokes: [...b.strokes, stroke],
      drawing: b.nextLocal,
      lastPointMs: nowMs,
      nextLocal: b.nextLocal + 1,
      notice: false,
    ),
    send: [
      Message(
        type: MessageType.START,
        color: b.color,
        width: b.width,
        points: pt,
      ),
    ],
  );
}

/// A pointer move; [p] is null when not over the board, which ends the
/// stroke. A point is recorded only 16 ms or more after the previous one
/// (FR-2, FR-3, FR-22, FR-28).
StrokeStep moveStroke(Board b, Offset? p, int nowMs) {
  if (b.drawing == null) return (board: b, send: const []);
  if (p == null) return _end(b, const []);
  if (nowMs - b.lastPointMs! < pointSpacingMs) {
    return (board: b, send: const []);
  }
  return _record(b, _round(p), nowMs);
}

/// The button released at [p] (null when not over the board): records [p]
/// if it differs from the last point, then ends the stroke (FR-3).
StrokeStep releaseStroke(Board b, Offset? p, int nowMs) {
  if (b.drawing == null) return (board: b, send: const []);
  final last = b.strokes[_own(b)].points;
  final pt = p == null ? null : _round(p);
  if (pt == null ||
      (pt[0] == last[last.length - 2] && pt[1] == last[last.length - 1])) {
    return _end(b, const []);
  }
  final r = _record(b, pt, nowMs);
  return r.board.drawing == null ? r : _end(r.board, r.send);
}

/// The own stroke in progress ends; nothing to send (connection lost, FR-3,
/// FR-6). An unstarted second part, which has no new point, is removed
/// (004 FR-14, D7).
Board endOwnStroke(Board b) {
  if (b.drawing == null) return b;
  final i = _own(b);
  if (b.unstarted != null) {
    return _copy(
      b,
      strokes: [...b.strokes]..removeAt(i),
      drawing: null,
      unstarted: null,
    );
  }
  return _copy(
    b,
    strokes: _replace(b.strokes, i, _stroke(b.strokes[i], done: true)),
    drawing: null,
  );
}

/// Strokes on the board, finished and in progress (FR-23).
int strokeCount(Board b) => b.strokes.length;

/// How many leading strokes are numbered and finished (the image cache, D7).
int finishedPrefix(Board b) =>
    b.strokes.takeWhile((s) => s.number != null && s.done).length;

/// Inside the board and outside every [excluded] rectangle (Definitions:
/// over the board).
bool overBoard(Offset p, Size board, List<Rect> excluded) =>
    (Offset.zero & board).contains(p) && !excluded.any((r) => r.contains(p));

/// Rounded to 0.1 logical px on each axis (D4).
List<double> _round(Offset p) => [
  (p.dx * 10).round() / 10,
  (p.dy * 10).round() / 10,
];

/// Index of the own stroke in progress; only while [Board.drawing] is set.
int _own(Board b) => b.strokes.indexWhere((s) => s.local == b.drawing);

/// Appends [pt] to the own stroke in progress; the 500th point since the
/// press, counting an earlier part's ([Stroke.before]), ends it (FR-22; 004
/// FR-8). An unstarted second part's first new point makes its start first,
/// at the part's single point (004 D7).
StrokeStep _record(Board b, List<double> pt, int nowMs) {
  final i = _own(b);
  final s = b.strokes[i];
  final points = [...s.points, ...pt];
  final next = _copy(
    b,
    strokes: _replace(b.strokes, i, _stroke(s, points: points)),
    lastPointMs: nowMs,
    unstarted: null,
  );
  final send = [
    if (b.unstarted != null)
      Message(
        type: MessageType.START,
        color: s.color,
        width: s.width,
        points: s.points.sublist(0, 2),
      ),
    Message(type: MessageType.POINTS, points: pt),
  ];
  return points.length ~/ 2 + s.before < maxStrokePoints
      ? (board: next, send: send)
      : _end(next, send);
}

/// Ends the own stroke in progress after [send]; an unstarted second part
/// (no new point) is removed and sends nothing (004 FR-14).
StrokeStep _end(Board b, List<Message> send) => (
  board: endOwnStroke(b),
  send: b.unstarted != null
      ? const []
      : [
          ...send,
          Message(type: MessageType.END),
        ],
);

List<Stroke> _replace(List<Stroke> l, int i, Stroke s) => [...l]..[i] = s;

Stroke _stroke(Stroke s, {int? number, List<double>? points, bool? done}) => (
  number: number ?? s.number,
  local: s.local,
  color: s.color,
  width: s.width,
  points: points ?? s.points,
  done: done ?? s.done,
  before: s.before,
);

const _keep = Object();

Board _copy(
  Board b, {
  List<Stroke>? strokes,
  Object? drawing = _keep,
  int? lastPointMs,
  int? nextLocal,
  int? color,
  double? width,
  bool? notice,
  bool? erasing,
  double? eraser,
  Object? erase = _keep,
  Object? unstarted = _keep,
}) => (
  strokes: strokes ?? b.strokes,
  drawing: identical(drawing, _keep) ? b.drawing : drawing as int?,
  lastPointMs: lastPointMs ?? b.lastPointMs,
  nextLocal: nextLocal ?? b.nextLocal,
  color: color ?? b.color,
  width: width ?? b.width,
  notice: notice ?? b.notice,
  erasing: erasing ?? b.erasing,
  eraser: eraser ?? b.eraser,
  erase: identical(erase, _keep)
      ? b.erase
      : erase as ({Offset at, double hit})?,
  unstarted: identical(unstarted, _keep) ? b.unstarted : unstarted as int?,
);
