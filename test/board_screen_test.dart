import 'dart:math' show pi;
import 'dart:ui' as ui;

import 'package:fake_async/fake_async.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/board_screen.dart';
import 'package:tandem/colors.dart';
import 'package:tandem/room_client.dart' show Notices;
import 'package:tandem/room_state.dart';
import 'package:tandem/stretches.dart';
import 'package:tandem/strokes.dart';

import 'room_client_test.dart' as fake;

RoomState state(Status status, [Map<int, Offset> cursors = const {}]) =>
    (status: status, cursors: cursors);

/// Neither message of spec 006: saving and reading work.
const Notices quiet = (unsaved: false, cantLoad: false);

const newBoard = 'Start a new board';
final board = find.byKey(const Key('board'));

/// A BoardScreen driven by [room]; records what it reports.
class Harness {
  Harness([
    RoomState initial = connecting,
    Board strokes = emptyBoard,
    Notices messages = quiet,
  ]) : room = ValueNotifier(initial),
       board = ValueNotifier(strokes),
       notices = ValueNotifier(messages);

  final ValueNotifier<RoomState> room;
  final ValueNotifier<Board> board;
  final ValueNotifier<Notices> notices;
  final reported = <Offset?>[];

  /// Drawing calls: ('down' | 'move' | 'up', board position or null).
  final drawn = <(String, Offset?)>[];

  /// Selections: ('color', 0..9), ('width', 2 | 4 | 8), ('eraser', 0),
  /// ('stroke eraser', 0) or ('eraser size', 4 | 12 | 24); each also updates
  /// [board] as RoomClient does.
  final selected = <(String, num)>[];
  var newBoards = 0;

  /// [shortcuts]: e.g. the web's (Enter is a ButtonActivateIntent there).
  Future<void> pump(
    WidgetTester t, {
    Map<ShortcutActivator, Intent>? shortcuts,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        shortcuts: shortcuts,
        home: BoardScreen(
          state: room,
          board: board,
          notices: notices,
          onPointer: reported.add,
          onStrokeDown: (p) => drawn.add(('down', p)),
          onStrokeMove: (p) => drawn.add(('move', p)),
          onStrokeUp: (p) => drawn.add(('up', p)),
          onSelectColor: (c) {
            selected.add(('color', c));
            board.value = withSelection(board.value, color: c);
          },
          onSelectWidth: (w) {
            selected.add(('width', w));
            board.value = withSelection(board.value, width: w);
          },
          onToggleEraser: () {
            selected.add(('eraser', 0));
            board.value = selectTool(board.value, Tool.erase);
          },
          onToggleStrokeEraser: () {
            selected.add(('stroke eraser', 0));
            board.value = selectTool(board.value, Tool.strokeErase);
          },
          onSelectEraserSize: (hit) {
            selected.add(('eraser size', hit));
            board.value = withEraser(board.value, hit: hit);
          },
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

  Future<void> notify(WidgetTester t, Notices n) async {
    notices.value = n;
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
  before: 0,
  parts: const [],
  exact: null,
  lengthBefore: 0,
);

/// [s] with erased [parts] (runs) and [exact] spans (005 D1, D5).
Stroke withParts(Stroke s, List<int> parts, [List<Span>? exact]) => (
  number: s.number,
  local: s.local,
  color: s.color,
  width: s.width,
  points: s.points,
  done: s.done,
  before: s.before,
  parts: parts,
  exact: exact,
  lengthBefore: s.lengthBefore,
);

Board boardOf(
  List<Stroke> strokes, {
  int color = 0,
  double width = 4,
  bool notice = false,
  bool erasing = false,
  Tool? tool,
  double eraser = 12,
}) => (
  strokes: strokes,
  drawing: null,
  lastPointMs: null,
  nextLocal: 1,
  color: color,
  width: width,
  notice: notice,
  tool: tool ?? (erasing ? Tool.erase : Tool.draw),
  eraser: eraser,
  erase: null,
  unstarted: null,
  unsure: const {},
);

/// The 13 controls' names, in Tab order (Definitions, NFR-3).
const widthNames = ['Thin', 'Medium', 'Thick'];
const widths = [2.0, 4.0, 8.0];
const controlNames = [...strokeColorNames, ...widthNames];
Finder control(String name) => find.bySemanticsLabel(name);

/// A control's 40 px square: its centre, the selected ring around it, the
/// focus outline at its edge (plan: Interface).
const centre = Offset(20, 20);
const ringRadius = 15.0;
const outline = Rect.fromLTRB(2, 2, 38, 38);

/// The eraser control and the eraser size controls (003 NFR-2), the sizes'
/// hit distances and their 64 px squares' centre (plan: Interface).
const sizeNames = ['Small eraser', 'Medium eraser', 'Large eraser'];
const hits = [4.0, 12.0, 24.0];
const sizeCentre = Offset(32, 32);
const drawingNames = [...controlNames, 'Eraser', 'Stroke eraser'];
const erasingNames = [...drawingNames, ...sizeNames];

/// The ring: a 2 px statusForeground circle around the centre (a `circle`
/// step would stop at a color control's swatch, drawn first).
PaintPattern ring({Offset at = centre, double radius = ringRadius}) =>
    paints..something((method, args) {
      if (method != #drawCircle) return false;
      final paint = args[2] as Paint;
      return args[0] == at &&
          args[1] == radius &&
          paint.color.toARGB32() == statusForeground.toARGB32() &&
          paint.style == PaintingStyle.stroke &&
          paint.strokeWidth == 2;
    });

/// The focus outline (a `rect` step would stop at the eraser glyph's
/// rectangles, drawn first).
PaintPattern focusOutline([Rect rect = outline]) =>
    paints..something((method, args) {
      if (method != #drawRect) return false;
      final paint = args[1] as Paint;
      return args[0] == rect &&
          paint.color.toARGB32() == statusForeground.toARGB32() &&
          paint.style == PaintingStyle.stroke &&
          paint.strokeWidth == 2;
    });

/// The control that has keyboard focus, by its semantics label.
String? focusedControl(WidgetTester t) => erasingNames
    .where(
      (n) =>
          control(n).evaluate().isNotEmpty &&
          isSemantics(isFocused: true).matches(t.getSemantics(control(n)), {}),
    )
    .singleOrNull;

Future<void> key(WidgetTester t, LogicalKeyboardKey k) async {
  await t.sendKeyEvent(k);
  await t.pump();
}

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

/// What the strokes layer shows: the cached image and the strokes drawn as
/// paths.
class LayerPixels {
  LayerPixels(this.bytes, this.width, this.dpr);
  final ByteData bytes;
  final int width;
  final double dpr;

  /// The color at a board position.
  Color at(double x, double y) {
    final i = ((y * dpr).floor() * width + (x * dpr).floor()) * 4;
    return Color.fromARGB(
      bytes.getUint8(i + 3),
      bytes.getUint8(i),
      bytes.getUint8(i + 1),
      bytes.getUint8(i + 2),
    );
  }

  /// How many pixels differ, leaving out those in [outside] (device pixels)
  /// and those whose channels all differ by at most [tolerance] levels.
  int differsFrom(
    LayerPixels other, {
    Rect outside = Rect.zero,
    int tolerance = 0,
  }) {
    expect(bytes.lengthInBytes, other.bytes.lengthInBytes);
    var n = 0;
    for (var i = 0; i < bytes.lengthInBytes; i += 4) {
      if (bytes.getUint32(i) == other.bytes.getUint32(i)) continue;
      if (tolerance > 0 &&
          [0, 1, 2, 3].every(
            (k) =>
                (bytes.getUint8(i + k) - other.bytes.getUint8(i + k)).abs() <=
                tolerance,
          )) {
        continue;
      }
      final p = i ~/ 4;
      final c = Offset(p % width + 0.5, p ~/ width + 0.5);
      if (!outside.contains(c)) n++;
    }
    return n;
  }
}

Future<LayerPixels> layer(WidgetTester t) async {
  final strokes = find.descendant(
    of: board,
    matching: find.byType(CustomPaint),
  );
  final boundary =
      t.renderObject(strokes.at(0)).parent! as RenderRepaintBoundary;
  final dpr = t.view.devicePixelRatio;
  final image = boundary.toImageSync(pixelRatio: dpr);
  final bytes = (await t.runAsync(image.toByteData))!;
  final width = image.width;
  image.dispose();
  return LayerPixels(bytes, width, dpr);
}

/// Every pixel of the strokes layer is what a freshly mounted screen shows on
/// board [b], within [tolerance] levels per channel. Leaves that fresh screen
/// mounted.
Future<void> expectAsFresh(WidgetTester t, Board b, {int tolerance = 0}) async {
  final shown = await layer(t);
  await t.pumpWidget(const SizedBox());
  await Harness(state(Status.connected), b).pump(t);
  expect(
    shown.differsFrom(await layer(t), tolerance: tolerance),
    0,
    reason: 'not as drawn afresh',
  );
}

/// The real RoomClient, on the fake server of room_client_test.dart, behind
/// the real BoardScreen. The client runs in its own fake time, so its timers
/// don't outlive the widget test.
class Room {
  Room() {
    _async.run((async) => h = fake.Harness(async));
  }

  final _async = FakeAsync();
  late final fake.Harness h;

  /// Acts as the server or the participant, in the client's time.
  void act(void Function(fake.Harness) f) => _async.run((_) => f(h));

  Future<void> pump(WidgetTester t) => t.pumpWidget(
    MaterialApp(
      home: BoardScreen(
        state: h.client.state,
        board: h.client.board,
        notices: h.client.notices,
        onPointer: h.client.pointer,
        onStrokeDown: h.client.strokeDown,
        onStrokeMove: h.client.strokeMove,
        onStrokeUp: h.client.strokeUp,
        onSelectColor: h.client.selectColor,
        onSelectWidth: h.client.selectWidth,
        onToggleEraser: h.client.toggleEraser,
        onToggleStrokeEraser: h.client.toggleStrokeEraser,
        onSelectEraserSize: h.client.selectEraserSize,
        onStartNewBoard: () {},
      ),
    ),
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
    await h.set(t, state(Status.reconnecting));
    expect(announced(t), [statusText(Status.reconnecting)]);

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
    await h.set(t, state(Status.reconnecting));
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
      'Reconnecting (FR-6; 004 FR-7)', (t) async {
    final h = Harness(
      state(Status.connected),
      boardOf([
        stroke(0, 0, 4, [20, 20, 100, 20]),
        stroke(1, 6, 2, [20, 60, 100, 60], done: false),
      ]),
    );
    await h.pump(t);
    await h.set(t, state(Status.reconnecting));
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

  testWidgets('an erased stroke leaves the cached image: only its area is '
      'cleared and the strokes overlapping it redrawn, in order; no full '
      'rebuild (003 FR-14, FR-15, NFR-4, D7)', (t) async {
    final under = stroke(0, 0, 8, [20, 60, 140, 60]);
    // Off the device pixel grid, so its edges are partly covered pixels.
    final erased = stroke(1, 1, 8, [80.3, 20.1, 80.3, 100.2]);
    final over = stroke(2, 2, 8, [60, 62, 100, 62]);
    final outside = stroke(3, 3, 8, [20, 150, 140, 150]);
    final h = Harness(
      state(Status.connected),
      boardOf([under, erased, over, outside]),
    );
    await h.pump(t);
    final dpr = t.view.devicePixelRatio;
    var (image, _) = cachedImage();
    expect(await pixel(t, image, const Offset(80, 57)), cursorColors[1]);
    final old = (await t.runAsync(image.toByteData))!;
    final w = image.width, hgt = image.height;

    final kept = [
      for (final s in [under, over, outside]) strokeBounds(s),
    ];

    // Stroke 3's points move inside their own list, which the app never
    // does: only a full rebuild would draw it at y = 170 (004 D14).
    outside.points[1] = outside.points[3] = 170;
    await h.draw(t, boardOf([under, over, outside]));
    (image, _) = cachedImage();
    final b = strokeBounds(erased).inflate(1);
    final region = Rect.fromLTRB(
      (b.left * dpr).floorToDouble(),
      (b.top * dpr).floorToDouble(),
      (b.right * dpr).ceilToDouble(),
      (b.bottom * dpr).ceilToDouble(),
    );
    final now = (await t.runAsync(image.toByteData))!;
    var changedOutside = 0, residue = 0;
    for (var y = 0; y < hgt; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final c = Offset(x + 0.5, y + 0.5);
        if (!region.contains(c) && now.getUint32(i) != old.getUint32(i)) {
          changedOutside++;
        }
        if (now.getUint8(i + 3) != 0 &&
            !kept.any((r) => r.inflate(1).contains(c / dpr))) {
          residue++;
        }
      }
    }
    expect(changedOutside, 0, reason: 'pixels changed outside the area');
    expect(residue, 0, reason: 'pixels left of the erased stroke');
    expect((await pixel(t, image, const Offset(80, 30))).a, 0);
    expect((await pixel(t, image, const Offset(80, 90))).a, 0);
    expect(await pixel(t, image, const Offset(80, 57)), cursorColors[0]);
    expect(await pixel(t, image, const Offset(80, 65)), cursorColors[2]);
    expect(await pixel(t, image, const Offset(80, 60)), cursorColors[2]);
    expect(await pixel(t, image, const Offset(30, 150)), cursorColors[3]);
    expect((await pixel(t, image, const Offset(30, 170))).a, 0);

    // A removal and an append in one change.
    await h.draw(
      t,
      boardOf([
        under,
        outside,
        stroke(4, 4, 8, [20, 180, 140, 180]),
      ]),
    );
    (image, _) = cachedImage();
    expect((await pixel(t, image, const Offset(80, 65))).a, 0);
    expect(await pixel(t, image, const Offset(80, 60)), cursorColors[0]);
    expect(await pixel(t, image, const Offset(30, 150)), cursorColors[3]);
    expect(await pixel(t, image, const Offset(30, 180)), cursorColors[4]);
  });

  group('the picture after a readmission, through the real RoomClient (004 '
      'D14)', () {
    testWidgets(
      'a new room life\'s stroke 0 replaces the ended life\'s (FR-17, '
      'P3)',
      (t) async {
        final r = Room();
        await r.pump(t);
        r.act((h) {
          h.receive(fake.welcomeIn(1));
          h.receive(fake.sStart(0, 4, 8, [100, 200, 300, 200]));
          h.receive(fake.sEnd(0));
          h.elapseMs(1000);
        });
        await t.pump();
        var shown = await layer(t);
        expect(shown.at(200, 200), cursorColors[4]);
        expect(shown.at(200, 400).a, 0);

        r.act((h) {
          h.lose();
          h.receive(fake.welcomeIn(2));
          h.receive(fake.sStart(0, 6, 8, [100, 400, 300, 400]));
          h.receive(fake.sEnd(0));
          h.receive(fake.ready());
        });
        await t.pump();
        shown = await layer(t);
        expect(shown.at(200, 200).a, 0);
        expect(shown.at(200, 400), cursorColors[6]);
        await expectAsFresh(t, r.h.board);
      },
    );

    testWidgets('the same when the new life\'s stroke 0 arrives after ready '
        'with no frame painted in between (FR-17, P3)', (t) async {
      final r = Room();
      await r.pump(t);
      r.act((h) {
        h.receive(fake.welcomeIn(1));
        h.receive(fake.sStart(0, 4, 8, [100, 200, 300, 200]));
        h.receive(fake.sEnd(0));
        h.elapseMs(1000);
      });
      await t.pump();
      expect((await layer(t)).at(200, 200), cursorColors[4]);

      r.act((h) {
        h.lose();
        h.receive(fake.welcomeIn(2));
        h.receive(fake.ready());
        expect(h.board.strokes, isEmpty);
        h.receive(fake.sStart(0, 6, 8, [100, 400, 300, 400]));
        h.receive(fake.sEnd(0));
      });
      await t.pump();
      final shown = await layer(t);
      expect(shown.at(200, 200).a, 0);
      expect(shown.at(200, 400), cursorColors[6]);
      await expectAsFresh(t, r.h.board);
    });

    /// An own stroke along y = 200, accepted, cut by the loss at x = 200 and
    /// finished while Reconnecting at x = 300, painted whole; then readmitted
    /// in the same life, its second part's start sent and unanswered.
    Future<Room> cutAndReadmitted(WidgetTester t) async {
      final r = Room();
      await r.pump(t);
      r.act((h) {
        h.receive(fake.welcomeIn(1));
        h.client.strokeDown(const Offset(100, 200)); // start at 0
        h.elapseMs(16);
        h.client.strokeMove(const Offset(200, 200)); // sent at 50
        h.receive(fake.sAccepted(0));
        h.elapseMs(984);
        h.lose();
        h.client.strokeMove(const Offset(300, 200));
        h.client.strokeUp(null);
      });
      await t.pump();
      final shown = await layer(t);
      expect(shown.at(150, 200), cursorColors[2]);
      expect(shown.at(250, 200), cursorColors[2]);
      expect(finishedPrefix(r.h.board), 1); // painted from the cached image
      r.act((h) {
        h.receive(fake.welcomeIn(1));
        h.receive(fake.sStart(0, 2, 4, [100, 200, 200, 200]));
        h.receive(fake.sEnd(0));
        h.receive(fake.ready(0, 2));
        expect(h.attempts.last.sent, [fake.cStart(200, 200)]);
      });
      return r;
    }

    Future<void> expectFirstPartOnly(WidgetTester t, Room r) async {
      expect(fake.view(r.h.board), [
        [
          0,
          null,
          2,
          4.0,
          [100.0, 200.0, 200.0, 200.0],
          true,
        ],
      ]);
      final shown = await layer(t);
      expect(shown.at(150, 200), cursorColors[2]);
      expect(shown.at(250, 200).a, 0);
      await expectAsFresh(t, r.h.board);
    }

    testWidgets('a cut stroke whose second part is refused shows its first '
        'part only (FR-14, FR-16)', (t) async {
      final r = await cutAndReadmitted(t);
      r.act((h) => h.receive(fake.sRefused));
      await t.pump();
      await expectFirstPartOnly(t, r);
    });

    testWidgets('a cut stroke whose second part is erased before its start is '
        'accepted shows its first part only, at once (FR-14, FR-15; 003 '
        'FR-7)', (t) async {
      final r = await cutAndReadmitted(t);
      r.act((h) {
        // 005 FR-1, FR-3: the Eraser (Medium, cutting distance 14) erases all
        // of the second part (200 to 300) and none of the first, which ends
        // at 200: a drag from its end to 0.05 px past cutting distance of
        // the cut place, which rounding takes to the part's start.
        h.client.toggleEraser();
        h.client.strokeDown(const Offset(300, 200));
        h.client.strokeMove(const Offset(214.05, 200));
      });
      await t.pump();
      await expectFirstPartOnly(t, r);
    });

    testWidgets('a same-life readmission that changes nothing keeps the very '
        'same image (FR-15, NFR-4)', (t) async {
      final r = Room();
      await r.pump(t);
      void others(fake.Harness h, int n, double y) {
        h.receive(fake.sStart(n, 4, 8, [100, y]));
        h.receive(fake.sPoints(n, [300, y]));
        h.receive(fake.sEnd(n));
      }

      r.act((h) {
        h.receive(fake.welcomeIn(1));
        others(h, 0, 200);
        h.client.strokeDown(const Offset(100, 250));
        h.elapseMs(16);
        h.client.strokeUp(const Offset(300, 250));
        h.receive(fake.sAccepted(1));
        others(h, 2, 300);
        h.elapseMs(984);
      });
      await t.pump();
      expect(finishedPrefix(r.h.board), 3);
      final (before, _) = cachedImage();

      final old = r.h.board.strokes;
      r.act((h) {
        h.lose();
        h.receive(fake.welcomeIn(1));
        others(h, 0, 200);
        h.receive(fake.sStart(1, 2, 4, [100, 250, 300, 250]));
        h.receive(fake.sEnd(1));
        others(h, 2, 300);
        h.receive(fake.ready());
      });
      await t.pump();
      for (final (i, s) in r.h.board.strokes.indexed) {
        expect(s.points, old[i].points);
        expect(identical(s.points, old[i].points), isFalse); // sent again
      }
      final (after, _) = cachedImage();
      expect(identical(after, before), isTrue);
      await expectAsFresh(t, r.h.board);
    });
  });

  testWidgets('a cached stroke that got shorter redraws only its area, the '
      'strokes overlapping it whole and in order (004 FR-14, NFR-4, D14)', (
    t,
  ) async {
    final under = stroke(0, 0, 8, [20, 90, 140, 90]);
    Stroke cut(List<double> rest) =>
        stroke(1, 1, 8, [80.3, 20.1, 80.3, 60.2, ...rest]);
    final over = stroke(2, 2, 8, [20, 40, 140, 40]);
    final separate = stroke(3, 3, 8, [20, 150, 140, 150]);
    final whole = cut([80.3, 120.4]);
    final h = Harness(
      state(Status.connected),
      boardOf([under, whole, over, separate]),
    );
    await h.pump(t);
    final old = await layer(t);
    expect(old.at(80, 75), cursorColors[1]);
    expect(old.at(80, 90), cursorColors[1]);

    // Moved inside its own list: only a full rebuild would draw it there.
    separate.points[1] = separate.points[3] = 170;
    await h.draw(t, boardOf([under, cut([]), over, separate]));
    final now = await layer(t);
    expect(now.at(80, 30), cursorColors[1]);
    expect(now.at(80, 40), cursorColors[2]);
    expect(now.at(80, 75).a, 0);
    expect(now.at(80, 90), cursorColors[0]);
    expect(now.at(80, 115).a, 0);
    expect(now.at(80, 150), cursorColors[3]);
    expect(now.at(80, 170).a, 0);
    final b = strokeBounds(whole).inflate(1);
    final area = Rect.fromLTRB(
      (b.left * old.dpr).floorToDouble(),
      (b.top * old.dpr).floorToDouble(),
      (b.right * old.dpr).ceilToDouble(),
      (b.bottom * old.dpr).ceilToDouble(),
    );
    expect(now.differsFrom(old, outside: area), 0);

    // The same as drawing the new strokes from nothing.
    separate.points[1] = separate.points[3] = 150;
    await expectAsFresh(t, h.board.value);
  });

  testWidgets(
    'after an equal check the cache keeps the board\'s newest stroke, '
    'so the next check compares the same list (004 NFR-4, D14)',
    (t) async {
      Board b() => boardOf([
        stroke(0, 0, 8, [20, 60, 140, 60]),
        stroke(1, 1, 8, [20, 100, 140, 100]),
      ]);
      final h = Harness(state(Status.connected), b());
      await h.pump(t);
      final newest = b();
      await h.draw(t, newest);
      final points = newest.strokes[1].points;
      points[1] = points[3] = 140;
      await h.draw(
        t,
        boardOf([
          ...newest.strokes,
          stroke(2, 2, 8, [20, 180, 140, 180]),
        ]),
      );
      final shown = await layer(t);
      expect(shown.at(80, 60), cursorColors[0]);
      expect(shown.at(80, 100), cursorColors[1]);
      expect(shown.at(80, 140).a, 0);
      expect(shown.at(80, 180), cursorColors[2]);
    },
  );

  testWidgets('a primary press over the board starts a stroke at its board '
      'position, then its moves and release; right and middle buttons draw '
      'nothing; releasing the primary button ends it (FR-1, FR-3)', (t) async {
    final h = Harness(state(Status.connected));
    await h.pump(t);
    final o = t.getTopLeft(board);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: o + const Offset(10, 120));
    await mouse.down(o + const Offset(10, 120));
    await mouse.moveTo(o + const Offset(30, 140));
    await mouse.up();
    await mouse.removePointer();
    expect(h.drawn, [
      ('down', const Offset(10, 120)),
      ('move', const Offset(30, 140)),
      ('up', const Offset(30, 140)),
    ]);

    h.drawn.clear();
    for (final buttons in [kSecondaryMouseButton, kMiddleMouseButton]) {
      final g = await t.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: buttons,
      );
      await g.addPointer(location: o + const Offset(10, 120));
      await g.down(o + const Offset(10, 120));
      await g.moveTo(o + const Offset(30, 140));
      await g.up();
      await g.removePointer();
    }
    expect(h.drawn.where((d) => d.$1 != 'up'), isEmpty, reason: '${h.drawn}');

    // The primary button released while the right one stays pressed.
    h.drawn.clear();
    final g = await t.createGesture(kind: PointerDeviceKind.mouse, pointer: 9);
    await g.addPointer(location: o + const Offset(10, 120));
    await g.down(o + const Offset(10, 120));
    await g.updateWithCustomEvent(
      PointerMoveEvent(
        pointer: 9,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
        position: o + const Offset(50, 160),
      ),
    );
    expect(h.drawn, [
      ('down', const Offset(10, 120)),
      ('up', const Offset(50, 160)),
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

    final g = await t.startGesture(o + const Offset(10, 120));
    await g.moveTo(statusBar);
    await g.moveTo(o + const Offset(40, 50));
    await g.moveTo(Offset(window.width + 10, o.dy + 50));
    await g.moveTo(statusBar);
    await g.up();
    final c = await t.startGesture(o + const Offset(10, 120));
    await c.cancel();
    expect(h.drawn, [
      ('down', const Offset(10, 120)),
      ('move', null),
      ('move', const Offset(40, 50)),
      ('move', null),
      ('move', null),
      ('up', null),
      ('down', const Offset(10, 120)),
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

  testWidgets('the 13 controls show only while Connected or Reconnecting, '
      'not while Connecting; the notice also when not (FR-7, FR-11, FR-24, '
      'edge cases; 004 FR-7, FR-9)', (t) async {
    final semantics = t.ensureSemantics();
    for (final notice in [false, true]) {
      final h = Harness(connecting, boardOf(const [], notice: notice));
      await t.pumpWidget(const SizedBox());
      await h.pump(t);
      for (final s in Status.values) {
        await h.set(t, state(s));
        for (final n in controlNames) {
          expect(
            control(n),
            s == Status.connected || s == Status.reconnecting
                ? findsOneWidget
                : findsNothing,
            reason: '$n, $s',
          );
        }
        expect(
          find.text(strokeLimitNotice),
          notice ? findsOneWidget : findsNothing,
          reason: '$s',
        );
      }
    }
    semantics.dispose();
  });

  testWidgets('each control is a button with its name and selected state, in '
      'one exclusive group, on the white toolbar (FR-7, FR-11, NFR-3)', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    final h = Harness(state(Status.connected), boardOf(const [], color: 7));
    await h.pump(t);
    for (final (i, n) in controlNames.indexed) {
      expect(
        t.getSemantics(control(n)),
        isSemantics(
          label: n,
          isButton: true,
          hasSelectedState: true,
          isSelected: i == 7 || n == 'Medium',
          isInMutuallyExclusiveGroup: true,
          isFocusable: true,
          hasTapAction: true,
        ),
        reason: n,
      );
      expect(
        t
            .widget<ColoredBox>(
              find
                  .ancestor(of: control(n), matching: find.byType(ColoredBox))
                  .first,
            )
            .color,
        boardBackground,
        reason: n,
      );
    }
    // The toolbar: top-left with an 8 px margin, the controls edge to edge.
    final o = t.getTopLeft(board);
    expect(t.getTopLeft(control('red')) - o, const Offset(8, 8));
    for (final (i, n) in controlNames.indexed) {
      expect(
        t.getRect(control(n)),
        t.getTopLeft(control('red')) + Offset(40.0 * i, 0) & const Size(40, 40),
        reason: n,
      );
    }
    semantics.dispose();
  });

  testWidgets('the selected color shows a white check mark and the ring; the '
      'selected width the ring; swatches and width lines as planned (FR-7, '
      'FR-11, NFR-3)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness(
      state(Status.connected),
      boardOf(const [], color: 2, width: 8),
    );
    await h.pump(t);
    for (final (i, n) in strokeColorNames.indexed) {
      expect(
        control(n),
        paints..circle(
          x: centre.dx,
          y: centre.dy,
          radius: 12,
          color: cursorColors[i],
          style: PaintingStyle.fill,
        ),
        reason: n,
      );
      if (i == 2) {
        expect(
          control(n),
          paints
            ..circle(radius: 12, color: cursorColors[i])
            ..path(
              color: boardBackground,
              style: PaintingStyle.stroke,
              strokeWidth: 2,
            )
            ..circle(radius: ringRadius, color: statusForeground),
        );
        expect(control(n), ring());
      } else {
        expect(control(n), isNot(ring()), reason: n);
        expect(control(n), isNot(paints..path()), reason: n);
      }
    }
    for (final (i, n) in widthNames.indexed) {
      final w = widths[i];
      expect(
        control(n),
        paints..something((method, args) {
          if (method != #drawLine) return false;
          final paint = args[2] as Paint;
          return args[0] == Offset(10 + w / 2, 20) &&
              args[1] == Offset(30 - w / 2, 20) &&
              paint.color.toARGB32() == statusForeground.toARGB32() &&
              paint.strokeWidth == w &&
              paint.strokeCap == StrokeCap.round;
        }),
        reason: n,
      );
      expect(control(n), n == 'Thick' ? ring() : isNot(ring()), reason: n);
    }
    semantics.dispose();
  });

  testWidgets('Tab reaches the 13 controls in order, the focused one shows the '
      'outline, Enter and Space select it (NFR-3, FR-9, FR-13)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness(state(Status.connected), boardOf(const [], color: 4));
    await h.pump(t);
    for (final n in controlNames) {
      expect(control(n), isNot(focusOutline()), reason: n);
    }
    for (final n in controlNames) {
      await key(t, LogicalKeyboardKey.tab);
      expect(focusedControl(t), n);
      for (final other in controlNames) {
        expect(
          control(other),
          other == n ? focusOutline() : isNot(focusOutline()),
          reason: 'focus on $n, $other',
        );
      }
    }
    expect(h.selected, isEmpty);

    // Back to olive (Shift+Tab), then Enter; Thick, then Space.
    for (var i = 0; i < 10; i++) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await key(t, LogicalKeyboardKey.tab);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }
    expect(focusedControl(t), 'olive');
    await key(t, LogicalKeyboardKey.enter);
    expect(h.selected, [('color', 2)]);
    expect(control('olive'), ring());
    expect(control('teal'), isNot(ring()));
    for (var i = 0; i < 10; i++) {
      await key(t, LogicalKeyboardKey.tab);
    }
    expect(focusedControl(t), 'Thick');
    await key(t, LogicalKeyboardKey.space);
    expect(h.selected, [('color', 2), ('width', 8.0)]);
    expect(control('Thick'), ring());
    expect(control('Medium'), isNot(ring()));
    expect(h.drawn, isEmpty);
    semantics.dispose();
  });

  testWidgets('on the web Enter (a ButtonActivateIntent) selects too '
      '(NFR-3)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness(state(Status.connected));
    await h.pump(
      t,
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.enter):
            const ButtonActivateIntent(),
      },
    );
    await key(t, LogicalKeyboardKey.tab);
    await key(t, LogicalKeyboardKey.tab);
    expect(focusedControl(t), 'orange');
    await key(t, LogicalKeyboardKey.enter);
    expect(h.selected, [('color', 1)]);
    semantics.dispose();
  });

  testWidgets('pressing a control selects it and draws nothing; moving onto '
      'one while drawing ends the stroke; the cursor is still reported over '
      'the controls (Definitions: over the board, FR-1, FR-3)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness(state(Status.connected));
    await h.pump(t);
    final o = t.getTopLeft(board);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: o + const Offset(300, 300));
    for (final n in ['blue', 'Thick']) {
      await mouse.moveTo(t.getCenter(control(n)));
      await mouse.down(t.getCenter(control(n)));
      await mouse.up();
      await t.pump();
    }
    expect(h.selected, [('color', 5), ('width', 8.0)]);
    expect(control('blue'), ring());
    expect(h.drawn.where((d) => d.$1 == 'down'), isEmpty, reason: '${h.drawn}');
    expect(h.drawn.where((d) => d.$2 != null), isEmpty, reason: '${h.drawn}');
    expect(h.reported, contains(t.getCenter(control('blue')) - o));

    h.drawn.clear();
    h.reported.clear();
    final teal = t.getCenter(control('teal'));
    await mouse.moveTo(o + const Offset(300, 300));
    await mouse.down(o + const Offset(300, 300));
    await mouse.moveTo(teal);
    await mouse.moveTo(o + const Offset(300, 320));
    await mouse.up();
    await t.pump();
    expect(h.drawn, [
      ('down', const Offset(300, 300)),
      ('move', null),
      ('move', const Offset(300, 320)),
      ('up', const Offset(300, 320)),
    ]);
    expect(h.reported, [
      const Offset(300, 300),
      teal - o,
      const Offset(300, 320),
    ]);
    expect(h.selected, [('color', 5), ('width', 8.0)]); // no tap on teal
    semantics.dispose();
  });

  testWidgets('the stroke-limit notice: its exact text below the toolbar, '
      'exposed, announced once without moving focus, kept when Reconnecting; '
      'pressing on it draws nothing (FR-23, FR-24, NFR-3)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness(state(Status.connected));
    await h.pump(t);
    await key(t, LogicalKeyboardKey.tab);
    final focusBefore = FocusManager.instance.primaryFocus;
    announced(t);
    expect(find.text(strokeLimitNotice), findsNothing);

    await h.draw(t, boardOf(const [], notice: true));
    expect(find.text(strokeLimitNotice), findsOneWidget);
    expect(find.bySemanticsLabel(strokeLimitNotice), findsOneWidget);
    expect(announced(t), [strokeLimitNotice]);
    expect(FocusManager.instance.primaryFocus, focusBefore);
    final text = t.widget<Text>(find.text(strokeLimitNotice));
    expect(text.style?.color, statusForeground);
    expect(
      t
          .widget<ColoredBox>(
            find
                .ancestor(
                  of: find.text(strokeLimitNotice),
                  matching: find.byType(ColoredBox),
                )
                .first,
          )
          .color,
      statusBackground,
    );
    final box = find
        .ancestor(
          of: find.text(strokeLimitNotice),
          matching: find.byType(ColoredBox),
        )
        .first;
    expect(t.getTopLeft(box).dx, t.getTopLeft(control('red')).dx);
    expect(t.getTopLeft(box).dy, t.getBottomLeft(control('red')).dy + 8);
    expect(
      t.getTopLeft(find.text(strokeLimitNotice)) - t.getTopLeft(box),
      const Offset(8, 8),
    );

    // Pressing on the notice draws nothing.
    final g = await t.startGesture(t.getCenter(find.text(strokeLimitNotice)));
    await g.up();
    expect(h.drawn.where((d) => d.$1 == 'down'), isEmpty, reason: '${h.drawn}');

    // More board changes, then Reconnecting: no second announcement.
    await h.draw(
      t,
      boardOf([
        stroke(0, 1, 2, [300, 300]),
      ], notice: true),
    );
    await h.draw(t, withSelection(h.board.value, color: 3));
    expect(announced(t), isEmpty);
    await h.set(t, state(Status.reconnecting));
    expect(announced(t), [statusText(Status.reconnecting)]);
    expect(find.text(strokeLimitNotice), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a notice already on the board when the screen is built is '
      'announced once (NFR-3)', (t) async {
    final h = Harness(state(Status.connected), boardOf(const [], notice: true));
    await h.pump(t);
    expect(announced(t), ['Connected', strokeLimitNotice]);
    await h.draw(
      t,
      boardOf([
        stroke(0, 1, 2, [300, 300]),
      ], notice: true),
    );
    expect(announced(t), isEmpty);
  });

  testWidgets('003: the eraser control right after Thick while Connected or '
      'Reconnecting; the size controls right after it only while erasing, '
      '64 px, top-aligned; two white rows (FR-1, FR-23, Interface; 004 FR-7, '
      'FR-9)', (t) async {
    final semantics = t.ensureSemantics();
    for (final erasing in [false, true]) {
      final h = Harness(connecting, boardOf(const [], erasing: erasing));
      await t.pumpWidget(const SizedBox());
      await h.pump(t);
      for (final s in Status.values) {
        await h.set(t, state(s));
        final on = s == Status.connected || s == Status.reconnecting;
        expect(
          control('Eraser'),
          on ? findsOneWidget : findsNothing,
          reason: '$s',
        );
        for (final n in sizeNames) {
          expect(
            control(n),
            on && erasing ? findsOneWidget : findsNothing,
            reason: '$n, $s, erasing $erasing',
          );
        }
      }
      await h.set(t, state(Status.connected));
    }
    final red = t.getTopLeft(control('red'));
    expect(
      t.getRect(control('Eraser')),
      red + const Offset(520, 0) & const Size(40, 40),
    );
    // 005 FR-6, FR-25: the size controls now follow the Stroke eraser control.
    for (final (i, n) in sizeNames.indexed) {
      expect(
        t.getRect(control(n)),
        red + Offset(600 + 64.0 * i, 0) & const Size(64, 64),
        reason: n,
      );
    }
    Finder row(String n) =>
        find.ancestor(of: control(n), matching: find.byType(ColoredBox)).first;
    for (final n in ['red', 'Eraser']) {
      expect(t.getRect(row(n)), red & const Size(600, 40));
    }
    for (final n in sizeNames) {
      expect(
        t.getRect(row(n)),
        red + const Offset(600, 0) & const Size(192, 64),
      );
      expect(t.widget<ColoredBox>(row(n)).color, boardBackground);
    }
    semantics.dispose();
  });

  testWidgets('004: "Reconnecting…" in the status colors, announced once '
      'without moving focus; the controls stay, keep their selection and '
      'keep focus, and pressing still draws (FR-6, FR-7, NFR-3)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness(
      state(Status.connected, {3: const Offset(10, 10)}),
      boardOf(const [], color: 5, erasing: true, eraser: 24),
    );
    await h.pump(t);
    await key(t, LogicalKeyboardKey.tab); // focus on the first control
    expect(focusedControl(t), 'red');
    final focusBefore = FocusManager.instance.primaryFocus;
    announced(t);

    await h.set(t, state(Status.reconnecting));
    expect(announced(t), [statusText(Status.reconnecting)]);
    expect(statusText(Status.reconnecting), 'Reconnecting…');
    final text = find.text('Reconnecting…');
    expect(text, findsOneWidget);
    expect(find.bySemanticsLabel('Reconnecting…'), findsOneWidget);
    expect(t.widget<Text>(text).style?.color, statusForeground);
    expect(
      t
          .widget<ColoredBox>(
            find.ancestor(of: text, matching: find.byType(ColoredBox)).first,
          )
          .color,
      statusBackground,
    );
    expect(FocusManager.instance.primaryFocus, focusBefore);
    expect(focusedControl(t), 'red');
    for (final n in erasingNames) {
      expect(control(n), findsOneWidget, reason: n);
    }
    expect(
      t.getSemantics(control(strokeColorNames[5])),
      isSemantics(isSelected: true, isButton: true, hasTapAction: true),
    );
    expect(
      t.getSemantics(control('Large eraser')),
      isSemantics(isSelected: true, isButton: true, hasTapAction: true),
    );

    // The state notified again with the same status: no second announcement.
    await h.set(t, state(Status.reconnecting, <int, Offset>{}));
    expect(announced(t), isEmpty);
    expect(FocusManager.instance.primaryFocus, focusBefore);

    // A control and a press on the board still work (FR-7).
    await key(t, LogicalKeyboardKey.enter);
    expect(h.selected, [('color', 0)]);
    final g = await t.startGesture(t.getTopLeft(board) + const Offset(300, 300));
    await g.up();
    expect(h.drawn.first, ('down', const Offset(300, 300)));

    await h.set(t, state(Status.connected));
    expect(announced(t), ['Connected']);
    expect(FocusManager.instance.primaryFocus, focusBefore);
    semantics.dispose();
  });

  testWidgets('003: "Eraser" is a toggle button selected while erasing; the '
      'size controls are buttons in one exclusive group; colors and widths '
      'keep exposing their selection (FR-1, FR-5, FR-23, NFR-2)', (t) async {
    final semantics = t.ensureSemantics();
    for (final erasing in [false, true]) {
      final h = Harness(
        state(Status.connected),
        boardOf(const [], color: 7, erasing: erasing, eraser: 24),
      );
      await t.pumpWidget(const SizedBox());
      await h.pump(t);
      expect(
        t.getSemantics(control('Eraser')),
        isSemantics(
          label: 'Eraser',
          isButton: true,
          hasSelectedState: true,
          isSelected: erasing,
          isInMutuallyExclusiveGroup: false,
          isFocusable: true,
          hasTapAction: true,
        ),
      );
      for (final (i, n) in controlNames.indexed) {
        expect(
          t.getSemantics(control(n)),
          isSemantics(
            label: n,
            hasSelectedState: true,
            isSelected: i == 7 || n == 'Medium',
          ),
          reason: n,
        );
      }
      if (!erasing) continue;
      for (final n in sizeNames) {
        expect(
          t.getSemantics(control(n)),
          isSemantics(
            label: n,
            isButton: true,
            hasSelectedState: true,
            isSelected: n == 'Large eraser',
            isInMutuallyExclusiveGroup: true,
            isFocusable: true,
            hasTapAction: true,
          ),
          reason: n,
        );
      }
    }
    semantics.dispose();
  });

  testWidgets('003: Tab reaches 15 controls while drawing and 18 while '
      'erasing, each showing the outline; Enter and Space toggle the eraser '
      'and select a size; nothing is erased (FR-1, FR-3, FR-4, FR-23, FR-25, '
      'NFR-2)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness(state(Status.connected));
    await h.pump(t);
    Rect outlineOf(String n) =>
        sizeNames.contains(n) ? const Rect.fromLTRB(2, 2, 62, 62) : outline;
    Future<void> tabThrough(List<String> names) async {
      for (final n in names) {
        await key(t, LogicalKeyboardKey.tab);
        expect(focusedControl(t), n);
        for (final other in names) {
          expect(
            control(other),
            other == n
                ? focusOutline(outlineOf(other))
                : isNot(focusOutline(outlineOf(other))),
            reason: 'focus on $n, $other',
          );
        }
      }
    }

    Future<void> back(int times) async {
      for (var i = 0; i < times; i++) {
        await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await key(t, LogicalKeyboardKey.tab);
        await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
    }

    // 005 FR-25: the Stroke eraser control follows the eraser control, so
    // 15 controls while drawing and 18 while erasing.
    await tabThrough(drawingNames);
    await key(t, LogicalKeyboardKey.tab); // past the last one
    expect(focusedControl(t), isNot('Stroke eraser'));
    expect(h.selected, isEmpty);

    await back(2);
    expect(focusedControl(t), 'Eraser');
    await key(t, LogicalKeyboardKey.enter);
    expect(h.selected, [('eraser', 0)]);
    expect(h.board.value.tool == Tool.erase, isTrue);
    expect(focusedControl(t), 'Eraser');
    await tabThrough(['Stroke eraser', ...sizeNames]);
    await key(t, LogicalKeyboardKey.space); // Large
    await back(2);
    expect(focusedControl(t), 'Small eraser');
    await key(t, LogicalKeyboardKey.enter);
    expect(h.selected, [
      ('eraser', 0),
      ('eraser size', 24),
      ('eraser size', 4),
    ]);
    expect(h.board.value.eraser, 4);
    await back(2);
    expect(focusedControl(t), 'Eraser');
    await key(t, LogicalKeyboardKey.space); // back to drawing
    expect(h.board.value.tool == Tool.erase, isFalse);
    expect(control('Small eraser'), findsNothing);
    expect(h.drawn, isEmpty);

    // From the start while erasing: all 18 in order.
    final h2 = Harness(
      state(Status.connected),
      boardOf(const [], erasing: true),
    );
    await t.pumpWidget(const SizedBox());
    await h2.pump(t);
    await tabThrough(erasingNames);
    semantics.dispose();
  });

  testWidgets('003: the eraser glyph, its ring while erasing; dots of 8, 24 '
      'and 48 px with the ring on the selected size only; colors and widths '
      'keep their ring while erasing (FR-1, FR-5, FR-27, NFR-2)', (t) async {
    final semantics = t.ensureSemantics();
    final glyph = paints
      ..rotate(angle: -pi / 4)
      ..rect(
        rect: Rect.fromCenter(center: Offset.zero, width: 18, height: 10),
        color: statusForeground,
        style: PaintingStyle.stroke,
        strokeWidth: 2,
      )
      ..rect(
        rect: const Rect.fromLTRB(-9, -5, -3, 5),
        color: statusForeground,
        style: PaintingStyle.fill,
      );
    for (final erasing in [false, true]) {
      final h = Harness(
        state(Status.connected),
        boardOf(const [], color: 2, width: 8, erasing: erasing),
      );
      await t.pumpWidget(const SizedBox());
      await h.pump(t);
      expect(control('Eraser'), glyph);
      expect(control('Eraser'), erasing ? ring() : isNot(ring()));
      expect(control('olive'), ring());
      expect(control('Thick'), ring());
      expect(control('Medium'), isNot(ring()));
      if (!erasing) continue;
      for (final hit in hits) {
        await h.draw(t, withEraser(h.board.value, hit: hit));
        for (final (i, n) in sizeNames.indexed) {
          expect(
            control(n),
            paints..circle(
              x: sizeCentre.dx,
              y: sizeCentre.dy,
              radius: hits[i],
              color: statusForeground,
              style: PaintingStyle.fill,
            ),
            reason: n,
          );
          final r = ring(at: sizeCentre, radius: i == 2 ? 27 : 15);
          expect(control(n), hits[i] == hit ? r : isNot(r), reason: '$n, $hit');
        }
      }
    }
    semantics.dispose();
  });

  testWidgets('003: while erasing, pressing a control never erases and moving '
      'onto one ends the erase; the notice does not block an erase but blocks '
      'a stroke (FR-5, FR-7, FR-9, Q20)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness(
      state(Status.connected),
      boardOf(const [], notice: true, erasing: true),
    );
    await h.pump(t);
    final o = t.getTopLeft(board);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: o + const Offset(300, 300));
    for (final n in ['Large eraser', 'Medium eraser', 'blue', 'Eraser']) {
      await mouse.moveTo(t.getCenter(control(n)));
      await mouse.down(t.getCenter(control(n)));
      await mouse.up();
      await t.pump();
    }
    expect(h.selected, [
      ('eraser size', 24.0),
      ('eraser size', 12.0),
      ('color', 5),
      ('eraser', 0),
    ]);
    expect(h.board.value.tool == Tool.erase, isTrue);
    expect(h.drawn.where((d) => d.$2 != null), isEmpty, reason: '${h.drawn}');

    // An erase dragged over a size control ends there.
    h.drawn.clear();
    await mouse.moveTo(o + const Offset(300, 300));
    await mouse.down(o + const Offset(300, 300));
    await mouse.moveTo(t.getCenter(control('Small eraser')));
    await mouse.moveTo(o + const Offset(300, 320));
    await mouse.up();
    expect(h.drawn, [
      ('down', const Offset(300, 300)),
      ('move', null),
      ('move', const Offset(300, 320)),
      ('up', const Offset(300, 320)),
    ]);

    // The notice counts as over the board for an erase.
    h.drawn.clear();
    final notice = t.getCenter(find.text(strokeLimitNotice));
    await mouse.moveTo(notice);
    await mouse.down(notice);
    await mouse.moveTo(notice + const Offset(10, 0));
    await mouse.up();
    expect(h.drawn, [
      ('down', notice - o),
      ('move', notice + const Offset(10, 0) - o),
      ('up', notice + const Offset(10, 0) - o),
    ]);

    // A stroke still in progress after the eraser was selected: the notice
    // blocks it (erasingGesture is false).
    h.drawn.clear();
    final b = h.board.value;
    await h.draw(t, (
      strokes: b.strokes,
      drawing: 0,
      lastPointMs: null,
      nextLocal: 1,
      color: b.color,
      width: b.width,
      notice: true,
      tool: Tool.erase,
      eraser: b.eraser,
      erase: null,
      unstarted: null,
      unsure: const {},
    ));
    await mouse.moveTo(o + const Offset(300, 300));
    await mouse.down(o + const Offset(300, 300));
    await mouse.moveTo(notice);
    await mouse.up();
    expect(h.drawn, [
      ('down', const Offset(300, 300)),
      ('move', null),
      ('up', null),
    ]);

    // Drawing selected: pressing on the notice starts nothing.
    h.drawn.clear();
    await h.draw(t, boardOf(const [], notice: true));
    await mouse.moveTo(notice);
    await mouse.down(notice);
    await mouse.up();
    expect(h.drawn.where((d) => d.$1 == 'down'), isEmpty, reason: '${h.drawn}');
    await mouse.removePointer();
    semantics.dispose();
  });

  testWidgets('003: the notice is announced again each time it reappears '
      '(FR-19, NFR-2)', (t) async {
    final h = Harness(state(Status.connected));
    await h.pump(t);
    announced(t);
    await h.draw(t, boardOf(const [], notice: true));
    expect(announced(t), [strokeLimitNotice]);
    await h.draw(t, boardOf(const []));
    expect(find.text(strokeLimitNotice), findsNothing);
    expect(announced(t), isEmpty);
    await h.draw(t, boardOf(const [], notice: true));
    expect(announced(t), [strokeLimitNotice]);
    await h.draw(t, boardOf(const [], notice: true, color: 3));
    expect(announced(t), isEmpty);
  });

  // Spec 005 (plan D12, D15, Interface, Painting; T8).

  testWidgets('005: the Stroke eraser control right after the eraser control '
      'whenever that one shows, whichever tool is selected; the size controls '
      'after it while either eraser is selected (FR-6, FR-25; 004 FR-7, '
      'FR-9)', (t) async {
    final semantics = t.ensureSemantics();
    for (final tool in Tool.values) {
      final h = Harness(connecting, boardOf(const [], tool: tool));
      await t.pumpWidget(const SizedBox());
      await h.pump(t);
      for (final s in Status.values) {
        await h.set(t, state(s));
        final on = s == Status.connected || s == Status.reconnecting;
        for (final n in ['Eraser', 'Stroke eraser']) {
          expect(
            control(n),
            on ? findsOneWidget : findsNothing,
            reason: '$n, $s, $tool',
          );
        }
        for (final n in sizeNames) {
          expect(
            control(n),
            on && tool != Tool.draw ? findsOneWidget : findsNothing,
            reason: '$n, $s, $tool',
          );
        }
      }
      await h.set(t, state(Status.connected));
      final red = t.getTopLeft(control('red'));
      expect(
        t.getRect(control('Stroke eraser')),
        red + const Offset(560, 0) & const Size(40, 40),
        reason: '$tool',
      );
      if (tool == Tool.draw) continue;
      for (final (i, n) in sizeNames.indexed) {
        expect(
          t.getRect(control(n)),
          red + Offset(600 + 64.0 * i, 0) & const Size(64, 64),
          reason: '$n, $tool',
        );
      }
    }
    semantics.dispose();
  });

  testWidgets('005: "Eraser" and "Stroke eraser" are toggle buttons; the '
      'selected one tells the tool, neither selected means drawing (FR-25, '
      'FR-27, NFR-3)', (t) async {
    final semantics = t.ensureSemantics();
    for (final tool in Tool.values) {
      final h = Harness(
        state(Status.connected),
        boardOf(const [], tool: tool, eraser: 4),
      );
      await t.pumpWidget(const SizedBox());
      await h.pump(t);
      for (final (n, mine) in [
        ('Eraser', Tool.erase),
        ('Stroke eraser', Tool.strokeErase),
      ]) {
        expect(
          t.getSemantics(control(n)),
          isSemantics(
            label: n,
            isButton: true,
            hasSelectedState: true,
            isSelected: tool == mine,
            isInMutuallyExclusiveGroup: false,
            isFocusable: true,
            hasTapAction: true,
          ),
          reason: '$n, $tool',
        );
      }
      if (tool == Tool.draw) continue;
      for (final n in sizeNames) {
        expect(
          t.getSemantics(control(n)),
          isSemantics(
            label: n,
            isButton: true,
            isSelected: n == 'Small eraser',
            isInMutuallyExclusiveGroup: true,
          ),
          reason: '$n, $tool',
        );
      }
    }
    semantics.dispose();
  });

  testWidgets('005: Tab reaches the Stroke eraser control after the eraser '
      'control and before the sizes; Enter and Space toggle it, switch '
      'between the erasers and keep the shared size; its focus outline; '
      'nothing is erased (FR-6, FR-25, FR-27, FR-29, NFR-3)', (t) async {
    final semantics = t.ensureSemantics();
    final h = Harness(state(Status.connected));
    await h.pump(t);
    Future<void> back(int times) async {
      for (var i = 0; i < times; i++) {
        await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await key(t, LogicalKeyboardKey.tab);
        await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
    }

    for (final n in drawingNames) {
      await key(t, LogicalKeyboardKey.tab);
      expect(focusedControl(t), n);
    }
    expect(control('Stroke eraser'), focusOutline());
    expect(control('Eraser'), isNot(focusOutline()));
    await key(t, LogicalKeyboardKey.enter);
    expect(h.selected, [('stroke eraser', 0)]);
    expect(h.board.value.tool, Tool.strokeErase);
    expect(focusedControl(t), 'Stroke eraser');
    for (final n in sizeNames) {
      await key(t, LogicalKeyboardKey.tab);
      expect(focusedControl(t), n);
    }
    await key(t, LogicalKeyboardKey.space); // Large, for both erasers
    expect(h.board.value.eraser, 24);
    await back(3);
    expect(focusedControl(t), 'Stroke eraser');
    await back(1);
    expect(focusedControl(t), 'Eraser');
    await key(t, LogicalKeyboardKey.space); // straight to the Eraser
    expect(h.board.value.tool, Tool.erase);
    expect(h.board.value.eraser, 24);
    expect(
      t.getSemantics(control('Large eraser')),
      isSemantics(isSelected: true),
    );
    await key(t, LogicalKeyboardKey.tab);
    expect(focusedControl(t), 'Stroke eraser');
    await key(t, LogicalKeyboardKey.enter); // straight to the Stroke eraser
    expect(h.board.value.tool, Tool.strokeErase);
    await key(t, LogicalKeyboardKey.space); // again: drawing
    expect(h.board.value.tool, Tool.draw);
    expect(control('Small eraser'), findsNothing);
    expect(focusedControl(t), 'Stroke eraser');
    expect(h.selected, [
      ('stroke eraser', 0),
      ('eraser size', 24),
      ('eraser', 0),
      ('stroke eraser', 0),
      ('stroke eraser', 0),
    ]);
    expect(h.drawn, isEmpty);
    semantics.dispose();
  });

  testWidgets('005: the Stroke eraser glyph (a wavy 2 px line and a 2 px '
      'slash in the toolbar color, no text) and its ring while selected; the '
      'eraser glyph unchanged (FR-25, NFR-3, D15)', (t) async {
    final semantics = t.ensureSemantics();
    PaintPatternPredicate line2() => (method, args) {
      if (method != #drawPath && method != #drawLine) return false;
      final paint = args.last as Paint;
      return paint.color.toARGB32() == statusForeground.toARGB32() &&
          paint.style == PaintingStyle.stroke &&
          paint.strokeWidth == 2;
    };
    for (final tool in Tool.values) {
      final h = Harness(state(Status.connected), boardOf(const [], tool: tool));
      await t.pumpWidget(const SizedBox());
      await h.pump(t);
      expect(
        control('Stroke eraser'),
        paints
          ..something(line2())
          ..something(line2()),
      );
      expect(
        control('Stroke eraser'),
        tool == Tool.strokeErase ? ring() : isNot(ring()),
        reason: '$tool',
      );
      expect(
        control('Eraser'),
        tool == Tool.erase ? ring() : isNot(ring()),
        reason: '$tool',
      );
      expect(
        find.descendant(
          of: find.byType(BoardScreen),
          matching: find.byType(Text),
        ),
        findsOneWidget, // the status only
      );
    }
    semantics.dispose();
  });

  testWidgets('005: the two glyphs, painted at 40 px in one color, differ by '
      'shape: at least 25% of the pixels inked in either are inked in only '
      'one (NFR-3, Q21)', (t) async {
    final dpr = t.view.devicePixelRatio;
    final side = (40 * dpr).round();
    Future<List<bool>> inked(Tool tool) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(dpr);
      paintToolGlyph(canvas, const Offset(20, 20), tool);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(side, side);
      final bytes = (await t.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
      ))!;
      picture.dispose();
      image.dispose();
      final out = <bool>[];
      for (var i = 0; i < bytes.lengthInBytes; i += 4) {
        final a = bytes.getUint8(i + 3);
        // One color: every fully inked pixel is the toolbar color.
        if (a == 255) {
          expect(
            Color.fromARGB(
              255,
              bytes.getUint8(i),
              bytes.getUint8(i + 1),
              bytes.getUint8(i + 2),
            ).toARGB32(),
            statusForeground.toARGB32(),
          );
        }
        out.add(a > 0); // any coverage counts as inked
      }
      return out;
    }

    final eraser = await inked(Tool.erase);
    final strokeEraser = await inked(Tool.strokeErase);
    var either = 0, onlyOne = 0;
    for (var i = 0; i < eraser.length; i++) {
      if (eraser[i] || strokeEraser[i]) either++;
      if (eraser[i] != strokeEraser[i]) onlyOne++;
    }
    expect(eraser.where((x) => x).length, greaterThan(0));
    expect(strokeEraser.where((x) => x).length, greaterThan(0));
    // ignore: avoid_print
    print(
      'glyphs: $onlyOne of $either inked pixels in only one '
      '(${(100 * onlyOne / either).toStringAsFixed(1)}%)',
    );
    expect(onlyOne / either, greaterThanOrEqualTo(0.25));
  });

  testWidgets('005: the updated message: its exact text as the status in the '
      'status colors, announced once without moving focus; the controls '
      'hidden, a focused one losing focus, none reached by Tab; the board '
      'and the notice kept (FR-33, NFR-3)', (t) async {
    final semantics = t.ensureSemantics();
    final strokes = [
      stroke(0, 0, 8, [20, 300, 200, 300]),
    ];
    for (final from in [Status.connecting, Status.reconnecting]) {
      final h = Harness(
        state(from),
        boardOf(strokes, notice: true, tool: Tool.strokeErase),
      );
      await t.pumpWidget(const SizedBox());
      await h.pump(t);
      if (from == Status.reconnecting) {
        for (var i = 0; i < drawingNames.length; i++) {
          await key(t, LogicalKeyboardKey.tab);
        }
        expect(focusedControl(t), 'Stroke eraser');
      }
      expect((await layer(t)).at(100, 300), cursorColors[0]);
      announced(t);

      await h.set(t, state(Status.updated));
      const text = 'Tandem has been updated. Reload the page to keep working.';
      expect(statusText(Status.updated), text);
      expect(announced(t), [text]);
      expect(find.text(text), findsOneWidget);
      expect(find.bySemanticsLabel(text), findsOneWidget);
      expect(t.widget<Text>(find.text(text)).style?.color, statusForeground);
      expect(
        t
            .widget<ColoredBox>(
              find
                  .ancestor(
                    of: find.text(text),
                    matching: find.byType(ColoredBox),
                  )
                  .first,
            )
            .color,
        statusBackground,
      );
      expect(find.text(newBoard), findsNothing);
      for (final n in erasingNames) {
        expect(control(n), findsNothing, reason: '$n, from $from');
      }
      expect(focusedControl(t), isNull);
      final focus = FocusManager.instance.primaryFocus;
      expect(
        focus == null ||
            focus.context == null ||
            find
                .ancestor(
                  of: find.byWidget(focus.context!.widget),
                  matching: find.byKey(const Key('board')),
                )
                .evaluate()
                .isEmpty,
        isTrue,
        reason: 'focus inside the board: $focus',
      );
      for (var i = 0; i < 3; i++) {
        await key(t, LogicalKeyboardKey.tab);
        expect(focusedControl(t), isNull);
      }
      expect(find.text(strokeLimitNotice), findsOneWidget);
      // The board as it was (the status bar may wrap, so not every pixel).
      expect((await layer(t)).at(100, 300), cursorColors[0]);
      expect(h.board.value.strokes, strokes);
      await h.set(t, state(Status.updated));
      expect(announced(t), isEmpty);
    }
    semantics.dispose();
  });

  testWidgets('005: a stroke with erased parts is painted as its remaining '
      'pieces in its color and width with round ends, nothing in the gap or '
      'inside the dot, at its place in the stacking order; cached or not '
      '(FR-2, FR-5, FR-7)', (t) async {
    // 280 px long: runs [400, 600] erase 112..168, x = 132..188.
    for (final done in [true, false]) {
      final under = stroke(0, 2, 8, [100, 60, 100, 140]);
      final cut = withParts(stroke(1, 1, 8, [20, 100, 300, 100], done: done), [
        400,
        600,
      ]);
      final over = stroke(2, 3, 8, [250, 60, 250, 140], done: done);
      // Exact spans (005 D5) too: 60..90 erased, x = 80..110.
      final exact = withParts(
        stroke(3, 4, 4, [50, 200, 250, 200], done: done),
        const [],
        const [(from: 30.0, to: 60.0)],
      );
      final h = Harness(
        state(Status.connected),
        boardOf([under, cut, over, exact]),
      );
      await t.pumpWidget(const SizedBox());
      await h.pump(t);
      final shown = await layer(t);
      expect(shown.at(60, 100), cursorColors[1], reason: 'done $done');
      expect(shown.at(220, 100), cursorColors[1], reason: 'done $done');
      expect(shown.at(100, 100), cursorColors[1], reason: 'over stroke 0');
      expect(shown.at(250, 100), cursorColors[3], reason: 'under stroke 2');
      // Round ends: inked on the line just past the end, not at the corner.
      expect(shown.at(134, 100).a, greaterThan(0));
      expect(shown.at(186, 100).a, greaterThan(0));
      expect(shown.at(135.2, 103.2).a, 0);
      expect(shown.at(184.8, 103.2).a, 0);
      // Nothing inside a 23 px circle around the gap's centre.
      var inside = 0;
      for (var y = 77.0; y <= 123; y += 0.5) {
        for (var x = 137.0; x <= 183; x += 0.5) {
          if ((Offset(x, y) - const Offset(160, 100)).distance <= 23 &&
              shown.at(x, y).a != 0) {
            inside++;
          }
        }
      }
      expect(inside, 0, reason: 'done $done');
      expect(shown.at(60, 200), cursorColors[4]);
      expect(shown.at(95, 200).a, 0);
      expect(shown.at(120, 200), cursorColors[4]);
    }
  });

  testWidgets('005: a cut redraws only its own area of the cached image, and '
      'never keeps an erased part\'s old picture (FR-2, FR-10, NFR-1, D12)', (
    t,
  ) async {
    final long = stroke(0, 1, 8, [20, 60, 400, 60]);
    final crossing = stroke(1, 2, 8, [300, 20, 300, 100]);
    final h = Harness(state(Status.connected), boardOf([long, crossing]));
    await h.pump(t);
    final old = await layer(t);
    expect(old.at(115, 60), cursorColors[1]);

    // Moved inside its own list: only redrawing its area would show it.
    crossing.points[0] = crossing.points[2] = 320;
    // 380 px long: runs [200, 300] erase 76..114, x = 96..134.
    final once = withParts(long, [200, 300]);
    await h.draw(t, boardOf([once, crossing]));
    final now = await layer(t);
    final b = cutBounds(long, once)!;
    final area = Rect.fromLTRB(
      (b.left * old.dpr).floorToDouble(),
      (b.top * old.dpr).floorToDouble(),
      (b.right * old.dpr).ceilToDouble(),
      (b.bottom * old.dpr).ceilToDouble(),
    );
    expect(now.differsFrom(old, outside: area), 0);
    expect(now.at(115, 60).a, 0);
    expect(now.at(60, 60), cursorColors[1]);
    expect(now.at(200, 60), cursorColors[1]);
    expect(now.at(300, 30), cursorColors[2]);

    // A second cut, then the same as drawing the board from nothing.
    crossing.points[0] = crossing.points[2] = 300;
    await h.draw(
      t,
      boardOf([
        withParts(long, [200, 300, 500, 550]),
        crossing,
      ]),
    );
    expect((await layer(t)).at(220, 60).a, 0); // 190..209, x = 210..229
    // Skia anti-aliases a path of several pieces a few levels differently
    // from one line, also at caps far from the cut (up to 24 of 255 seen), so
    // within 48 levels; an erased part left in the image differs by its full
    // ink.
    await expectAsFresh(t, h.board.value, tolerance: 48);
  });

  group('006: the not-saved notice and the can\'t-load message', () {
    const unsaved = (unsaved: true, cantLoad: false);
    const cantLoad = (unsaved: false, cantLoad: true);
    const both = (unsaved: true, cantLoad: true);
    // As in the spec's Definitions, not read from the code.
    const notSavedText =
        "This board isn't being saved right now. New changes may be lost.";
    const cantLoadText =
        "This board can't be loaded right now. Tandem will keep trying.";

    /// The box around a notice's text.
    Finder box(String text) => find
        .ancestor(of: find.text(text), matching: find.byType(ColoredBox))
        .first;

    void expectNeither() {
      expect(find.text(notSavedText), findsNothing);
      expect(find.text(cantLoadText), findsNothing);
    }

    testWidgets('each shows exactly its text, exposed to screen readers, in '
        'the notice colors at 4.5:1 or more, and goes (FR-19, FR-21, NFR-4)', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      final h = Harness(state(Status.connected));
      await h.pump(t);
      expectNeither();
      for (final (shown, text, other) in [
        (unsaved, notSavedText, cantLoadText),
        (cantLoad, cantLoadText, notSavedText),
      ]) {
        await h.notify(t, shown);
        expect(find.text(text), findsOneWidget);
        expect(find.bySemanticsLabel(text), findsOneWidget);
        expect(find.text(other), findsNothing);
        final ink = t.widget<Text>(find.text(text)).style!.color!;
        final paper = t.widget<ColoredBox>(box(text)).color;
        expect((ink, paper), (statusForeground, statusBackground));
        expect(
          (paper.computeLuminance() + 0.05) / (ink.computeLuminance() + 0.05),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          t.getTopLeft(find.text(text)) - t.getTopLeft(box(text)),
          const Offset(8, 8),
        );
        await h.notify(t, quiet);
        expectNeither();
      }
      semantics.dispose();
    });

    for (final width in [800.0, 320.0]) {
      testWidgets('only those that apply, stacked 8 px apart below the '
          'toolbar, the stroke-limit notice first, each readable, in a window '
          '${width.toInt()} px wide (FR-28)', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, 600);
        addTearDown(t.view.reset);
        final semantics = t.ensureSemantics();
        final h = Harness(state(Status.connected));
        await h.pump(t);
        final o = t.getTopLeft(board);
        for (final limit in [false, true]) {
          for (final n in [quiet, unsaved, cantLoad, both]) {
            await h.draw(t, boardOf(const [], notice: limit));
            await h.notify(t, n);
            final texts = [
              if (limit) strokeLimitNotice,
              if (n.unsaved) notSavedText,
              if (n.cantLoad) cantLoadText,
            ];
            var top = o + const Offset(8, 56);
            for (final text in [
              strokeLimitNotice,
              notSavedText,
              cantLoadText,
            ]) {
              if (!texts.contains(text)) {
                expect(find.text(text), findsNothing, reason: '$limit $n');
                continue;
              }
              final r = t.getRect(box(text));
              expect(r.topLeft, top, reason: '$text, $limit $n');
              expect(r.right, lessThanOrEqualTo(width - 8));
              expect(r.contains(t.getRect(find.text(text)).topLeft), isTrue);
              expect(r.bottom, t.getRect(find.text(text)).bottom + 8);
              expect(find.bySemanticsLabel(text), findsOneWidget);
              top = r.bottomLeft + const Offset(0, 8);
            }
          }
        }
        semantics.dispose();
      });
    }

    for (final text in [notSavedText, cantLoadText]) {
      testWidgets('drawing: a press on "${text.substring(0, 21)}…" starts '
          'nothing, a move onto it ends the stroke, and the cursor is still '
          'reported there (FR-28)', (t) async {
        final h = Harness(
          state(Status.connected),
          boardOf(const [], notice: true),
          both,
        );
        await h.pump(t);
        final o = t.getTopLeft(board);
        // Near each corner of the box, so all of it counts.
        final r = t.getRect(box(text)).deflate(2);
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: o + const Offset(300, 400));
        for (final at in [r.center, r.topLeft, r.bottomRight]) {
          h.drawn.clear();
          h.reported.clear();
          await mouse.moveTo(at);
          await mouse.down(at);
          await mouse.up();
          expect(h.drawn.where((d) => d.$2 != null), isEmpty, reason: '$at');
          expect(h.drawn.where((d) => d.$1 == 'down'), isEmpty);
          expect(h.reported, [at - o]);

          h.drawn.clear();
          h.reported.clear();
          await mouse.moveTo(o + const Offset(300, 400));
          await mouse.down(o + const Offset(300, 400));
          await mouse.moveTo(at);
          await mouse.up();
          expect(h.drawn.where((d) => d.$1 != 'up' || d.$2 != null), [
            ('down', const Offset(300, 400)),
            ('move', null),
          ]);
          expect(h.reported, [const Offset(300, 400), at - o]);
        }
        // Once it has gone, the same place is the board again.
        await h.notify(t, quiet);
        h.drawn.clear();
        await mouse.moveTo(r.center);
        await mouse.down(r.center);
        await mouse.up();
        expect(h.drawn, contains(('down', r.center - o)));
        await mouse.removePointer();
      });

      for (final tool in [Tool.erase, Tool.strokeErase]) {
        testWidgets('${tool.name}: a press on "${text.substring(0, 21)}…" '
            'starts an erase, and an erase goes on across it (FR-28)', (
          t,
        ) async {
          final h = Harness(
            state(Status.connected),
            boardOf(const [], notice: true, tool: tool),
            both,
          );
          await h.pump(t);
          final o = t.getTopLeft(board);
          final at = t.getCenter(box(text));
          final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: at);
          await mouse.down(at);
          await mouse.up();
          expect(h.drawn, [('down', at - o), ('up', at - o)]);

          h.drawn.clear();
          h.reported.clear();
          const from = Offset(300, 400), to = Offset(320, 400);
          await mouse.moveTo(o + from);
          await mouse.down(o + from);
          await mouse.moveTo(at);
          await mouse.moveTo(o + to);
          await mouse.up();
          expect(h.drawn.skipWhile((d) => d.$1 != 'down'), [
            ('down', from),
            ('move', at - o),
            ('move', to),
            ('up', to),
          ]);
          expect(h.reported, [from, at - o, to]);
          await mouse.removePointer();
        });
      }
    }

    testWidgets('each is announced once when it appears, not while it stays '
        'nor when it goes, again when it reappears; focus does not move '
        '(NFR-4)', (t) async {
      final h = Harness(state(Status.connected));
      await h.pump(t);
      await key(t, LogicalKeyboardKey.tab);
      final focus = FocusManager.instance.primaryFocus;
      announced(t);

      await h.notify(t, unsaved);
      expect(announced(t), [notSavedText]);
      await h.notify(t, both);
      expect(announced(t), [cantLoadText]);
      // While they stay: the board, the cursors and the status change.
      await h.draw(t, boardOf(const [], color: 3));
      await h.set(t, state(Status.connected, {1: const Offset(1, 2)}));
      expect(announced(t), isEmpty);
      await h.set(t, state(Status.reconnecting));
      expect(announced(t), [statusText(Status.reconnecting)]);
      // The stroke-limit notice appearing and going repeats neither.
      await h.draw(t, boardOf(const [], notice: true));
      expect(announced(t), [strokeLimitNotice]);
      await h.draw(t, boardOf(const []));
      expect(announced(t), isEmpty);
      await h.notify(t, cantLoad);
      expect(announced(t), isEmpty);
      await h.notify(t, quiet);
      expect(announced(t), isEmpty);
      await h.notify(t, both);
      expect(announced(t), [notSavedText, cantLoadText]);
      expect(FocusManager.instance.primaryFocus, focus);
    });

    testWidgets('already there when the screen is built: each announced once '
        '(NFR-4)', (t) async {
      final h = Harness(
        state(Status.connected),
        boardOf(const [], notice: true),
        both,
      );
      await h.pump(t);
      expect(announced(t), [
        'Connected',
        strokeLimitNotice,
        notSavedText,
        cantLoadText,
      ]);
      await h.draw(t, boardOf(const [], notice: true, color: 3));
      expect(announced(t), isEmpty);
    });

    testWidgets('the can\'t-load message with Connecting…: both readable, no '
        'controls, a press draws and erases nothing, kept and announced once '
        'through refused attempts, gone at the admission (FR-21, FR-27)', (
      t,
    ) async {
      final semantics = t.ensureSemantics();
      final r = Room();
      await r.pump(t);
      announced(t);
      r.act((h) => h.receive(fake.unreadable));
      await t.pump();
      expect(announced(t), [cantLoadText]);
      Future<void> expectWaiting() async {
        expect(find.text('Connecting…'), findsOneWidget);
        expect(find.text(cantLoadText), findsOneWidget);
        for (final n in erasingNames) {
          expect(control(n), findsNothing, reason: n);
        }
        final o = t.getTopLeft(board);
        final g = await t.startGesture(o + const Offset(300, 300));
        await g.moveTo(o + const Offset(340, 300));
        await g.up();
        await t.pump();
        expect(r.h.board.strokes, isEmpty);
        expect(r.h.sent, isEmpty);
      }

      await expectWaiting();
      r.act((h) => h.elapseMs(1000)); // the next attempt is being made
      await t.pump();
      await expectWaiting();
      r.act((h) => h.receive(fake.unreadable)); // refused again
      await t.pump();
      await expectWaiting();
      expect(announced(t), isEmpty);

      r.act((h) {
        h.elapseMs(1000);
        h.receive(fake.welcomeSaved(1, 1));
      });
      await t.pump();
      expectNeither();
      expect(control('red'), findsOneWidget);
      expect(announced(t), ['Connected']);
      semantics.dispose();
    });

    testWidgets('both with Reconnecting…: the board and the controls stay and '
        'drawing goes on; at the admission only what still holds stays '
        '(FR-19, FR-21, FR-27)', (t) async {
      final semantics = t.ensureSemantics();
      final r = Room();
      await r.pump(t);
      r.act((h) {
        h.receive(fake.welcomeSaved(1, 1));
        h.receive(fake.sStart(0, 4, 8, [100, 400, 300, 400]));
        h.receive(fake.sEnd(0));
        h.receive(fake.savingFails);
      });
      await t.pump();
      expect(find.text(notSavedText), findsOneWidget);
      expect(find.text(cantLoadText), findsNothing);
      r.act((h) {
        h.lose();
        h.elapseMs(1000);
        h.receive(fake.unreadable);
      });
      await t.pump();
      expect(find.text('Reconnecting…'), findsOneWidget);
      expect(find.text(notSavedText), findsOneWidget);
      expect(find.text(cantLoadText), findsOneWidget);
      for (final n in drawingNames) {
        expect(control(n), findsOneWidget, reason: n);
      }
      expect((await layer(t)).at(200, 400), cursorColors[4]);
      final o = t.getTopLeft(board);
      final g = await t.startGesture(o + const Offset(100, 300));
      await g.moveTo(o + const Offset(300, 300));
      await g.up();
      await t.pump();
      expect(r.h.board.strokes, hasLength(2));
      expect((await layer(t)).at(200, 300), cursorColors[2]);

      r.act((h) {
        h.elapseMs(1000);
        h.receive(fake.welcomeSaved(1, 1, unsaved: true));
      });
      await t.pump();
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text(notSavedText), findsOneWidget);
      expect(find.text(cantLoadText), findsNothing);
      r.act((h) => h.receive(fake.savingWorks));
      await t.pump();
      expectNeither();
      semantics.dispose();
    });

    testWidgets('neither shows while saving and reading work, whatever the '
        'status: joining, drawing, erasing, reconnecting, a room brought '
        'back (FR-16)', (t) async {
      for (final s in Status.values) {
        await t.pumpWidget(const SizedBox());
        await Harness(state(s), boardOf(const [], notice: true)).pump(t);
        expectNeither();
      }
      await t.pumpWidget(const SizedBox());
      announced(t);
      final r = Room();
      await r.pump(t);
      expectNeither();
      for (final step in <void Function(fake.Harness)>[
        (h) => h.receive(fake.welcomeSaved(1, 1)),
        (h) => h.receive(fake.sStart(0, 4, 8, [100, 400, 300, 400])),
        (h) => h.receive(fake.sEnd(0)),
        (h) => h.receive(fake.readySaved()),
        (h) => h.client.strokeDown(const Offset(50, 300)),
        (h) => h.client.strokeUp(const Offset(90, 300)),
        (h) => h.receive(fake.sAccepted(1)),
        (h) => h.client.toggleStrokeEraser(),
        (h) => h.client.strokeDown(const Offset(200, 400)),
        (h) => h.client.strokeUp(const Offset(200, 400)),
        (h) => h.lose(),
        (h) => h.elapseMs(1000),
        (h) => h.receive(fake.welcomeSaved(1, 2)), // brought back
        (h) => h.receive(fake.sStart(1, 2, 4, [50, 300, 90, 300])),
        (h) => h.receive(fake.sEnd(1)),
        (h) => h.receive(fake.readySaved(first: 0, saved: [1])),
      ]) {
        r.act(step);
        await t.pump();
        expectNeither();
      }
      expect(r.h.board.strokes, hasLength(1));
      expect(announced(t), [
        'Connecting…',
        'Connected',
        'Reconnecting…',
        'Connected',
      ]);
    });
  });
}
