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

/// Opens join attempt [conn] (0, 1, 2 … since page load) of this tab,
/// telling the server the [seen] start answers received so far (004 plan
/// D1, D8) and the [wake] of the tab's last full connection, 0 if none (006
/// FR-31).
typedef Connect =
    StreamChannel<dynamic> Function(int conn, int seen, int wake);

/// What a tab shows besides its status (006 plan: Interface). [unsaved]: the
/// not-saved notice, as the server last told it (FR-19, FR-26); [cantLoad]:
/// the can't-load message (FR-21).
typedef Notices = ({bool unsaved, bool cantLoad});

/// Thin I/O around the room connection (plan: RoomClient; 004 plan D8):
/// makes join attempts one at a time through [Connect], keeps trying while
/// Connecting or Reconnecting at the pace of the retry run (004 FR-2, FR-5),
/// and stops only at the room-full message or the updated message (005
/// FR-33, FR-36; plan D16).
class RoomClient {
  /// [nowMs]: a monotonic millisecond clock; [version]: the tab's version,
  /// which [Connect] states in every join (005 plan D7).
  RoomClient(this._connect, this._nowMs, this._version) {
    _attempt();
  }

  final Connect _connect;
  final int Function() _nowMs;
  final String _version;
  final _state = ValueNotifier<RoomState>(connecting);

  /// The current attempt's socket (null between attempts and after the
  /// room-full message), its number and start, and whether a first admission
  /// happened (004 FR-11).
  StreamChannel<dynamic>? _channel;
  StreamSubscription<dynamic>? _sub;
  var _conn = 0;
  var _attemptStartMs = 0;
  var _admitted = false;

  /// The retry run's start and when the tab last showed Connected (004
  /// Definitions: retry run).
  int? _runStartMs;
  var _connectedSinceMs = 0;
  Timer? _attemptTimer, _watchdog, _wake;
  ThrottleState<Message> _throttle = (lastSentMs: null, pending: null);

  ValueListenable<RoomState> get state => _state;

  /// The not-saved notice and the can't-load message (006 FR-19, FR-21).
  ValueListenable<Notices> get notices => _notices;
  final _notices = ValueNotifier<Notices>((unsaved: false, cantLoad: false));

  /// Own changes unsent, while Connected or Reconnecting: queued, held, or in
  /// flight at the loss and not known applied; those in flight on the current
  /// connection don't count (004 FR-20, Q29, Q31; 006 FR-34). While updated:
  /// the own strokes a new room life would get (005 FR-33, Definitions: unsent
  /// changes of a tab showing the updated message). For the leave-page
  /// confirmation.
  bool get hasUnsent => _state.value.status == Status.updated
      ? unsentWhole(_board.value, _outbox).isNotEmpty
      : _outboxHasUnsent(_outbox);

  /// The strokes and the selection (spec 002 plan D9).
  ValueListenable<Board> get board => _board;
  final _board = ValueNotifier<Board>(emptyBoard);
  StrokeOutbox _outbox = emptyOutbox;
  Timer? _strokeWake;

  /// The tab's room life and the `wake` its room named, on its last full
  /// connection (006 Definitions; 0: none), and those a readmission's
  /// `welcome` names, the tab's only from its `ready`; the room's board built
  /// aside from a readmission's `welcome` to its `ready` (null when no
  /// download is in progress; 004 D3, D7).
  int? _life, _newLife;
  int _lastWake = 0, _newWake = 0;
  Board? _incoming;

  /// The tab showed the not-saved notice when it noticed the loss of its last
  /// full connection (006 Definitions: notice at the loss).
  var _noticeAtLoss = false;

  /// A primary press / move / release at a board position; null when the
  /// pointer is not over the board. Draws or erases by the tool while
  /// Connected or Reconnecting; ignored otherwise (FR-1 to FR-3, FR-5; 003
  /// FR-7 to FR-9, FR-11; 004 FR-7, FR-9).
  void strokeDown(Offset pos) => _draw((b, now) => pressBoard(b, pos, now));
  void strokeMove(Offset? pos) => _draw((b, now) => moveBoard(b, pos, now));
  void strokeUp(Offset? pos) => _draw((b, now) => releaseBoard(b, pos, now));

  /// Changes the selection for the next strokes; ignored unless Connected
  /// or Reconnecting (FR-9, FR-13; 004 FR-7, FR-9).
  void selectColor(int color) =>
      _select(withSelection(_board.value, color: color));
  void selectWidth(double width) =>
      _select(withSelection(_board.value, width: width));

  /// The eraser control (the Eraser), the Stroke eraser control and the
  /// eraser size controls; ignored unless Connected or Reconnecting (003
  /// FR-3, FR-4, FR-25; 004 FR-7, FR-9; 005 FR-27, FR-29, FR-33).
  void toggleEraser() => _select(selectTool(_board.value, Tool.erase));
  void toggleStrokeEraser() =>
      _select(selectTool(_board.value, Tool.strokeErase));
  void selectEraserSize(double hit) =>
      _select(withEraser(_board.value, hit: hit));

  /// Admitted at least once and not stopped: Connected or Reconnecting
  /// (never updated, 005 FR-33).
  bool get _working =>
      _state.value.status == Status.connected ||
      _state.value.status == Status.reconnecting;

  void _select(Board b) {
    if (_working) _board.value = b;
  }

  void _draw(BoardStep Function(Board, int) f) {
    if (!_working) return;
    final before = _board.value;
    final step = f(before, _nowMs());
    _board.value = step.board;
    // The stroke these sends belong to: the one in progress before the step
    // (its points and end), or the one the step started (004 D6).
    final local = before.drawing ?? step.board.drawing;
    _outbox = queueRemovals(
      queueStroke(_outbox, step.send, local),
      step.removed,
      step.cut,
    );
    _pump();
  }

  /// Sends what the outbox allows now and wakes when it allows more (FR-15,
  /// FR-16); only while Connected and not downloading a readmission's board
  /// (004 FR-12). An own start unanswered for 5 s with its removal held ends
  /// the connection, a loss (003 FR-32; 004 FR-1, FR-23).
  void _pump() {
    if (_state.value.status != Status.connected || _incoming != null) return;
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
  /// (FR-8, FR-19); ignored unless Connected, so nothing is queued while
  /// Reconnecting (004 FR-10).
  void pointer(Offset? pos) => _step(
    pos == null
        ? Message(type: MessageType.HIDE)
        : Message(type: MessageType.CURSOR, x: pos.dx, y: pos.dy),
  );

  /// Starts the next join attempt, with [attemptTimeoutMs] to be admitted
  /// (004 Definitions: join attempt).
  void _attempt() {
    _attemptStartMs = _nowMs();
    final ch = _channel = _connect(_conn++, _outbox.seen, _lastWake);
    _sub = ch.stream.listen(
      _onMessage,
      onError: (Object _) => _ended(),
      onDone: _ended,
    );
    _attemptTimer = Timer(
      const Duration(milliseconds: attemptTimeoutMs),
      _fail,
    );
  }

  /// The socket ended: before admission the attempt failed; after it the
  /// connection is lost (004 FR-1, FR-5).
  void _ended() =>
      _state.value.status == Status.connected ? _lost() : _fail();

  void _onMessage(dynamic raw) {
    final m = _parse(raw);
    if (m == null) return;
    final was = _state.value.status;
    if ((was == Status.connecting || was == Status.reconnecting) &&
        (m.type == MessageType.OUTDATED ||
            (m.type == MessageType.WELCOME && !admits(m, _version)))) {
      // Refused for the tab's version, or admitted without it stated: left
      // before anything is sent or applied (005 FR-33, FR-36). Only the
      // current attempt's messages arrive here (004 Q33).
      return _stop();
    }
    if (was == Status.connected) {
      _restartWatchdog();
      if (m.type == MessageType.PING) _send(Message(type: MessageType.PONG));
    }
    _state.value = applyServerMessage(_state.value, m);
    if (was == Status.connected) {
      if (m.type == MessageType.SAVING) {
        _show(unsaved: m.unsaved ?? false); // 006 FR-19, also downloading
        return;
      }
      if (m.type == MessageType.ACCEPTED || m.type == MessageType.REFUSED) {
        // The answer for the oldest start awaiting one, live or replayed
        // after a readmission's welcome (003 FR-13; 004 FR-13, FR-16, D6).
        final number = m.type == MessageType.ACCEPTED ? m.stroke : null;
        final r = takeAnswer(_outbox, number);
        _outbox = r.outbox;
        if (r.local != null) {
          _board.value = answerStroke(_board.value, r.local!, number);
          _pump();
        }
      } else if (_incoming == null) {
        // Live, or the first admission's board (FR-17, FR-19); a `ready`
        // with no download in progress changes nothing.
        _board.value = applyStrokeMessage(_board.value, m);
      } else if (m.type == MessageType.READY) {
        _readmitted(m);
      } else {
        _incoming = applyStrokeMessage(_incoming!, m); // aside (004 D7)
      }
    } else if (_state.value.status == Status.connected) {
      _admit(m);
    } else if (_state.value.status == Status.roomFull) {
      _closeAttempt(); // no more attempts (004 FR-5, FR-6)
      _show(cantLoad: false);
    } else if (m.type == MessageType.UNREADABLE) {
      _fail(cantLoad: true); // the status stays (006 FR-20, FR-21)
    } else if (m.type == MessageType.FULL) {
      _fail(); // while Reconnecting: keep trying (004 FR-4)
    }
  }

  /// `welcome` on the current attempt. Only the first admission selects the
  /// own color, Medium and drawing (FR-8, FR-12; 003 FR-2, FR-24); a
  /// readmission keeps the board and the selection (004 FR-7, FR-11).
  void _admit(Message welcome) {
    _attemptTimer?.cancel();
    _connectedSinceMs = _nowMs();
    _restartWatchdog();
    _show(unsaved: welcome.unsaved ?? false, cantLoad: false);
    if (!_admitted) {
      _admitted = true;
      _board.value = admittedBoard(welcome.color!);
      _life = welcome.life;
      _lastWake = welcome.wake ?? 0;
    } else {
      // The room's board is built aside until `ready`; the visible board
      // stays and takes the participant's input (004 D7).
      _incoming = emptyBoard;
      _newLife = welcome.life;
      _newWake = welcome.wake ?? 0;
    }
  }

  /// A readmission's `ready`: the room's board and the visible one merged,
  /// the outbox fixed, then sending starts, still at least 50 ms after the
  /// tab's last stroke send (004 FR-8, FR-12 to FR-19, FR-23, FR-24; plan
  /// Algorithm: readmit). The room stayed alive for the tab if its life and
  /// `wake` are those of the last full connection, which this one now becomes
  /// (006 FR-23, FR-31; plan, Client: a readmission).
  void _readmitted(Message ready) {
    final r = readmit(
      _board.value,
      _incoming!,
      _outbox,
      returned: _newLife != _life
          ? const LifeEnded()
          : _newWake != _lastWake
          ? BroughtBack(first: ready.first, saved: ready.saved ?? const [])
          : const StayedAlive(),
      noticeAtLoss: _noticeAtLoss,
      cutStroke: ready.stroke,
      cutCount: ready.count,
    );
    _incoming = null;
    _life = _newLife;
    _lastWake = _newWake;
    _board.value = r.board;
    _outbox = r.outbox;
    _pump();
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

  /// The current attempt failed before admission: it is closed, so anything
  /// arriving on it later is ignored (a late admission is left at once), and
  /// the next one starts at FR-2's pace. A failed first attempt starts the
  /// retry run (004 Definitions: join attempt, retry run; FR-5; Q33).
  /// [cantLoad]: it was refused because the board can't be loaded; any other
  /// failure hides that message (006 FR-21).
  void _fail({bool cantLoad = false}) {
    final now = _nowMs();
    _closeAttempt();
    _show(cantLoad: cantLoad);
    final run = _runStartMs ??= _attemptStartMs;
    _schedule(nextAttemptAtMs(run, _attemptStartMs, now));
  }

  /// The connection is lost (watchdog, error, close, 003 FR-32): Reconnecting
  /// at once with cursors hidden; the stroke or erase in progress goes on and
  /// nothing is sent until readmitted, no cursor update included; what was
  /// in flight is kept apart until the next `ready` says what became of it
  /// (006 FR-23) and 003 FR-32's clocks stop; a board being downloaded is
  /// dropped; the next attempt in the retry run (004 FR-1, FR-2, FR-8, FR-10,
  /// FR-13, FR-23). The strokes the server may have cut
  /// are marked first, from what was in flight (005 FR-18, D5); a loss
  /// before the readmission resolved them adds to them. The not-saved notice
  /// stays, and counts as the notice at the loss only if this was a full
  /// connection, not a readmission before its `ready` (006 FR-26,
  /// Definitions).
  void _lost() {
    final now = _nowMs();
    _closeAttempt();
    if (_incoming == null) _noticeAtLoss = _notices.value.unsaved;
    final b = _board.value;
    final unsure = unsureStrokes(b, _outbox);
    if (!b.unsure.containsAll(unsure)) {
      _board.value = withUnsure(b, {...b.unsure, ...unsure});
    }
    _outbox = lostConnection(_outbox);
    _incoming = null;
    // The pending cursor update is dropped (004 FR-10), so a wake left over
    // does nothing; the 50 ms since the last cursor send carry over to the
    // next connection (001 FR-8).
    _throttle = (lastSentMs: _throttle.lastSentMs, pending: null);
    _state.value = applyConnectionLost(_state.value);
    final run = _runStartMs = runAfterLoss(_runStartMs, _connectedSinceMs, now);
    _schedule(nextAttemptAtMs(run, _attemptStartMs, now));
  }

  /// Stops for good, showing the updated message: the attempt closed, the
  /// stroke and cursor wakes cancelled, no further attempt (one attempt at a
  /// time: none is scheduled while one is current); the board stays as it
  /// is (005 FR-33, FR-36; plan D16), and neither notice shows (006 FR-21,
  /// FR-26).
  void _stop() {
    _closeAttempt();
    _strokeWake?.cancel();
    _wake?.cancel();
    _state.value = (status: Status.updated, cursors: const {});
    _show(unsaved: false, cantLoad: false);
  }

  /// Sets what is given of [notices].
  void _show({bool? unsaved, bool? cantLoad}) => _notices.value = (
    unsaved: unsaved ?? _notices.value.unsaved,
    cantLoad: cantLoad ?? _notices.value.cantLoad,
  );

  void _schedule(int atMs) {
    final wait = atMs - _nowMs();
    if (wait <= 0) return _attempt();
    Timer(Duration(milliseconds: wait), _attempt);
  }

  void _closeAttempt() {
    _attemptTimer?.cancel();
    _watchdog?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    _channel = null;
  }

  /// As [encodeClientMessage], which the outbox also uses to keep an erase
  /// message within 1024 bytes (005 FR-13).
  void _send(Message m) => _channel!.sink.add(encodeClientMessage(m));
}

/// [hasUnsent] of the outbox (the getter's name hides it in the class).
bool _outboxHasUnsent(StrokeOutbox o) => hasUnsent(o);

/// Null for anything that isn't a known message (binary, bad JSON, unknown
/// type, wrong field types): such messages are ignored.
Message? _parse(dynamic raw) {
  try {
    return Message.fromJson(jsonDecode(raw as String));
  } catch (_) {
    return null;
  }
}
