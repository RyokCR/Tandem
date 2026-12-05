import 'dart:ui';

import 'protocol.g.dart';

/// [number]: the server's stroke number (D3), null while the tab's own stroke
/// is unanswered; [local]: an id for the tab's own strokes; [points]: flat
/// `[x0, y0, x1, y1, …]` board positions.
typedef Stroke = ({
  int? number,
  int? local,
  int color,
  double width,
  List<double> points,
  bool done,
});

/// [strokes] in paint order: numbered strokes by number (0..n-1), then the
/// tab's own unanswered strokes, oldest first (D3). [drawing]: `local` of the
/// own stroke in progress; [color], [width]: the selection; [notice]: the
/// stroke-limit notice shows (FR-23, FR-24).
typedef Board = ({
  List<Stroke> strokes,
  int? drawing,
  int? lastPointMs,
  int nextLocal,
  int color,
  double width,
  bool notice,
});

/// [send]: the messages to queue, each `points` carrying one point.
typedef StrokeStep = ({Board board, List<Message> send});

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
);

/// No strokes; the own cursor color and Medium selected (FR-8, FR-12).
Board admittedBoard(int ownColor) => (
  strokes: const [],
  drawing: null,
  lastPointMs: null,
  nextLocal: 0,
  color: ownColor,
  width: 4,
  notice: false,
);

/// The selection changed (RoomClient's selectColor/selectWidth); strokes
/// already started keep theirs (FR-9, FR-13).
Board withSelection(Board b, {int? color, double? width}) => (
  strokes: b.strokes,
  drawing: b.drawing,
  lastPointMs: b.lastPointMs,
  nextLocal: b.nextLocal,
  color: color ?? b.color,
  width: width ?? b.width,
  notice: b.notice,
);

/// A server `start`/`points`/`end`/`accepted`/`refused` (plan: Algorithm,
/// client board); anything that doesn't fit returns [b] unchanged (FR-17 to
/// FR-20, FR-24).
Board applyStrokeMessage(Board b, Message m) {
  final n = m.stroke;
  final ps = m.points;
  final numbered = b.strokes.takeWhile((s) => s.number != null).length;
  final own = numbered < b.strokes.length ? b.strokes[numbered] : null;
  final s = n != null && n >= 0 && n < numbered ? b.strokes[n] : null;
  bool pointsOk() => ps != null && ps.isNotEmpty && ps.length.isEven;
  return switch (m.type) {
    MessageType.START
        when n == numbered &&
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
          )),
      ),
    MessageType.POINTS when s != null && !s.done && pointsOk() => _copy(
      b,
      strokes: _replace(
        b.strokes,
        n!,
        _stroke(s, points: [...s.points, ...ps!]),
      ),
    ),
    MessageType.END when s != null => _copy(
      b,
      strokes: _replace(b.strokes, n!, _stroke(s, done: true)),
    ),
    MessageType.ACCEPTED when own != null && n == numbered => _copy(
      b,
      strokes: _replace(b.strokes, numbered, _stroke(own, number: n)),
    ),
    MessageType.REFUSED when own != null => _copy(
      b,
      strokes: [...b.strokes]..removeAt(numbered),
      drawing: b.drawing == own.local ? null : b.drawing,
      notice: true,
    ),
    _ => b,
  };
}

/// A press over the board at [p]: starts an own stroke in the selected color
/// and width, unless one is in progress or the board has 500 strokes (FR-1,
/// FR-9, FR-13, FR-23).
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
  );
  return (
    board: _copy(
      b,
      strokes: [...b.strokes, stroke],
      drawing: b.nextLocal,
      lastPointMs: nowMs,
      nextLocal: b.nextLocal + 1,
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
/// FR-6).
Board endOwnStroke(Board b) {
  if (b.drawing == null) return b;
  final i = _own(b);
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

/// Appends [pt] to the own stroke in progress; the 500th point ends it
/// (FR-22).
StrokeStep _record(Board b, List<double> pt, int nowMs) {
  final i = _own(b);
  final s = b.strokes[i];
  final points = [...s.points, ...pt];
  final next = _copy(
    b,
    strokes: _replace(b.strokes, i, _stroke(s, points: points)),
    lastPointMs: nowMs,
  );
  final send = [Message(type: MessageType.POINTS, points: pt)];
  return points.length < 2 * maxStrokePoints
      ? (board: next, send: send)
      : _end(next, send);
}

/// Ends the own stroke in progress after [send].
StrokeStep _end(Board b, List<Message> send) => (
  board: endOwnStroke(b),
  send: [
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
);

const _keep = Object();

Board _copy(
  Board b, {
  List<Stroke>? strokes,
  Object? drawing = _keep,
  int? lastPointMs,
  int? nextLocal,
  bool? notice,
}) => (
  strokes: strokes ?? b.strokes,
  drawing: identical(drawing, _keep) ? b.drawing : drawing as int?,
  lastPointMs: lastPointMs ?? b.lastPointMs,
  nextLocal: nextLocal ?? b.nextLocal,
  color: b.color,
  width: b.width,
  notice: notice ?? b.notice,
);
