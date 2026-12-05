import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'colors.dart';
import 'room_state.dart';
import 'strokes.dart';

/// The one screen: status bar on top, the board below it (plan: Interface).
class BoardScreen extends StatefulWidget {
  const BoardScreen({
    super.key,
    required this.state,
    required this.board,
    required this.onPointer,
    required this.onStrokeDown,
    required this.onStrokeMove,
    required this.onStrokeUp,
    required this.onStartNewBoard,
  });

  final ValueListenable<RoomState> state;
  final ValueListenable<Board> board;

  /// The pointer's board position, or null when it left the board.
  final ValueChanged<Offset?> onPointer;

  /// Drawing (RoomClient's strokeDown/strokeMove/strokeUp): a board position,
  /// or null when the pointer is not over the board.
  final ValueChanged<Offset> onStrokeDown;
  final ValueChanged<Offset?> onStrokeMove;
  final ValueChanged<Offset?> onStrokeUp;
  final VoidCallback onStartNewBoard;

  @override
  State<BoardScreen> createState() => _BoardScreenState();
}

class _BoardScreenState extends State<BoardScreen> {
  Status? _announced;
  Offset? _reported;
  final _cache = _StrokeCache();

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_announce);
    WidgetsBinding.instance.addPostFrameCallback((_) => _announce());
  }

  @override
  void dispose() {
    widget.state.removeListener(_announce);
    _cache.clear();
    super.dispose();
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
      // No controls yet, so nothing is excluded (spec 002 T8 adds them).
      Offset? over(PointerEvent e) =>
          overBoard(e.localPosition, size, const []) ? e.localPosition : null;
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
        ),
      );
    },
  );
}

/// The finished leading strokes as one image (D7).
class _StrokeCache {
  ui.Image? image;
  int count = 0;
  Size? size;
  double? dpr;

  void clear() {
    image?.dispose();
    image = null;
    count = 0;
  }
}

/// Every stroke in board order (FR-4, FR-10, FR-14, FR-18). The finished
/// leading strokes come from [cache], extended as more of them finish; the
/// rest are painted as paths (D7, NFR-4).
class _Strokes extends CustomPainter {
  _Strokes(this.board, this.cache, this.dpr) : super(repaint: board);

  final ValueListenable<Board> board;
  final _StrokeCache cache;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    final strokes = board.value.strokes;
    final k = finishedPrefix(board.value);
    canvas.clipRect(Offset.zero & size);
    if (size != cache.size || dpr != cache.dpr || k < cache.count) {
      cache
        ..clear()
        ..size = size
        ..dpr = dpr;
    }
    if (k > cache.count) {
      final recorder = ui.PictureRecorder();
      final c = Canvas(recorder)..scale(dpr);
      _image(c);
      for (final s in strokes.sublist(cache.count, k)) {
        _stroke(c, s);
      }
      final picture = recorder.endRecording();
      final image = picture.toImageSync(
        (size.width * dpr).ceil(),
        (size.height * dpr).ceil(),
      );
      picture.dispose();
      cache.image?.dispose();
      cache
        ..image = image
        ..count = k;
    }
    _image(canvas);
    for (final s in strokes.skip(k)) {
      _stroke(canvas, s);
    }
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
  /// one point is a dot of that diameter (FR-4).
  static void _stroke(Canvas canvas, Stroke s) {
    final p = s.points;
    final paint = Paint()..color = cursorColors[s.color];
    if (p.length == 2) {
      canvas.drawCircle(Offset(p[0], p[1]), s.width / 2, paint);
      return;
    }
    final path = Path()..moveTo(p[0], p[1]);
    for (var i = 2; i < p.length; i += 2) {
      path.lineTo(p[i], p[i + 1]);
    }
    canvas.drawPath(
      path,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = s.width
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
