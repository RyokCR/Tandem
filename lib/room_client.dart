import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:stream_channel/stream_channel.dart';

import 'protocol.g.dart';
import 'room_state.dart';
import 'stroke_outbox.dart';
import 'strokes.dart';
import 'throttle.dart';

/// No message from the server for this long = connection lost (FR-21, D5:
/// the server pings every 10 s).
const watchdogTimeout = Duration(seconds: 25);

/// Thin I/O around the room connection (plan: RoomClient). Never retries:
/// once the status ends, the channel is closed for good (FR-7).
class RoomClient {
  /// [connectDeadline]: what is left of the 10 s to join (FR-7); at most zero
  /// means Reconnecting at once (spec 004 T3 interim, see [_lost]). [nowMs]: a monotonic millisecond clock.
  RoomClient(this._channel, Duration connectDeadline, this._nowMs) {
    if (connectDeadline <= Duration.zero) {
      _lost();
      return;
    }
    _deadline = Timer(connectDeadline, () {
      if (_state.value.status == Status.connecting) _lost();
    });
    _sub = _channel.stream.listen(
      _onMessage,
      onError: (Object _) => _lost(),
      onDone: _lost,
    );
    _restartWatchdog();
  }

  final StreamChannel<dynamic> _channel;
  final int Function() _nowMs;
  final _state = ValueNotifier<RoomState>(connecting);
  StreamSubscription<dynamic>? _sub;
  Timer? _deadline, _watchdog, _wake;
  ThrottleState<Message> _throttle = (lastSentMs: null, pending: null);

  ValueListenable<RoomState> get state => _state;

  /// The strokes and the selection (spec 002 plan D9).
  ValueListenable<Board> get board => _board;
  final _board = ValueNotifier<Board>(emptyBoard);
  StrokeOutbox _outbox = emptyOutbox;
  Timer? _strokeWake;

  /// A primary press / move / release at a board position; null when the
  /// pointer is not over the board. Draws or erases by the tool; ignored
  /// unless Connected (FR-1 to FR-3, FR-5; 003 FR-7 to FR-9, FR-11).
  void strokeDown(Offset pos) => _draw((b, now) => pressBoard(b, pos, now));
  void strokeMove(Offset? pos) => _draw((b, now) => moveBoard(b, pos, now));
  void strokeUp(Offset? pos) => _draw((b, now) => releaseBoard(b, pos, now));

  /// Changes the selection for the next strokes; ignored unless Connected
  /// (FR-9, FR-13).
  void selectColor(int color) =>
      _select(withSelection(_board.value, color: color));
  void selectWidth(double width) =>
      _select(withSelection(_board.value, width: width));

  /// The eraser control and the eraser size controls; ignored unless
  /// Connected (003 FR-3, FR-4, FR-25).
  void toggleEraser() =>
      _select(withEraser(_board.value, erasing: !_board.value.erasing));
  void selectEraserSize(double hit) =>
      _select(withEraser(_board.value, hit: hit));

  void _select(Board b) {
    if (_state.value.status == Status.connected) _board.value = b;
  }

  void _draw(BoardStep Function(Board, int) f) {
    if (_state.value.status != Status.connected) return;
    final before = _board.value;
    final step = f(before, _nowMs());
    _board.value = step.board;
    // The stroke these sends belong to: the one in progress before the step
    // (its points and end), or the one the step started (004 D6).
    final local = before.drawing ?? step.board.drawing;
    _outbox = queueRemovals(
      queueStroke(_outbox, step.send, local),
      step.removed,
    );
    _pump();
  }

  /// Sends what the outbox allows now and wakes when it allows more (FR-15,
  /// FR-16); an own start unanswered for 5 s with its removal held ends the
  /// connection (003 FR-32).
  void _pump() {
    final now = _nowMs();
    final r = nextStrokeSend(_outbox, now);
    if (r.expired) return _lost();
    _outbox = r.outbox;
    if (r.send != null) _send(r.send!);
    _strokeWake?.cancel();
    final wakeAt = r.wakeAtMs;
    _strokeWake = wakeAt == null
        ? null
        : Timer(Duration(milliseconds: wakeAt - now), _pump);
  }

  /// The pointer's board position, or null when it left the board. Throttled
  /// (FR-8, FR-19); ignored unless Connected.
  void pointer(Offset? pos) => _step(
    pos == null
        ? Message(type: MessageType.HIDE)
        : Message(type: MessageType.CURSOR, x: pos.dx, y: pos.dy),
  );

  void _onMessage(dynamic raw) {
    final m = _parse(raw);
    if (m == null) return;
    _restartWatchdog();
    if (m.type == MessageType.PING && _state.value.status == Status.connected) {
      _send(Message(type: MessageType.PONG));
    }
    final was = _state.value.status;
    _state.value = applyServerMessage(_state.value, m);
    if (was == Status.connected) {
      if (m.type == MessageType.ACCEPTED || m.type == MessageType.REFUSED) {
        // The answer for the oldest start awaiting one (003 FR-13; 004 D6).
        final number = m.type == MessageType.ACCEPTED ? m.stroke : null;
        final r = takeAnswer(_outbox, number);
        _outbox = r.outbox;
        if (r.local != null) {
          _board.value = answerStroke(_board.value, r.local!, number);
          _pump();
        }
      } else {
        _board.value = applyStrokeMessage(_board.value, m); // FR-17
      }
    } else if (_state.value.status == Status.connected) {
      _board.value = admittedBoard(m.color!); // FR-8, FR-12
    }
    if (_state.value.status == Status.roomFull) _shutdown();
  }

  void _step(Message? event) {
    if (_state.value.status != Status.connected) return;
    final now = _nowMs();
    final r = throttle(_throttle, event, now);
    _throttle = r.state;
    if (r.sendNow != null) _send(r.sendNow!);
    _wake?.cancel();
    final wakeAt = r.wakeAtMs;
    _wake = wakeAt == null
        ? null
        : Timer(Duration(milliseconds: wakeAt - now), () => _step(null));
  }

  void _restartWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer(watchdogTimeout, _lost);
  }

  /// Until spec 004 T6 adds retrying, the old Disconnected path shows
  /// Reconnecting, from Connecting too, and the channel stays closed.
  void _lost() {
    _state.value = _state.value.status == Status.connecting
        ? (status: Status.reconnecting, cursors: const {})
        : applyConnectionLost(_state.value);
    _shutdown();
  }

  /// Also ends the own stroke or erase and drops unsent stroke and erase
  /// messages (FR-3, FR-6; 003 FR-9, FR-22).
  void _shutdown() {
    _board.value = endErase(endOwnStroke(_board.value));
    _outbox = emptyOutbox;
    _strokeWake?.cancel();
    _deadline?.cancel();
    _watchdog?.cancel();
    _wake?.cancel();
    _sub?.cancel();
    _channel.sink.close();
  }

  /// The server rejects any key it doesn't expect, so absent fields (written
  /// as null by the generated code, or as `[]` for `points`) are dropped. No
  /// valid client message carries an empty list.
  void _send(Message m) => _channel.sink.add(
    jsonEncode(
      m.toJson()..removeWhere((_, v) => v == null || (v is List && v.isEmpty)),
    ),
  );
}

/// Null for anything that isn't a known message (binary, bad JSON, unknown
/// type, wrong field types): such messages are ignored.
Message? _parse(dynamic raw) {
  try {
    return Message.fromJson(jsonDecode(raw as String));
  } catch (_) {
    return null;
  }
}
