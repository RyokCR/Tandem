import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/board_screen.dart';
import 'package:tandem/colors.dart';
import 'package:tandem/room_state.dart';

RoomState state(Status status, [Map<int, Offset> cursors = const {}]) =>
    (status: status, cursors: cursors);

const newBoard = 'Start a new board';
final board = find.byKey(const Key('board'));

/// A BoardScreen driven by [room]; records what it reports.
class Harness {
  Harness([RoomState initial = connecting]) : room = ValueNotifier(initial);

  final ValueNotifier<RoomState> room;
  final reported = <Offset?>[];
  var newBoards = 0;

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        home: BoardScreen(
          state: room,
          onPointer: reported.add,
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
}
