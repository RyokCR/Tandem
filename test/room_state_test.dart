import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/protocol.g.dart';
import 'package:tandem/room_state.dart';

RoomState state(Status status, [Map<int, Offset> cursors = const {}]) =>
    (status: status, cursors: cursors);

final welcome = Message(type: MessageType.WELCOME, color: 2);
final full = Message(type: MessageType.FULL);
final ping = Message(type: MessageType.PING);
final pong = Message(type: MessageType.PONG);
Message cursor(int c, double x, double y) =>
    Message(type: MessageType.CURSOR, color: c, x: x, y: y);
Message hide(int c) => Message(type: MessageType.HIDE, color: c);

void expectState(RoomState actual, Status status, Map<int, Offset> cursors) {
  expect(actual.status, status);
  expect(actual.cursors, cursors);
}

void main() {
  final allMessages = [
    welcome,
    full,
    ping,
    pong,
    cursor(1, 10, 20),
    hide(1),
  ];

  group('applyServerMessage', () {
    test('connecting + welcome -> connected, no cursors (FR-6)', () {
      expectState(
        applyServerMessage(state(Status.connecting), welcome),
        Status.connected,
        {},
      );
    });

    test('connecting + full -> roomFull (FR-4)', () {
      expectState(
        applyServerMessage(state(Status.connecting), full),
        Status.roomFull,
        {},
      );
    });

    test('connecting ignores cursor, hide, ping, pong', () {
      for (final m in [cursor(1, 10, 20), hide(1), ping, pong]) {
        expectState(
          applyServerMessage(state(Status.connecting), m),
          Status.connecting,
          {},
        );
      }
    });

    test('connected + cursor sets that color\'s position (FR-9)', () {
      var s = applyServerMessage(state(Status.connected), cursor(3, 10, 20));
      expectState(s, Status.connected, {3: const Offset(10, 20)});
      s = applyServerMessage(s, cursor(5, 0, 100000));
      s = applyServerMessage(s, cursor(3, 1.5, 2.5));
      expectState(s, Status.connected, {
        3: const Offset(1.5, 2.5),
        5: const Offset(0, 100000),
      });
    });

    test('connected + hide removes that cursor, idempotent (FR-12, FR-14, '
        'FR-15)', () {
      final s0 = state(Status.connected, {
        3: const Offset(1, 2),
        5: const Offset(3, 4),
      });
      final s1 = applyServerMessage(s0, hide(3));
      expectState(s1, Status.connected, {5: const Offset(3, 4)});
      expectState(applyServerMessage(s1, hide(3)), Status.connected, {
        5: const Offset(3, 4),
      });
      expectState(applyServerMessage(s1, hide(7)), Status.connected, {
        5: const Offset(3, 4),
      });
    });

    test('does not mutate the input state', () {
      final cursors = {3: const Offset(1, 2)};
      final s0 = state(Status.connected, cursors);
      applyServerMessage(s0, cursor(4, 5, 6));
      applyServerMessage(s0, hide(3));
      expect(cursors, {3: const Offset(1, 2)});
    });

    test('connected ignores welcome, full, ping, pong; cursors stay where '
        'they are (no fading)', () {
      final s0 = state(Status.connected, {3: const Offset(1, 2)});
      for (final m in [welcome, full, ping, pong]) {
        expectState(applyServerMessage(s0, m), Status.connected, {
          3: const Offset(1, 2),
        });
      }
    });

    test('cursor or hide without color/position is ignored', () {
      final s0 = state(Status.connected, {3: const Offset(1, 2)});
      for (final m in [
        Message(type: MessageType.CURSOR, x: 1, y: 2),
        Message(type: MessageType.CURSOR, color: 4, y: 2),
        Message(type: MessageType.CURSOR, color: 4, x: 1),
        Message(type: MessageType.HIDE),
      ]) {
        expectState(applyServerMessage(s0, m), Status.connected, {
          3: const Offset(1, 2),
        });
      }
    });

    test('roomFull, invalidLink and disconnected never change (FR-20)', () {
      for (final status in [
        Status.roomFull,
        Status.invalidLink,
        Status.disconnected,
      ]) {
        for (final m in allMessages) {
          expectState(applyServerMessage(state(status), m), status, {});
        }
      }
    });
  });

  group('applyConnectionLost', () {
    test('connecting -> disconnected (FR-7)', () {
      expectState(
        applyConnectionLost(state(Status.connecting)),
        Status.disconnected,
        {},
      );
    });

    test('connected -> disconnected and all cursors hidden (FR-21)', () {
      expectState(
        applyConnectionLost(
          state(Status.connected, {3: const Offset(1, 2), 4: Offset.zero}),
        ),
        Status.disconnected,
        {},
      );
    });

    test('roomFull is never followed by disconnected; invalidLink and '
        'disconnected stay (FR-20)', () {
      for (final status in [
        Status.roomFull,
        Status.invalidLink,
        Status.disconnected,
      ]) {
        expectState(applyConnectionLost(state(status)), status, {});
      }
    });
  });

  test('initial state of a joining tab is connecting with no cursors (FR-5, '
      'FR-20)', () {
    expectState(connecting, Status.connecting, {});
  });

  group('statusText (exact texts, FR-20)', () {
    const texts = {
      Status.connecting: 'Connecting…',
      Status.connected: 'Connected',
      Status.disconnected: 'Disconnected. Reload the page to try again.',
      Status.invalidLink: 'This board link is not valid.',
      Status.roomFull:
          'This board is full. Reload the page later to try again, or start '
          'a new board.',
    };
    test('every status has its text', () {
      expect(texts.keys.toSet(), Status.values.toSet());
      for (final MapEntry(:key, :value) in texts.entries) {
        expect(statusText(key), value, reason: key.name);
      }
    });
  });
}
