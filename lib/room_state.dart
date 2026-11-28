import 'dart:ui';

import 'protocol.g.dart';

enum Status { connecting, connected, disconnected, invalidLink, roomFull }

/// [cursors]: other participants' live cursors, color index -> board position.
typedef RoomState = ({Status status, Map<int, Offset> cursors});

/// Initial state of a tab joining a room (FR-5, FR-20).
const RoomState connecting = (status: Status.connecting, cursors: {});

/// The exact status texts of the spec's Definitions (FR-20).
String statusText(Status s) => switch (s) {
  Status.connecting => 'Connecting…',
  Status.connected => 'Connected',
  Status.disconnected => 'Disconnected. Reload the page to try again.',
  Status.invalidLink => 'This board link is not valid.',
  Status.roomFull =>
    'This board is full. Reload the page later to try again, or start a new '
        'board.',
};

/// Status changes allowed by FR-20 on a server message; cursors only while
/// connected (FR-9, FR-12, FR-14, FR-15). `ping` is handled by RoomClient.
RoomState applyServerMessage(RoomState s, Message m) {
  final c = m.color;
  return switch ((s.status, m.type)) {
    (Status.connecting, MessageType.WELCOME) => (
      status: Status.connected,
      cursors: const {},
    ),
    (Status.connecting, MessageType.FULL) => (
      status: Status.roomFull,
      cursors: const {},
    ),
    (Status.connected, MessageType.CURSOR)
        when c != null && m.x != null && m.y != null =>
      (status: s.status, cursors: {...s.cursors, c: Offset(m.x!, m.y!)}),
    (Status.connected, MessageType.HIDE) when c != null => (
      status: s.status,
      cursors: {...s.cursors}..remove(c),
    ),
    _ => s,
  };
}

/// Connecting or Connected -> Disconnected with all cursors hidden (FR-7,
/// FR-21); the final statuses stay (room-full is never followed by
/// Disconnected, FR-20).
RoomState applyConnectionLost(RoomState s) =>
    s.status == Status.connecting || s.status == Status.connected
    ? (status: Status.disconnected, cursors: const {})
    : s;
