import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:stream_channel/stream_channel.dart';

import 'protocol.g.dart';
import 'room_state.dart';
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
    _state.value = applyServerMessage(_state.value, m);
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

  void _shutdown() {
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
