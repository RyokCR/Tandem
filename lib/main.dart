// Browser glue (plan: main.dart): the only file that imports package:web
// (P13). Not unit tested; checked in the browser (T7, T10).
import 'dart:js_interop';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:web/web.dart' as web;
import 'package:web_socket_channel/web_socket_channel.dart';

import 'board_screen.dart';
import 'room_client.dart';
import 'room_id.dart';
import 'room_state.dart';
import 'strokes.dart';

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
        onPointer: (_) {},
        onStrokeDown: (_) {},
        onStrokeMove: (_) {},
        onStrokeUp: (_) {},
        onSelectColor: (_) {},
        onSelectWidth: (_) {},
        onStartNewBoard: startNewBoard,
      ),
    );
    return;
  }

  final scheme = location.protocol == 'https:' ? 'wss' : 'ws';
  int nowMs() => web.window.performance.now().round();
  final client = RoomClient(
    WebSocketChannel.connect(Uri.parse('$scheme://${location.host}/ws/$id')),
    // The 10 s of FR-7 count from the navigation start.
    Duration(milliseconds: 10000 - nowMs()),
    nowMs,
  );
  BoardScreen screen(ValueChanged<Offset?> onPointer) => BoardScreen(
    state: client.state,
    board: client.board,
    onPointer: onPointer,
    onStrokeDown: client.strokeDown,
    onStrokeMove: client.strokeMove,
    onStrokeUp: client.strokeUp,
    onSelectColor: client.selectColor,
    onSelectWidth: client.selectWidth,
    onStartNewBoard: startNewBoard,
  );
  if (!Uri.base.queryParameters.containsKey('measure')) {
    _run(screen(client.pointer));
    return;
  }
  // Measurement mode (plan D15, tools/measure.mjs): console lines only;
  // nothing changes on screen or on the wire.
  _logShown(client.state);
  _run(
    screen((p) {
      if (p != null) _log('sent', '${p.dx} ${p.dy}');
      client.pointer(p);
    }),
  );
}

/// `tandem:<kind> <t> ...` with t on the machine's clock, comparable across
/// tabs (NFR-1); the tool subtracts `performance.timeOrigin` for loads (NFR-2).
void _log(String kind, String rest) {
  final p = web.window.performance;
  final t = (p.timeOrigin + p.now()).toStringAsFixed(1);
  web.console.log('tandem:$kind $t $rest'.toJS);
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
