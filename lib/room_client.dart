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
  /// means Disconnected at once. [nowMs]: a monotonic millisecond clock.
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
  /// pointer is not over the board. Ignored unless Connected (FR-1 to FR-3,
  /// FR-5).
  void strokeDown(Offset pos) => _draw((b, now) => pressStroke(b, pos, now));
  void strokeMove(Offset? pos) => _draw((b, now) => moveStroke(b, pos, now));
  void strokeUp(Offset? pos) => _draw((b, now) => releaseStroke(b, pos, now));

  /// Changes the selection for the next strokes; ignored unless Connected
  /// (FR-9, FR-13).
  void selectColor(int color) =>
      _select(withSelection(_board.value, color: color));
  void selectWidth(double width) =>
      _select(withSelection(_board.value, width: width));

  void _select(Board b) {
    if (_state.value.status == Status.connected) _board.value = b;
  }

  void _draw(StrokeStep Function(Board, int) f) {
    if (_state.value.status != Status.connected) return;
    final step = f(_board.value, _nowMs());
    _board.value = step.board;
    _outbox = (
      queue: [..._outbox.queue, ...step.send],
      lastSentMs: _outbox.lastSentMs,
    );
    _pump();
  }

  /// Sends what the outbox allows now and wakes when it allows more (FR-15,
  /// FR-16).
  void _pump() {
    final now = _nowMs();
    final r = nextStrokeSend(_outbox, now);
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
      _board.value = applyStrokeMessage(_board.value, m); // FR-17, FR-24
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

  void _lost() {
    _state.value = applyConnectionLost(_state.value);
    _shutdown();
  }

  /// Also ends the own stroke and drops unsent stroke messages (FR-3, FR-6).
  void _shutdown() {
    _board.value = endOwnStroke(_board.value);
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
