import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/board_screen.dart';
import 'package:tandem/colors.dart';
import 'package:tandem/room_state.dart';
import 'package:tandem/strokes.dart';

RoomState state(Status status, [Map<int, Offset> cursors = const {}]) =>
    (status: status, cursors: cursors);

const newBoard = 'Start a new board';
final board = find.byKey(const Key('board'));

/// A BoardScreen driven by [room]; records what it reports.
class Harness {
  Harness([RoomState initial = connecting, Board strokes = emptyBoard])
    : room = ValueNotifier(initial),
      board = ValueNotifier(strokes);

  final ValueNotifier<RoomState> room;
  final ValueNotifier<Board> board;
  final reported = <Offset?>[];

  /// Drawing calls: ('down' | 'move' | 'up', board position or null).
  final drawn = <(String, Offset?)>[];
  var newBoards = 0;

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        home: BoardScreen(
          state: room,
          board: board,
          onPointer: reported.add,
          onStrokeDown: (p) => drawn.add(('down', p)),
          onStrokeMove: (p) => drawn.add(('move', p)),
          onStrokeUp: (p) => drawn.add(('up', p)),
          onStartNewBoard: () => newBoards++,
        ),
      ),
    );
    await t.pump();
  }

  Future<void> set(WidgetTester t, RoomState s) async {
    room.value = s;
    await t.pump();
  }

  Future<void> draw(WidgetTester t, Board b) async {
    board.value = b;
    await t.pump();
  }
}

Stroke stroke(
  int? number,
  int color,
  double width,
  List<double> points, {
  bool done = true,
}) => (
  number: number,
  local: number == null ? 0 : null,
  color: color,
  width: width,
  points: points,
  done: done,
);

Board boardOf(List<Stroke> strokes) => (
  strokes: strokes,
  drawing: null,
  lastPointMs: null,
  nextLocal: 1,
  color: 0,
  width: 4,
  notice: false,
);

/// A `paints` step: a stroked path in [color] and [width] with round caps and
/// joins, whose bounds and length match the polyline through [points].
PaintPatternPredicate strokePath(
  Color color,
  double width,
  List<Offset> points,
) => (method, args) {
  if (method != #drawPath) return false;
  final path = args[0] as Path;
  final paint = args[1] as Paint;
  if (paint.color.toARGB32() != color.toARGB32()) return false;
  var length = 0.0;
  for (var i = 1; i < points.length; i++) {
    length += (points[i] - points[i - 1]).distance;
  }
  final measured = path.computeMetrics().fold(0.0, (l, m) => l + m.length);
  if (paint.style != PaintingStyle.stroke ||
      paint.strokeWidth != width ||
      paint.strokeCap != StrokeCap.round ||
      paint.strokeJoin != StrokeJoin.round ||
      path.getBounds() !=
          points.fold(
            Rect.fromPoints(points.first, points.first),
            (r, p) => r.expandToInclude(Rect.fromPoints(p, p)),
          ) ||
      (measured - length).abs() > 0.01) {
    throw 'path in $color: width ${paint.strokeWidth}, '
        'cap ${paint.strokeCap}, join ${paint.strokeJoin}, '
        'bounds ${path.getBounds()}, length $measured (expected $length)';
  }
  return true;
};

/// The image drawn for the finished strokes (D7), and its destination.
(ui.Image, Rect) cachedImage() {
  ui.Image? image;
  Rect? dst;
  expect(
    board,
    paints..something((method, args) {
      if (method != #drawImageRect) return false;
      image = args[0] as ui.Image;
      dst = args[2] as Rect;
      return true;
    }),
  );
  return (image!, dst!);
}

/// The image's color at a board position.
Future<Color> pixel(WidgetTester t, ui.Image image, Offset at) async {
  final bytes = (await t.runAsync(image.toByteData))!;
  final dpr = t.view.devicePixelRatio;
  final i = ((at.dy * dpr).floor() * image.width + (at.dx * dpr).floor()) * 4;
  return Color.fromARGB(
    bytes.getUint8(i + 3),
    bytes.getUint8(i),
    bytes.getUint8(i + 1),
    bytes.getUint8(i + 2),
  );
}

List<String> announced(WidgetTester t) =>
    t.takeAnnouncements().map((a) => a.message).toList();

void main() {
  testWidgets('each status shows exactly its text, exposed to screen readers '
      '(FR-20, NFR-3)', (t) async {
    final semantics = t.ensureSemantics();
    for (final s in Status.values) {
      await t.pumpWidget(const SizedBox());
      await Harness(state(s)).pump(t);
      expect(find.text(statusText(s)), findsOneWidget, reason: '$s');
      expect(find.bySemanticsLabel(statusText(s)), findsOneWidget);
      for (final other in Status.values.where((o) => o != s)) {
        expect(find.text(statusText(other)), findsNothing);
      }
    }
    semantics.dispose();
  });

  testWidgets('"Start a new board" only on invalid-link and room-full '
      '(FR-29)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness();
    await h.pump(t);
    for (final s in Status.values) {
      await h.set(t, state(s));
      final shown = s == Status.invalidLink || s == Status.roomFull;
      expect(
        find.widgetWithText(OutlinedButton, newBoard),
        shown ? findsOneWidget : findsNothing,
        reason: '$s',
      );
      if (shown) {
        expect(
          t.getSemantics(find.widgetWithText(OutlinedButton, newBoard)),
          isSemantics(label: newBoard, isButton: true, hasTapAction: true),
        );
      }
    }
    semantics.dispose();
  });

  testWidgets('"Start a new board" is reached with Tab and works with Enter, '
      'Space and a click (FR-29, NFR-3)', (t) async {
    final h = Harness(state(Status.invalidLink));
    await h.pump(t);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(h.newBoards, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(h.newBoards, 2);
    await t.tap(find.text(newBoard));
    expect(h.newBoards, 3);
  });

  testWidgets('the first status is announced (NFR-3)', (t) async {
    for (final s in [Status.connecting, Status.invalidLink]) {
      await t.pumpWidget(const SizedBox());
      announced(t);
      await Harness(state(s)).pump(t);
      expect(announced(t), [statusText(s)]);
    }
  });

  testWidgets('every status change is announced once, cursor changes are '
      'not, and focus does not move (NFR-3)', (t) async {
    final h = Harness();
    await h.pump(t);
    announced(t);
    await h.set(t, state(Status.connected));
    expect(announced(t), ['Connected']);
    await h.set(t, state(Status.connected, {1: const Offset(1, 2)}));
    await h.set(t, state(Status.connected));
    expect(announced(t), isEmpty);
    await h.set(t, state(Status.disconnected));
    expect(announced(t), [statusText(Status.disconnected)]);

    final h2 = Harness();
    await t.pumpWidget(const SizedBox());
    await h2.pump(t);
    announced(t);
    final focusBefore = FocusManager.instance.primaryFocus;
    await h2.set(t, state(Status.roomFull));
    expect(announced(t), [statusText(Status.roomFull)]);
    expect(FocusManager.instance.primaryFocus, focusBefore);
  });

  testWidgets('the board fills the window below the status bar', (t) async {
    await Harness().pump(t);
    final window = t.view.physicalSize / t.view.devicePixelRatio;
    expect(t.getTopLeft(board).dx, 0);
    expect(t.getTopLeft(board).dy, greaterThan(0));
    expect(t.getBottomRight(board), Offset(window.width, window.height));
  });

  testWidgets('other cursors are drawn at their board positions in their '
      'colors, 12 px across (FR-9, FR-23)', (t) async {
    final h = Harness(
      state(Status.connected, {
        0: const Offset(100, 200),
        5: const Offset(30.5, 40),
      }),
    );
    await h.pump(t);
    expect(
      board,
      paints
        ..circle(x: 100, y: 200, radius: 6, color: cursorColors[0])
        ..circle(x: 30.5, y: 40, radius: 6, color: cursorColors[5]),
    );
    await h.set(t, state(Status.connected, {5: const Offset(60, 70)}));
    expect(
      board,
      paints..circle(x: 60, y: 70, radius: 6, color: cursorColors[5]),
    );
    expect(board, isNot(paints..circle(color: cursorColors[0])));
    await h.set(t, state(Status.disconnected));
    expect(board, isNot(paints..circle()));
  });

  testWidgets('drawing is clipped to the board, so a cursor beyond it is not '
      'visible (edge case: window sizes)', (t) async {
    await Harness(
      state(Status.connected, {2: const Offset(5000, 5000)}),
    ).pump(t);
    expect(
      board,
      paints
        ..clipRect(rect: Offset.zero & t.getSize(board))
        ..circle(x: 5000, y: 5000, color: cursorColors[2]),
    );
  });

  testWidgets('pointer positions are reported relative to the board; leaving '
      'it and lifting a touch report "left"; no own cursor (FR-11, FR-12)', (
    t,
  ) async {
    final h = Harness(state(Status.connected));
    await h.pump(t);
    final o = t.getTopLeft(board);
    final statusBar = Offset(o.dx + 30, o.dy / 2);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: statusBar);
    await mouse.moveTo(o + const Offset(30, 40)); // enter + hover
    await t.pump();
    expect(board, isNot(paints..circle()));
    await mouse.moveTo(statusBar); // exit
    await mouse.moveTo(statusBar + const Offset(5, 0)); // still outside
    await mouse.moveTo(o + const Offset(50, 60));
    await mouse.down(o + const Offset(50, 60)); // same place: nothing new
    await mouse.moveTo(o + const Offset(70, 80)); // drag
    await mouse.moveTo(statusBar); // dragged off the board
    await mouse.up();
    await mouse.moveTo(o + const Offset(90, 100));
    await mouse.removePointer(); // e.g. leaves the window

    final touch = await t.startGesture(
      o + const Offset(5, 6),
      kind: PointerDeviceKind.touch,
    );
    await touch.moveTo(o + const Offset(7, 8));
    await touch.up();

    expect(h.reported, [
      const Offset(30, 40),
      null,
      const Offset(50, 60),
      const Offset(70, 80),
      null,
      const Offset(90, 100),
      null,
      const Offset(5, 6),
      const Offset(7, 8),
      null,
    ]);
  });

  testWidgets('strokes are painted in board order, each in its color and '
      'width with round caps and joins; one point is a dot of that diameter '
      '(FR-4, FR-10, FR-14, FR-17, FR-18)', (t) async {
    final h = Harness(
      state(Status.connected),
      boardOf([
        stroke(0, 1, 2, [10, 10, 50, 10, 50, 50], done: false),
        stroke(1, 5, 8, [100, 100], done: false),
        stroke(null, 3, 4, [20, 30, 60, 70], done: false),
      ]),
    );
    await h.pump(t);
    expect(
      board,
      paints
        ..something(
          strokePath(cursorColors[1], 2, const [
            Offset(10, 10),
            Offset(50, 10),
            Offset(50, 50),
          ]),
        )
        ..circle(
          x: 100,
          y: 100,
          radius: 4,
          color: cursorColors[5],
          style: PaintingStyle.fill,
        )
        ..something(
          strokePath(cursorColors[3], 4, const [
            Offset(20, 30),
            Offset(60, 70),
          ]),
        ),
    );
    // A new point shows without a rebuild of the screen (FR-2, FR-17).
    await h.draw(
      t,
      boardOf([
        stroke(0, 1, 2, [10, 10, 50, 10, 50, 50, 90, 50], done: false),
      ]),
    );
    expect(
      board,
      paints..something(
        strokePath(cursorColors[1], 2, const [
          Offset(10, 10),
          Offset(50, 10),
          Offset(50, 50),
          Offset(90, 50),
        ]),
      ),
    );
  });

  testWidgets('strokes are clipped to the board and cursors are painted above '
      'them (FR-4, edge case: window sizes)', (t) async {
    final h = Harness(
      state(Status.connected, {2: const Offset(30, 40)}),
      boardOf([
        stroke(0, 7, 4, [30, 40, 5000, 5000], done: false),
      ]),
    );
    await h.pump(t);
    expect(
      board,
      paints
        ..clipRect(rect: Offset.zero & t.getSize(board))
        ..something(
          strokePath(cursorColors[7], 4, const [
            Offset(30, 40),
            Offset(5000, 5000),
          ]),
        )
        ..circle(x: 30, y: 40, radius: 6, color: cursorColors[2]),
    );
  });

  testWidgets('finished leading strokes are drawn from one cached image that '
      'grows; later strokes as paths (NFR-4, D7)', (t) async {
    Board b(bool secondDone) => boardOf([
      stroke(0, 0, 8, [20, 20, 100, 20]),
      stroke(1, 1, 8, [20, 60, 100, 60]),
      stroke(2, 2, 8, [20, 100, 100, 100], done: secondDone),
      stroke(3, 3, 8, [20, 140, 100, 140]),
      stroke(null, 4, 8, [20, 180, 100, 180]),
    ]);
    final h = Harness(state(Status.connected), b(false));
    await h.pump(t);
    final dpr = t.view.devicePixelRatio;
    final size = t.getSize(board);
    PaintPatternPredicate noPathIn(List<int> colors) =>
        (method, args) =>
            method != #drawPath ||
            !colors
                .map((c) => cursorColors[c].toARGB32())
                .contains((args[1] as Paint).color.toARGB32());

    var (image, dst) = cachedImage();
    expect(image.width, (size.width * dpr).ceil());
    expect(image.height, (size.height * dpr).ceil());
    expect(dst, Rect.fromLTWH(0, 0, image.width / dpr, image.height / dpr));
    expect(
      board,
      paints
        ..drawImageRect()
        ..something(
          strokePath(cursorColors[2], 8, const [
            Offset(20, 100),
            Offset(100, 100),
          ]),
        )
        ..something(
          strokePath(cursorColors[3], 8, const [
            Offset(20, 140),
            Offset(100, 140),
          ]),
        )
        ..something(
          strokePath(cursorColors[4], 8, const [
            Offset(20, 180),
            Offset(100, 180),
          ]),
        ),
    );
    expect(board, paints..everything(noPathIn([0, 1])));
    expect(await pixel(t, image, const Offset(60, 20)), cursorColors[0]);
    expect(await pixel(t, image, const Offset(60, 60)), cursorColors[1]);
    expect((await pixel(t, image, const Offset(60, 100))).a, 0);

    await h.draw(t, b(true)); // stroke 2 ends: 0..3 are now cached
    (image, dst) = cachedImage();
    expect(board, paints..everything(noPathIn([0, 1, 2, 3])));
    expect(
      board,
      paints
        ..drawImageRect()
        ..something(
          strokePath(cursorColors[4], 8, const [
            Offset(20, 180),
            Offset(100, 180),
          ]),
        ),
    );
    expect(await pixel(t, image, const Offset(60, 20)), cursorColors[0]);
    expect(await pixel(t, image, const Offset(60, 100)), cursorColors[2]);
    expect(await pixel(t, image, const Offset(60, 140)), cursorColors[3]);
    expect((await pixel(t, image, const Offset(60, 180))).a, 0);
  });

  testWidgets('strokes stay on the board, unchanged, when the tab shows '
      'Disconnected (FR-6)', (t) async {
    final h = Harness(
      state(Status.connected),
      boardOf([
        stroke(0, 0, 4, [20, 20, 100, 20]),
        stroke(1, 6, 2, [20, 60, 100, 60], done: false),
      ]),
    );
    await h.pump(t);
    await h.set(t, state(Status.disconnected));
    final (image, _) = cachedImage();
    expect(await pixel(t, image, const Offset(60, 20)), cursorColors[0]);
    expect(
      board,
      paints
        ..drawImageRect()
        ..something(
          strokePath(cursorColors[6], 2, const [
            Offset(20, 60),
            Offset(100, 60),
          ]),
        ),
    );
  });

  testWidgets('a primary press over the board starts a stroke at its board '
      'position, then its moves and release; right and middle buttons draw '
      'nothing; releasing the primary button ends it (FR-1, FR-3)', (t) async {
    final h = Harness(state(Status.connected));
    await h.pump(t);
    final o = t.getTopLeft(board);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: o + const Offset(10, 20));
    await mouse.down(o + const Offset(10, 20));
    await mouse.moveTo(o + const Offset(30, 40));
    await mouse.up();
    await mouse.removePointer();
    expect(h.drawn, [
      ('down', const Offset(10, 20)),
      ('move', const Offset(30, 40)),
      ('up', const Offset(30, 40)),
    ]);

    h.drawn.clear();
    for (final buttons in [kSecondaryMouseButton, kMiddleMouseButton]) {
      final g = await t.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: buttons,
      );
      await g.addPointer(location: o + const Offset(10, 20));
      await g.down(o + const Offset(10, 20));
      await g.moveTo(o + const Offset(30, 40));
      await g.up();
      await g.removePointer();
    }
    expect(h.drawn.where((d) => d.$1 != 'up'), isEmpty, reason: '${h.drawn}');

    // The primary button released while the right one stays pressed.
    h.drawn.clear();
    final g = await t.createGesture(kind: PointerDeviceKind.mouse, pointer: 9);
    await g.addPointer(location: o + const Offset(10, 20));
    await g.down(o + const Offset(10, 20));
    await g.updateWithCustomEvent(
      PointerMoveEvent(
        pointer: 9,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
        position: o + const Offset(50, 60),
      ),
    );
    expect(h.drawn, [
      ('down', const Offset(10, 20)),
      ('up', const Offset(50, 60)),
    ]);
  });

  testWidgets('moving off the board while pressed ends the stroke, coming back '
      'is only a move, a release off the board and a cancel end it too '
      '(FR-3, FR-28)', (t) async {
    final h = Harness(state(Status.connected));
    await h.pump(t);
    final o = t.getTopLeft(board);
    final statusBar = Offset(o.dx + 30, o.dy / 2);
    final window = t.view.physicalSize / t.view.devicePixelRatio;

    final g = await t.startGesture(o + const Offset(10, 20));
    await g.moveTo(statusBar);
    await g.moveTo(o + const Offset(40, 50));
    await g.moveTo(Offset(window.width + 10, o.dy + 50));
    await g.moveTo(statusBar);
    await g.up();
    final c = await t.startGesture(o + const Offset(10, 20));
    await c.cancel();
    expect(h.drawn, [
      ('down', const Offset(10, 20)),
      ('move', null),
      ('move', const Offset(40, 50)),
      ('move', null),
      ('move', null),
      ('up', null),
      ('down', const Offset(10, 20)),
      ('move', null),
    ]);
  });

  testWidgets('touch draws like the primary button (Users: best effort)', (
    t,
  ) async {
    final h = Harness(state(Status.connected));
    await h.pump(t);
    final o = t.getTopLeft(board);
    final g = await t.startGesture(
      o + const Offset(5, 6),
      kind: PointerDeviceKind.touch,
    );
    await g.moveTo(o + const Offset(7, 8));
    await g.up();
    expect(h.drawn, [
      ('down', const Offset(5, 6)),
      ('move', const Offset(7, 8)),
      ('up', const Offset(7, 8)),
    ]);
  });

  testWidgets('strokes and cursors are separate layers: a cursor change does '
      'not repaint the strokes, a new point does not repaint the cursors '
      '(D7, NFR-4)', (t) async {
    final h = Harness(
      state(Status.connected),
      boardOf([
        stroke(0, 1, 2, [10, 10, 50, 10], done: false),
      ]),
    );
    await h.pump(t);
    final layers = find.descendant(
      of: board,
      matching: find.byType(CustomPaint),
    );
    final strokes = t.renderObject(layers.at(0));
    final cursors = t.renderObject(layers.at(1));
    expect(strokes.parent, isA<RenderRepaintBoundary>());
    expect(cursors.parent, isA<RenderRepaintBoundary>());

    h.room.value = state(Status.connected, {1: const Offset(5, 5)});
    await t.pump(null, EnginePhase.compositingBits);
    expect((strokes.debugNeedsPaint, cursors.debugNeedsPaint), (false, true));
    t.binding.scheduleFrame(); // the partial frame left painting undone
    await t.pump();

    h.board.value = boardOf([
      stroke(0, 1, 2, [10, 10, 50, 10, 50, 50], done: false),
    ]);
    await t.pump(null, EnginePhase.compositingBits);
    expect((strokes.debugNeedsPaint, cursors.debugNeedsPaint), (true, false));
    t.binding.scheduleFrame();
    await t.pump();
  });
}
