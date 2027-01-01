import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'colors.dart';
import 'room_client.dart' show Notices;
import 'room_state.dart';
import 'stretches.dart';
import 'strokes.dart';

/// The one screen: status bar on top, the board below it (plan: Interface).
class BoardScreen extends StatefulWidget {
  const BoardScreen({
    super.key,
    required this.state,
    required this.board,
    required this.notices,
    required this.onPointer,
    required this.onStrokeDown,
    required this.onStrokeMove,
    required this.onStrokeUp,
    required this.onSelectColor,
    required this.onSelectWidth,
    required this.onToggleEraser,
    required this.onToggleStrokeEraser,
    required this.onSelectEraserSize,
    required this.onStartNewBoard,
  });

  final ValueListenable<RoomState> state;
  final ValueListenable<Board> board;

  /// Whether the not-saved notice and the can't-load message show (006 FR-19,
  /// FR-21).
  final ValueListenable<Notices> notices;

  /// The pointer's board position, or null when it left the board.
  final ValueChanged<Offset?> onPointer;

  /// Drawing (RoomClient's strokeDown/strokeMove/strokeUp): a board position,
  /// or null when the pointer is not over the board.
  final ValueChanged<Offset> onStrokeDown;
  final ValueChanged<Offset?> onStrokeMove;
  final ValueChanged<Offset?> onStrokeUp;

  /// The stroke color (0..9) or width (2, 4, 8) chosen with a control
  /// (RoomClient's selectColor/selectWidth, FR-9, FR-13).
  final ValueChanged<int> onSelectColor;
  final ValueChanged<double> onSelectWidth;

  /// The eraser control, the Stroke eraser control and the eraser size
  /// controls, by hit distance (RoomClient's toggleEraser,
  /// toggleStrokeEraser and selectEraserSize; 003 FR-3, FR-4, FR-25; 005
  /// FR-25, FR-27, FR-29).
  final VoidCallback onToggleEraser;
  final VoidCallback onToggleStrokeEraser;
  final ValueChanged<double> onSelectEraserSize;
  final VoidCallback onStartNewBoard;

  @override
  State<BoardScreen> createState() => _BoardScreenState();
}

/// The stroke-limit notice (spec 002 Definitions, FR-23, FR-24).
const strokeLimitNotice = 'No more strokes can be added to this board.';

/// The not-saved notice and the can't-load message (spec 006 Definitions,
/// FR-19, FR-21).
const notSavedNotice =
    "This board isn't being saved right now. New changes may be lost.";
const cantLoadMessage =
    "This board can't be loaded right now. Tandem will keep trying.";

/// The stroke widths' names (spec 002 Definitions).
const _widths = [(2.0, 'Thin'), (4.0, 'Medium'), (8.0, 'Thick')];

/// The eraser sizes' names, as [eraserHits] (003 Definitions, NFR-2).
const _sizeNames = ['Small', 'Medium', 'Large'];

class _BoardScreenState extends State<BoardScreen> {
  Status? _announced;
  var _shown = const <String>[];
  Offset? _reported;
  final _cache = _StrokeCache();
  final _toolbar = GlobalKey(), _sizes = GlobalKey();

  /// Each notice's box, in the order they are stacked.
  final _boxes = {
    for (final text in [strokeLimitNotice, notSavedNotice, cantLoadMessage])
      text: GlobalKey(),
  };

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_announce);
    widget.board.addListener(_announceNotices);
    widget.notices.addListener(_announceNotices);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _announce();
      _announceNotices();
    });
  }

  @override
  void dispose() {
    widget.state.removeListener(_announce);
    widget.board.removeListener(_announceNotices);
    widget.notices.removeListener(_announceNotices);
    _cache.clear();
    super.dispose();
  }

  /// The notices that apply, in the order they are stacked (006 FR-28).
  List<String> _applying() => [
    if (widget.board.value.notice) strokeLimitNotice,
    if (widget.notices.value.unsaved) notSavedNotice,
    if (widget.notices.value.cantLoad) cantLoadMessage,
  ];

  /// Each notice, each time it goes from hidden to shown (NFR-3; 003 FR-19;
  /// 006 NFR-4).
  void _announceNotices() {
    if (!mounted) return;
    final before = _shown;
    _shown = _applying();
    for (final text in _shown) {
      if (before.contains(text)) continue;
      SemanticsService.sendAnnouncement(
        View.of(context),
        text,
        TextDirection.ltr,
      );
    }
  }

  /// Every status, the first one included, is announced once; focus is left
  /// alone (NFR-3, D10).
  void _announce() {
    final s = widget.state.value.status;
    if (!mounted || s == _announced) return;
    _announced = s;
    SemanticsService.sendAnnouncement(
      View.of(context),
      statusText(s),
      TextDirection.ltr,
    );
  }

  /// Reports only changes, so staying off the board reports "left" once.
  void _report(Offset? p) {
    if (p == _reported) return;
    _reported = p;
    widget.onPointer(p);
  }

  @override
  Widget build(BuildContext context) => Material(
    color: boardBackground,
    child: ValueListenableBuilder(
      valueListenable: widget.state,
      builder: (context, room, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _statusBar(room.status),
          Expanded(child: _board(room)),
        ],
      ),
    ),
  );

  Widget _statusBar(Status s) => ColoredBox(
    color: statusBackground,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Wrap(
        spacing: 16,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(statusText(s), style: const TextStyle(color: statusForeground)),
          if (s == Status.invalidLink || s == Status.roomFull)
            OutlinedButton(
              onPressed: widget.onStartNewBoard,
              style: OutlinedButton.styleFrom(
                foregroundColor: statusForeground,
                side: const BorderSide(color: statusForeground),
              ),
              child: const Text('Start a new board'),
            ),
        ],
      ),
    ),
  );

  Widget _board(RoomState room) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final bounds = Offset.zero & size;
      // Dragging can report positions beyond the board: those are "left".
      void at(PointerEvent e) =>
          _report(bounds.contains(e.localPosition) ? e.localPosition : null);
      // The toolbar rows and the notices, where shown, are not over the board
      // (Definitions), except the notices for an erase (003 Q20; 006 FR-28);
      // read from their render boxes.
      final area = context.findRenderObject();
      Rect? rectOf(GlobalKey k) {
        final box = k.currentContext?.findRenderObject() as RenderBox?;
        return box == null
            ? null
            : box.localToGlobal(Offset.zero, ancestor: area) & box.size;
      }

      Offset? over(PointerEvent e) =>
          overBoard(e.localPosition, size, [
            ?rectOf(_toolbar),
            ?rectOf(_sizes),
            if (!erasingGesture(widget.board.value))
              for (final box in _boxes.values) ?rectOf(box),
          ])
          ? e.localPosition
          : null;
      // Mouse primary button, touch or pen contact (Definitions: drawing).
      bool primary(PointerEvent e) => e.buttons & kPrimaryButton != 0;
      return MouseRegion(
        onHover: at,
        onExit: (_) => _report(null),
        child: Listener(
          onPointerDown: (e) {
            at(e);
            final p = over(e);
            if (primary(e) && p != null) widget.onStrokeDown(p);
          },
          onPointerMove: (e) {
            at(e);
            // Another button still held after the primary one was released.
            primary(e)
                ? widget.onStrokeMove(over(e))
                : widget.onStrokeUp(over(e));
          },
          onPointerUp: (e) {
            widget.onStrokeUp(over(e));
            if (e.kind == PointerDeviceKind.touch) _report(null);
          },
          onPointerCancel: (_) {
            widget.onStrokeMove(null);
            _report(null);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Stack(
                key: const Key('board'),
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _Strokes(
                        widget.board,
                        _cache,
                        MediaQuery.devicePixelRatioOf(context),
                      ),
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(painter: _Cursors(room.cursors)),
                  ),
                ],
              ),
              // Not while Connecting (004 FR-9) or once updated (005 FR-33:
              // a focused control loses focus as it leaves the tree); while
              // Reconnecting as while Connected (004 FR-7).
              if (room.status == Status.connected ||
                  room.status == Status.reconnecting)
                Positioned(
                  left: 8,
                  top: 8,
                  child: ValueListenableBuilder(
                    valueListenable: widget.board,
                    builder: (_, b, _) => _controls(b),
                  ),
                ),
              Positioned(
                left: 8,
                top: 56, // below the toolbar with an 8 px margin
                right: 8,
                child: ListenableBuilder(
                  listenable: Listenable.merge([widget.board, widget.notices]),
                  builder: (_, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      for (final text in _applying()) _noticeBox(text),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  /// The toolbar: 10 color controls, the 3 width controls, the eraser
  /// control and the Stroke eraser control, 40 px each, edge to edge on white
  /// so strokes under it don't touch them; while either eraser is selected,
  /// the 3 eraser size controls, 64 px each, in a second white row beside it,
  /// top-aligned (plan: Interface, D8; FR-7, FR-11, NFR-3; 003 FR-1, FR-23,
  /// FR-27, NFR-2; 005 FR-6, FR-25, NFR-3).
  Widget _controls(Board b) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ColoredBox(
        key: _toolbar,
        color: boardBackground,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, name) in strokeColorNames.indexed)
              _Control(
                name: name,
                selected: b.color == i,
                onSelect: () => widget.onSelectColor(i),
                swatch: cursorColors[i],
              ),
            for (final (w, name) in _widths)
              _Control(
                name: name,
                selected: b.width == w,
                onSelect: () => widget.onSelectWidth(w),
                line: w,
              ),
            _Control(
              name: 'Eraser',
              selected: b.tool == Tool.erase,
              onSelect: widget.onToggleEraser,
              glyph: Tool.erase,
            ),
            _Control(
              name: 'Stroke eraser',
              selected: b.tool == Tool.strokeErase,
              onSelect: widget.onToggleStrokeEraser,
              glyph: Tool.strokeErase,
            ),
          ],
        ),
      ),
      if (b.tool != Tool.draw)
        ColoredBox(
          key: _sizes,
          color: boardBackground,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, hit) in eraserHits.indexed)
                _Control(
                  name: '${_sizeNames[i]} eraser',
                  selected: b.eraser == hit,
                  onSelect: () => widget.onSelectEraserSize(hit),
                  dot: hit * 2,
                ),
            ],
          ),
        ),
    ],
  );

  Widget _noticeBox(String text) => ColoredBox(
    key: _boxes[text],
    color: statusBackground,
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Text(text, style: const TextStyle(color: statusForeground)),
    ),
  );
}

/// One 40 px control (64 px for an eraser size [dot]): a button with its
/// name and selected state for screen readers, in the toolbar's exclusive
/// group except the two eraser controls ([glyph], toggles); Tab reaches it,
/// Enter and Space (ActivateIntent, and Enter's ButtonActivateIntent on the
/// web) select it (NFR-3; 003 NFR-2; 005 NFR-3).
class _Control extends StatefulWidget {
  const _Control({
    required this.name,
    required this.selected,
    required this.onSelect,
    this.swatch,
    this.line,
    this.glyph,
    this.dot,
  });

  final String name;
  final bool selected;
  final VoidCallback onSelect;
  final Color? swatch;
  final double? line;
  final Tool? glyph;
  final double? dot;

  @override
  State<_Control> createState() => _ControlState();
}

class _ControlState extends State<_Control> {
  var _focused = false;

  @override
  Widget build(BuildContext context) {
    final select = CallbackAction<Intent>(onInvoke: (_) => widget.onSelect());
    return Semantics(
      container: true,
      button: true,
      selected: widget.selected,
      inMutuallyExclusiveGroup: widget.glyph == null,
      label: widget.name,
      child: FocusableActionDetector(
        actions: {ActivateIntent: select, ButtonActivateIntent: select},
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        mouseCursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onSelect,
          child: SizedBox.square(
            dimension: widget.dot == null ? 40 : 64,
            child: CustomPaint(
              painter: _ControlPainter(
                widget.swatch,
                widget.line,
                widget.glyph,
                widget.dot,
                widget.selected,
                _focused,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A 24 px swatch (selected: a white check mark), a 20 px width line, an
/// eraser glyph ([paintToolGlyph]) or an eraser size dot; selected: a 2 px
/// ring, radius 15, or 2 px clear of a larger dot; focused: a 2 px square
/// outline 1–3 px inside the edge (plan: Interface, D8; 003 Interface; 005
/// Interface).
class _ControlPainter extends CustomPainter {
  _ControlPainter(
    this.swatch,
    this.line,
    this.glyph,
    this.dot,
    this.selected,
    this.focused,
  );

  final Color? swatch;
  final double? line, dot;
  final Tool? glyph;
  final bool selected, focused;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    final swatch = this.swatch, line = this.line;
    if (swatch != null) {
      canvas.drawCircle(c, 12, Paint()..color = swatch);
      if (selected) {
        canvas.drawPath(
          Path()
            ..moveTo(c.dx - 5, c.dy)
            ..lineTo(c.dx - 1.5, c.dy + 4)
            ..lineTo(c.dx + 5, c.dy - 4),
          stroke(boardBackground, 2)..strokeJoin = StrokeJoin.round,
        );
      }
    }
    if (line != null) {
      // 20 px long, caps included.
      canvas.drawLine(
        Offset(c.dx - 10 + line / 2, c.dy),
        Offset(c.dx + 10 - line / 2, c.dy),
        stroke(statusForeground, line),
      );
    }
    final glyph = this.glyph;
    if (glyph != null) paintToolGlyph(canvas, c, glyph);
    final dot = this.dot;
    if (dot != null) {
      canvas.drawCircle(c, dot / 2, Paint()..color = statusForeground);
    }
    if (selected) {
      canvas.drawCircle(
        c,
        max(15, (dot ?? 0) / 2 + 3),
        stroke(statusForeground, 2),
      );
    }
    if (focused) {
      canvas.drawRect(
        (Offset.zero & size).deflate(2),
        stroke(statusForeground, 2)..strokeCap = StrokeCap.butt,
      );
    }
  }

  @override
  bool shouldRepaint(_ControlPainter old) =>
      old.swatch != swatch ||
      old.line != line ||
      old.glyph != glyph ||
      old.dot != dot ||
      old.selected != selected ||
      old.focused != focused;
}

/// An eraser control's glyph centred on [at], in the toolbar color, no text
/// (005 D15, NFR-3): [Tool.erase], an outlined 18×10 rectangle turned 45°,
/// its lower third filled (003 Interface); [Tool.strokeErase], a 2 px wavy
/// line (a stroke) crossed by a 2 px slash from top left to bottom right.
void paintToolGlyph(Canvas canvas, Offset at, Tool tool) {
  Paint line() => Paint()
    ..color = statusForeground
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2;
  switch (tool) {
    case Tool.erase:
      canvas
        ..save()
        ..translate(at.dx, at.dy)
        ..rotate(-pi / 4)
        ..drawRect(
          Rect.fromCenter(center: Offset.zero, width: 18, height: 10),
          line(),
        )
        ..drawRect(
          const Rect.fromLTRB(-9, -5, -3, 5),
          Paint()..color = statusForeground,
        )
        ..restore();
    case Tool.strokeErase:
      // Two waves of amplitude 3 px over 22 px.
      final wave = Path()..moveTo(at.dx - 11, at.dy);
      for (var x = -10.5; x <= 11; x += 0.5) {
        wave.lineTo(at.dx + x, at.dy - 3 * sin(x * 2 * pi / 11));
      }
      canvas
        ..drawPath(
          wave,
          line()
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        )
        ..drawLine(
          at + const Offset(-8, -8),
          at + const Offset(8, 8),
          line()..strokeCap = StrokeCap.round,
        );
    case Tool.draw:
      break;
  }
}

/// The finished leading strokes as one image, and each of them as it was
/// drawn with its bounds (+1 px), by identity in paint order, kept until its
/// area is cleared (003 D7; 004 D14).
class _StrokeCache {
  ui.Image? image;
  final drawn = <int, ({Stroke stroke, Rect bounds})>{};
  Size? size;
  double? dpr;

  void clear() {
    image?.dispose();
    image = null;
    drawn.clear();
  }
}

/// Every stroke in board order (FR-4, FR-10, FR-14, FR-18), a stroke with
/// erased parts as its remaining pieces (005 FR-2, FR-5). The finished
/// leading strokes come from [cache], extended as more of them finish; an
/// erased one, or one whose picture is no longer the one drawn (a new room
/// life's, or a cut one's first part), is cleared from it by area, redrawing
/// only the cached strokes that overlap that area: for a stroke that only
/// lost parts, the area of the newly erased line ([cutBounds], 005 D12); the
/// rest are painted as paths (D7, NFR-4; 003 D7; 004 D14).
class _Strokes extends CustomPainter {
  _Strokes(this.board, this.cache, this.dpr) : super(repaint: board);

  final ValueListenable<Board> board;
  final _StrokeCache cache;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    final strokes = board.value.strokes;
    final k = finishedPrefix(board.value);
    final prefix = strokes.sublist(0, k);
    canvas.clipRect(Offset.zero & size);
    if (size != cache.size || dpr != cache.dpr) {
      cache
        ..clear()
        ..size = size
        ..dpr = dpr;
    }
    var plan = planCache(cache.drawn.keys.toList(), [
      for (final s in prefix) s.number!,
    ]);
    if (plan == null) {
      cache.clear();
      plan = (removed: const <int>[], kept: 0);
    }
    final dirty = [
      for (final id in plan.removed) cache.drawn.remove(id)!.bounds,
    ];
    for (final s in prefix.take(plan.kept)) {
      final was = cache.drawn[s.number!]!;
      if (samePicture(was.stroke, s)) {
        // The board's newest, so the next check compares the same list.
        cache.drawn[s.number!] = (stroke: s, bounds: was.bounds);
      } else if (cutBounds(was.stroke, s) case final cut?) {
        // Its pieces lie inside its old ink: only the erased line changes.
        cache.drawn[s.number!] = (stroke: s, bounds: was.bounds);
        dirty.add(cut);
      } else {
        dirty
          ..add(was.bounds)
          ..add(_remember(s));
      }
    }
    if (dirty.isNotEmpty || k > plan.kept) {
      final recorder = ui.PictureRecorder();
      final c = Canvas(recorder);
      final old = cache.image;
      if (old != null) c.drawImage(old, Offset.zero, Paint());
      if (dirty.isNotEmpty) {
        final r = dirty.reduce((a, b) => a.expandToInclude(b));
        // Whole device pixels, so no anti-aliased seam is left.
        final device = Rect.fromLTRB(
          (r.left * dpr).floorToDouble(),
          (r.top * dpr).floorToDouble(),
          (r.right * dpr).ceilToDouble(),
          (r.bottom * dpr).ceilToDouble(),
        );
        final area = Rect.fromLTRB(
          device.left / dpr,
          device.top / dpr,
          device.right / dpr,
          device.bottom / dpr,
        );
        c
          ..save()
          ..clipRect(device, doAntiAlias: false)
          ..drawRect(device, Paint()..blendMode = BlendMode.clear)
          ..scale(dpr);
        for (final s in prefix.take(plan.kept)) {
          if (cache.drawn[s.number]!.bounds.overlaps(area)) _stroke(c, s);
        }
        c.restore();
      }
      c.scale(dpr);
      for (final s in prefix.skip(plan.kept)) {
        _stroke(c, s);
        _remember(s);
      }
      final picture = recorder.endRecording();
      final image = picture.toImageSync(
        (size.width * dpr).ceil(),
        (size.height * dpr).ceil(),
      );
      picture.dispose();
      old?.dispose();
      cache.image = image;
    }
    _image(canvas);
    for (final s in strokes.skip(k)) {
      _stroke(canvas, s);
    }
  }

  /// Keeps [s] in [cache] as drawn, in its place if its identity is there;
  /// its bounds (+1 px).
  Rect _remember(Stroke s) {
    final bounds = strokeBounds(s).inflate(1);
    cache.drawn[s.number!] = (stroke: s, bounds: bounds);
    return bounds;
  }

  void _image(Canvas canvas) {
    final image = cache.image;
    if (image == null) return;
    final w = image.width.toDouble(), h = image.height.toDouble();
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, w, h),
      Rect.fromLTWH(0, 0, w / dpr, h / dpr),
      Paint(),
    );
  }

  /// A line of the stroke's width through its points, round ends and joins;
  /// one point is a dot of that diameter (FR-4). With erased parts, one
  /// subpath per remaining piece, each with round ends (005 FR-2).
  static void _stroke(Canvas canvas, Stroke s) {
    final p = s.points;
    final paint = Paint()..color = cursorColors[s.color];
    final exact = s.exact ?? const <Span>[];
    if (s.parts.isNotEmpty || exact.isNotEmpty) {
      final cum = cumulative(p);
      // A line of length 0 is never cut, only removed whole (Definitions).
      if (cum.last > 0) {
        final path = Path();
        for (final piece in remaining(s.parts, exact, cum.last)) {
          final q = polyline(p, cum, piece);
          path.moveTo(q[0], q[1]);
          for (var i = 2; i < q.length; i += 2) {
            path.lineTo(q[i], q[i + 1]);
          }
        }
        _line(canvas, path, paint, s.width);
        return;
      }
    }
    if (p.length == 2) {
      canvas.drawCircle(Offset(p[0], p[1]), s.width / 2, paint);
      return;
    }
    final path = Path()..moveTo(p[0], p[1]);
    for (var i = 2; i < p.length; i += 2) {
      path.lineTo(p[i], p[i + 1]);
    }
    _line(canvas, path, paint, s.width);
  }

  static void _line(Canvas canvas, Path path, Paint paint, double width) {
    canvas.drawPath(
      path,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_Strokes old) => old.board != board || old.dpr != dpr;
}

/// Other participants' cursors: 12 px filled circles in their colors.
class _Cursors extends CustomPainter {
  _Cursors(this.cursors);

  final Map<int, Offset> cursors;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    for (final MapEntry(key: color, value: at) in cursors.entries) {
      canvas.drawCircle(at, 6, Paint()..color = cursorColors[color]);
    }
  }

  @override
  bool shouldRepaint(_Cursors old) => !mapEquals(old.cursors, cursors);
}
