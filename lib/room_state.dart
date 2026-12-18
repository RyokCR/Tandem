import 'dart:math';
import 'dart:ui';

import 'protocol.g.dart';

/// Disconnected is never shown (spec 004 FR-1, FR-6; plan D12). [updated]:
/// refused for the tab's version, or admitted without it stated; set only by
/// RoomClient, and no server message or loss moves it (005 FR-33, FR-36).
enum Status {
  connecting,
  connected,
  reconnecting,
  invalidLink,
  roomFull,
  updated,
}

/// [cursors]: other participants' live cursors, color index -> board position.
typedef RoomState = ({Status status, Map<int, Offset> cursors});

/// Initial state of a tab joining a room (FR-5, FR-20).
const RoomState connecting = (status: Status.connecting, cursors: {});

/// The exact status texts of the specs' Definitions (FR-20; 004 Q6).
String statusText(Status s) => switch (s) {
  Status.connecting => 'Connecting…',
  Status.connected => 'Connected',
  Status.reconnecting => 'Reconnecting…',
  Status.invalidLink => 'This board link is not valid.',
  Status.roomFull =>
    'This board is full. Reload the page later to try again, or start a new '
        'board.',
  Status.updated => 'Tandem has been updated. Reload the page to keep working.',
};

/// A `welcome` admits the tab only when it states the tab's own [version]
/// (005 FR-36): spec 004's states none.
bool admits(Message welcome, String version) => welcome.version == version;

/// Status changes allowed on a server message; cursors only while connected
/// (FR-9, FR-12, FR-14, FR-15). `welcome` admits from Connecting or
/// Reconnecting (004 FR-3); `full` ends only Connecting (004 FR-4, FR-5:
/// RoomClient passes only the current attempt's messages). `ping` is handled
/// by RoomClient.
RoomState applyServerMessage(RoomState s, Message m) {
  final c = m.color;
  return switch ((s.status, m.type)) {
    (Status.connecting || Status.reconnecting, MessageType.WELCOME) => (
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

/// Connected -> Reconnecting with all cursors hidden (004 FR-1, FR-6); any
/// other status stays (a failed attempt while Connecting keeps Connecting,
/// 004 FR-5).
RoomState applyConnectionLost(RoomState s) => s.status == Status.connected
    ? (status: Status.reconnecting, cursors: const {})
    : s;

/// A join attempt fails without admission after this long (004 Definitions:
/// join attempt).
const attemptTimeoutMs = 10000;

/// A retry run's fast phase (004 Definitions: retry run) and the gaps between
/// attempt starts in each phase (004 FR-2).
const fastPhaseMs = 300000;
const fastGapMs = 1000;
const slowGapMs = 60000;

/// The earliest start FR-2 allows for the next attempt of the run started at
/// [runStartMs]: the gap after [previousStartMs] by the previous attempt's
/// phase, but not before [failedAtMs] (when the previous attempt failed, or
/// when the tab started showing Reconnecting if it was admitted).
int nextAttemptAtMs(int runStartMs, int previousStartMs, int failedAtMs) {
  final gap = previousStartMs - runStartMs < fastPhaseMs
      ? fastGapMs
      : slowGapMs;
  return max(failedAtMs, previousStartMs + gap);
}

/// The retry run after a loss noticed at [nowMs]: a new one starting now if
/// there is none or the tab has been Connected since [connectedSinceMs] for
/// at least [fastPhaseMs]; else the same run (004 Definitions: retry run).
int runAfterLoss(int? runStartMs, int connectedSinceMs, int nowMs) =>
    runStartMs == null || nowMs - connectedSinceMs >= fastPhaseMs
    ? nowMs
    : runStartMs;
