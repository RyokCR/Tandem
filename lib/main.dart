// Browser glue (plan: main.dart): the only file that imports package:web
// (P13). Not unit tested; checked in the browser (T7, T10; spec 004 T8).
import 'dart:async';
import 'dart:js_interop';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web/web.dart' as web;
import 'package:web_socket_channel/web_socket_channel.dart';

import 'board_screen.dart';
import 'room_client.dart';
import 'room_id.dart';
import 'room_state.dart';
import 'strokes.dart';

/// This build's version (spec 005 plan D7): the deploy run's
/// `<run_id>-<run_attempt>`, compiled in with
/// `--dart-define=TANDEM_VERSION=…`; "dev" for local builds.
const tandemVersion = String.fromEnvironment(
  'TANDEM_VERSION',
  defaultValue: 'dev',
);

void main() {
  // The app owns the address bar and history (D8); semantics on from the
  // start so screen readers get the status without opting in (D10).
  setUrlStrategy(null);
  WidgetsFlutterBinding.ensureInitialized().ensureSemantics();

  final location = web.window.location;
  var id = location.pathname.substring(1); // query and fragment ignored
  if (id.isEmpty) {
    id = newRoomId(Random.secure());
    web.window.history.replaceState(null, '', '/$id'); // no new entry (FR-1)
  }

  // A full page load as a new history entry (FR-29, D9).
  void startNewBoard() => location.assign('/');

  if (!isValidRoomId(id)) {
    _run(
      BoardScreen(
        state: ValueNotifier((status: Status.invalidLink, cursors: const {})),
        board: ValueNotifier(emptyBoard),
        notices: ValueNotifier((unsaved: false, cantLoad: false)),
        onPointer: (_) {},
        onStrokeDown: (_) {},
        onStrokeMove: (_) {},
        onStrokeUp: (_) {},
        onSelectColor: (_) {},
        onSelectWidth: (_) {},
        onToggleEraser: () {},
        onToggleStrokeEraser: () {},
        onSelectEraserSize: (_) {},
        onStartNewBoard: startNewBoard,
      ),
    );
    return;
  }

  final scheme = location.protocol == 'https:' ? 'wss' : 'ws';
  int nowMs() => web.window.performance.now().round();
  final measure = Uri.base.queryParameters.containsKey('measure');
  // This tab's secret key, made at page load and kept in memory only (spec
  // 004 D1, FR-22): a reload is a new tab.
  final tab = newRoomId(Random.secure());
  // One socket per join attempt (spec 004 D8), a keyed join: the attempt's
  // number and the answers received since page load (P7: the schema's join
  // query). Spec 005: v states the tab's version (plan D7). Spec 006: wake
  // says which reading of the room the tab was last in (FR-31).
  StreamChannel<dynamic> connect(int conn, int seen, int wake) {
    final channel = WebSocketChannel.connect(
      Uri.parse(
        '$scheme://${location.host}/ws/$id?tab=$tab&conn=$conn&seen=$seen'
        '&wake=$wake&v=${Uri.encodeQueryComponent(tandemVersion)}',
      ),
    );
    return measure ? _timed(channel) : channel;
  }

  final client = RoomClient(connect, nowMs, tandemVersion);
  // The browser's own leave dialog while anything is unsent (spec 004 D9,
  // FR-20); in-flight changes don't count.
  web.window.addEventListener(
    'beforeunload',
    (web.Event e) {
      if (client.hasUnsent) e.preventDefault();
    }.toJS,
  );
  BoardScreen screen(
    ValueChanged<Offset?> onPointer, {
    ValueChanged<Offset>? onStrokeDown,
    ValueChanged<Offset?>? onStrokeMove,
  }) => BoardScreen(
    state: client.state,
    board: client.board,
    notices: client.notices,
    onPointer: onPointer,
    onStrokeDown: onStrokeDown ?? client.strokeDown,
    onStrokeMove: onStrokeMove ?? client.strokeMove,
    onStrokeUp: client.strokeUp,
    onSelectColor: client.selectColor,
    onSelectWidth: client.selectWidth,
    onToggleEraser: client.toggleEraser,
    onToggleStrokeEraser: client.toggleStrokeEraser,
    onSelectEraserSize: client.selectEraserSize,
    onStartNewBoard: startNewBoard,
  );
  if (!measure) {
    _run(screen(client.pointer));
    return;
  }
  // Measurement mode (plan D15, tools/measure.mjs): console lines only;
  // nothing changes on screen or on the wire.
  _logShown(client.state);
  _logBoard(client.board);
  _run(
    screen(
      (p) {
        if (p != null) _log('sent', '${p.dx} ${p.dy}');
        client.pointer(p);
      },
      onStrokeDown: (p) =>
          _logRemoved(client.board, () => client.strokeDown(p)),
      onStrokeMove: (p) =>
          _logRemoved(client.board, () => client.strokeMove(p)),
    ),
  );
}

/// Spec 003 (plan D9): `erase` for each stroke the gesture just removed, with
/// its identity, logged in the pointer handler. Spec 005 (plan D14): `cut`
/// for each stroke it cut (it stays, with more erased parts). An own stroke
/// the server has not numbered yet has no identity and is not logged.
void _logRemoved(ValueListenable<Board> board, VoidCallback gesture) {
  final before = board.value.strokes;
  gesture();
  String key(Stroke s) => s.local != null ? 'l${s.local}' : 'n${s.number}';
  final kept = {for (final s in board.value.strokes) key(s): s};
  for (final s in before) {
    if (s.number == null) continue;
    final now = kept[key(s)];
    if (now == null) {
      _log('erase', '${s.number}');
    } else if (!_sameParts(s, now)) {
      _log('cut', '${s.number}');
    }
  }
}

bool _sameParts(Stroke a, Stroke b) =>
    listEquals(a.parts, b.parts) &&
    listEquals(a.exact ?? const [], b.exact ?? const []);

/// The machine's clock, comparable across tabs (NFR-1), in ms.
double _now() {
  final p = web.window.performance;
  return p.timeOrigin + p.now();
}

/// `tandem:<kind> <t> ...` with t = [_now]; the tool subtracts
/// `performance.timeOrigin` for loads (NFR-2).
void _log(String kind, [String rest = '']) => web.console.log(
  'tandem:$kind ${_now().toStringAsFixed(1)}${rest.isEmpty ? '' : ' $rest'}'
      .toJS,
);

/// Join diagnosis (spec 002 T10, NFR-2), for the `join` line: board messages
/// (`start`, `end`) received, the arrival of the first and the last, and the
/// time RoomClient spent handling them (parse, apply, listeners); frames
/// where the board changed and their time from the frame start to the end of
/// drawFrame (build, layout, paint with the image cache).
var _msgs = 0, _frames = 0;
double _first = 0, _last = 0, _handleMs = 0, _frameMs = 0;

/// [channel] with `ws-open` and `welcome` lines and the board message counts.
StreamChannel<dynamic> _timed(WebSocketChannel channel) {
  channel.ready.then((_) => _log('ws-open'), onError: (Object _) {});
  return channel.changeStream(
    (s) => s.transform(
      StreamTransformer.fromHandlers(
        handleData: (raw, sink) {
          final t = _now();
          if (raw is String && raw.startsWith('{"type":"welcome"')) {
            _log('welcome');
          }
          sink.add(raw); // RoomClient handles it before this returns
          if (raw is String &&
              (raw.startsWith('{"type":"start"') ||
                  raw.startsWith('{"type":"end"'))) {
            if (_msgs++ == 0) _first = t;
            _last = t;
            _handleMs += _now() - t;
          }
        },
      ),
    ),
  );
}

/// After the first frame that shows a change: each moved or new cursor
/// (`shown`) and a new status (`status`).
void _logShown(ValueListenable<RoomState> state) {
  var last = state.value;
  var scheduled = false;
  state.addListener(() {
    if (scheduled) return;
    scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      scheduled = false;
      final now = state.value;
      if (now.status != last.status) _log('status', now.status.name);
      for (final MapEntry(key: c, value: at) in now.cursors.entries) {
        if (last.cursors[c] != at) _log('shown', '${at.dx} ${at.dy}');
      }
      last = now;
    });
  });
}

/// Spec 002 (plan D11): `point` for each own point as the board records it,
/// i.e. in the pointer handler (NFR-1); after the first frame that shows a
/// change, `point-shown` for each new point of another's stroke already
/// shown in an earlier frame (so a stroke's first message, and a join's
/// 250,000 points, log none) and `board` with the strokes and points (NFR-2).
/// Spec 003 (plan D9): `erased-shown` for each identity the previous frame
/// showed and this one does not (NFR-1, NFR-4); point counts keyed by identity.
/// Spec 005 (plan D14): `cut-shown` for each identity both frames show with
/// different erased parts (NFR-1, NFR-2).
void _logBoard(ValueListenable<Board> board) {
  final own = <int, int>{}; // local id -> points logged
  var shown = <int, int>{}; // identity -> points at the last frame
  var shownStrokes = <int, Stroke>{}; // identity -> stroke at the last frame
  var scheduled = false;
  void logPoints(String kind, List<double> ps, int from) {
    for (var i = from; i < ps.length; i += 2) {
      _log(kind, '${ps[i]} ${ps[i + 1]}');
    }
  }

  board.addListener(() {
    for (final s in board.value.strokes) {
      if (s.local case final local?) {
        logPoints('point', s.points, own[local] ?? 0);
        own[local] = s.points.length;
      }
    }
    if (scheduled) return;
    scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      scheduled = false;
      final b = board.value;
      final numbered = b.strokes.where((s) => s.number != null).toList();
      final ids = {for (final s in numbered) s.number!};
      for (final id in shown.keys) {
        if (!ids.contains(id)) _log('erased-shown', '$id');
      }
      for (final s in numbered) {
        if (s.local == null && shown.containsKey(s.number)) {
          logPoints('point-shown', s.points, shown[s.number]!);
        }
      }
      for (final s in numbered) {
        final was = shownStrokes[s.number];
        if (was != null && !_sameParts(was, s)) {
          _log('cut-shown', '${s.number}');
        }
      }
      shown = {for (final s in numbered) s.number!: s.points.length};
      shownStrokes = {for (final s in numbered) s.number!: s};
      final points = b.strokes.fold(0, (n, s) => n + s.points.length ~/ 2);
      _log('board', '${strokeCount(b)} $points');
      final frameStart =
          SchedulerBinding.instance.currentSystemFrameTimeStamp.inMicroseconds /
          1000;
      _frames++;
      _frameMs += web.window.performance.now() - frameStart;
      String f(double v) => v.toStringAsFixed(1);
      _log(
        'join',
        '$_msgs ${f(_first)} ${f(_last)} ${f(_handleMs)} $_frames ${f(_frameMs)}',
      );
    });
  });
}

void _run(BoardScreen screen) => runApp(
  MaterialApp(
    title: 'Tandem',
    debugShowCheckedModeBanner: false,
    // The bundled font (plan D19); without it Flutter web downloads Roboto
    // from fonts.gstatic.com.
    theme: ThemeData(fontFamily: 'Roboto'),
    home: screen,
  ),
);
