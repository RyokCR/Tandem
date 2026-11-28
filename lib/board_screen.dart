import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'colors.dart';
import 'room_state.dart';

/// The one screen: status bar on top, the board below it (plan: Interface).
class BoardScreen extends StatefulWidget {
  const BoardScreen({
    super.key,
    required this.state,
    required this.onPointer,
    required this.onStartNewBoard,
  });

  final ValueListenable<RoomState> state;

  /// The pointer's board position, or null when it left the board.
  final ValueChanged<Offset?> onPointer;
  final VoidCallback onStartNewBoard;

  @override
  State<BoardScreen> createState() => _BoardScreenState();
}

class _BoardScreenState extends State<BoardScreen> {
  Status? _announced;
  Offset? _reported;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_announce);
    WidgetsBinding.instance.addPostFrameCallback((_) => _announce());
  }

  @override
  void dispose() {
    widget.state.removeListener(_announce);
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
      final bounds = Offset.zero & constraints.biggest;
      // Dragging can report positions beyond the board: those are "left".
      void at(PointerEvent e) =>
          _report(bounds.contains(e.localPosition) ? e.localPosition : null);
      return MouseRegion(
        onHover: at,
        onExit: (_) => _report(null),
        child: Listener(
          onPointerDown: at,
          onPointerMove: at,
          onPointerUp: (e) {
            if (e.kind == PointerDeviceKind.touch) _report(null);
          },
          onPointerCancel: (_) => _report(null),
          child: CustomPaint(
            key: const Key('board'),
            size: Size.infinite,
            painter: _Cursors(room.cursors),
          ),
        ),
      );
    },
  );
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
