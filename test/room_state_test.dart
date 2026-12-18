import 'package:flutter_test/flutter_test.dart';
import 'package:tandem/protocol.g.dart';
import 'package:tandem/room_state.dart';

RoomState state(Status status, [Map<int, Offset> cursors = const {}]) =>
    (status: status, cursors: cursors);

final welcome = Message(type: MessageType.WELCOME, color: 2);
final welcomeV = Message(type: MessageType.WELCOME, color: 2, version: 'v1');
final outdated = Message(type: MessageType.OUTDATED, version: 'v2');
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
    welcomeV,
    outdated,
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

    test('connecting + full -> roomFull (FR-4; 004 FR-5)', () {
      expectState(
        applyServerMessage(state(Status.connecting), full),
        Status.roomFull,
        {},
      );
    });

    test('reconnecting + welcome -> connected, no cursors (004 FR-3, '
        'FR-6)', () {
      expectState(
        applyServerMessage(state(Status.reconnecting), welcome),
        Status.connected,
        {},
      );
    });

    test('reconnecting + full stays reconnecting, never roomFull (004 '
        'FR-4)', () {
      expectState(
        applyServerMessage(state(Status.reconnecting), full),
        Status.reconnecting,
        {},
      );
    });

    test('connecting and reconnecting ignore cursor, hide, ping, pong', () {
      for (final status in [Status.connecting, Status.reconnecting]) {
        for (final m in [cursor(1, 10, 20), hide(1), ping, pong]) {
          expectState(applyServerMessage(state(status), m), status, {});
        }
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

    test('roomFull, invalidLink and updated never change (FR-20; 005 '
        'FR-33)', () {
      for (final status in [
        Status.roomFull,
        Status.invalidLink,
        Status.updated,
      ]) {
        for (final m in allMessages) {
          expectState(applyServerMessage(state(status), m), status, {});
        }
      }
    });
  });

  group('applyConnectionLost', () {
    test('connected -> reconnecting and all cursors hidden (004 FR-1, '
        'FR-6)', () {
      expectState(
        applyConnectionLost(
          state(Status.connected, {3: const Offset(1, 2), 4: Offset.zero}),
        ),
        Status.reconnecting,
        {},
      );
    });

    test('connecting, reconnecting, roomFull and invalidLink stay (004 '
        'FR-5, FR-6)', () {
      for (final status in [
        Status.connecting,
        Status.reconnecting,
        Status.roomFull,
        Status.invalidLink,
        Status.updated,
      ]) {
        expectState(applyConnectionLost(state(status)), status, {});
      }
    });
  });

  test('every allowed status transition and no other (004 FR-6)', () {
    final seen = <(Status, Status)>{};
    for (final from in Status.values) {
      for (final m in allMessages) {
        final to = applyServerMessage(state(from), m).status;
        if (to != from) seen.add((from, to));
      }
      final to = applyConnectionLost(state(from)).status;
      if (to != from) seen.add((from, to));
    }
    expect(seen, {
      (Status.connecting, Status.connected),
      (Status.connecting, Status.roomFull),
      (Status.connected, Status.reconnecting),
      (Status.reconnecting, Status.connected),
    });
  });

  test('initial state of a joining tab is connecting with no cursors (FR-5, '
      'FR-20)', () {
    expectState(connecting, Status.connecting, {});
  });

  group('statusText (exact texts, FR-20; 004 Definitions)', () {
    const texts = {
      Status.connecting: 'Connecting…',
      Status.connected: 'Connected',
      Status.reconnecting: 'Reconnecting…',
      Status.invalidLink: 'This board link is not valid.',
      Status.roomFull:
          'This board is full. Reload the page later to try again, or start '
          'a new board.',
      Status.updated:
          'Tandem has been updated. Reload the page to keep working.',
    };
    test('every status has its text; there is no disconnected status', () {
      expect(texts.keys.toSet(), Status.values.toSet());
      expect(Status.values.map((s) => s.name), isNot(contains('disconnected')));
      for (final MapEntry(:key, :value) in texts.entries) {
        expect(statusText(key), value, reason: key.name);
      }
    });
  });

  group('admits (005 FR-36)', () {
    test('only a welcome stating the tab\'s own version', () {
      expect(admits(welcomeV, 'v1'), isTrue);
      expect(admits(welcomeV, 'v2'), isFalse);
      expect(admits(welcome, 'v1'), isFalse); // no version (spec 004)
      expect(
        admits(Message(type: MessageType.WELCOME, version: ''), 'v1'),
        isFalse,
      );
      expect(admits(welcomeV, 'V1'), isFalse);
    });
  });

  group('retry pacing (004 FR-2, FR-5)', () {
    test('constants', () {
      expect(attemptTimeoutMs, 10000);
      expect(fastPhaseMs, 300000);
      expect(fastGapMs, 1000);
      expect(slowGapMs, 60000);
    });

    group('nextAttemptAtMs, fast phase', () {
      test('a failure at once -> 1 s after the previous start', () {
        expect(nextAttemptAtMs(5000, 5000, 5000), 6000);
        expect(nextAttemptAtMs(5000, 7000, 7300), 8000);
      });
      test('a failure at the 10 s timeout -> at once', () {
        expect(nextAttemptAtMs(5000, 7000, 17000), 17000);
      });
      test('after an admission long ago -> at once (Reconnecting shown)', () {
        expect(nextAttemptAtMs(5000, 7000, 250000), 250000);
      });
      test('previous start exactly 299,999 ms into the run -> 1 s gap', () {
        expect(nextAttemptAtMs(5000, 304999, 304999), 305999);
        expect(nextAttemptAtMs(5000, 304999, 314999), 314999);
      });
    });

    group('nextAttemptAtMs, slow phase', () {
      test('previous start exactly 300,000 ms into the run -> 60 s gap', () {
        expect(nextAttemptAtMs(5000, 305000, 305000), 365000);
      });
      test('a failure at the 10 s timeout -> 60 s after the previous '
          'start', () {
        expect(nextAttemptAtMs(5000, 305000, 315000), 365000);
      });
      test('after an admission long ago -> at once (Reconnecting shown)', () {
        expect(nextAttemptAtMs(5000, 305000, 2000000), 2000000);
        expect(nextAttemptAtMs(5000, 305000, 364999), 365000);
      });
    });

    group('runAfterLoss', () {
      test('no run -> a new run starting now', () {
        expect(runAfterLoss(null, 1000, 2000), 2000);
      });
      test('Connected 299,999 ms -> the same run', () {
        expect(runAfterLoss(100, 1000, 300999), 100);
      });
      test('Connected 300,000 ms -> a new run starting now', () {
        expect(runAfterLoss(100, 1000, 301000), 301000);
      });
    });
  });
}
