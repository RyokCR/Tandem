// Spec 004's join handling against this server's refusal (005 FR-32, plan
// D10): the RoomClient of 330d559, copied verbatim into test/spec004/ (its
// hashes are checked by server/test/repo.test.ts), driven by a fake
// `connect` whose attempts end as web_socket_channel reports a refused
// upgrade to a page: an error, then done, before any message. This server
// answers every spec 004 join (no `v`) with HTTP 400 at its entry, before it
// looks at the room (room.test.ts), so the tab sees the same whether the
// room is full or not.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_channel/stream_channel.dart';

import 'spec004/room_client.dart' as v004;
import 'spec004/room_state.dart' as v004;

class _Tab {
  _Tab(this.async, {this.refuse = true}) {
    client = v004.RoomClient(_connect, () => async.elapsed.inMilliseconds);
    async.flushMicrotasks();
  }

  final FakeAsync async;

  /// While true, every new attempt is refused at the upgrade.
  bool refuse;
  final starts = <int>[];
  final sent = <Object?>[];
  final controllers = <StreamChannelController<dynamic>>[];
  late final v004.RoomClient client;

  StreamChannel<dynamic> _connect(int conn, int seen) {
    starts.add(async.elapsed.inMilliseconds);
    final c = StreamChannelController<dynamic>();
    controllers.add(c);
    c.foreign.stream.listen(sent.add);
    if (refuse) {
      c.foreign.sink
        ..addError('WebSocketChannelException: HTTP 400')
        ..close();
    }
    return c.local;
  }

  v004.Status get status => client.state.value.status;

  /// Every status the tab shows from now on.
  List<v004.Status> watch() {
    final seen = <v004.Status>[];
    client.state.addListener(() => seen.add(status));
    return seen;
  }

  void elapseMs(int ms) => async.elapse(Duration(milliseconds: ms));
}

/// Attempt starts of a retry run starting at [fromMs] with every attempt
/// failing at once, up to [toMs]: 1 s apart for the first 5 minutes, then
/// 60 s (spec 004 FR-2).
List<int> pace(int fromMs, int toMs) => [
  for (var t = fromMs; t <= fromMs + 300000 && t <= toMs; t += 1000) t,
  for (var t = fromMs + 360000; t <= toMs; t += 60000) t,
];

void main() {
  test('never admitted: every attempt refused as the 400 appears to a page '
      '-> stays Connecting, retries 1 s later, still trying after 1 hour at '
      'spec 004 FR-2\'s pace, never room-full, nothing sent (005 FR-32)', () {
    fakeAsync((async) {
      final t = _Tab(async);
      final shown = t.watch();
      expect(t.status, v004.Status.connecting);
      t.elapseMs(999);
      expect(t.starts, [0]);
      t.elapseMs(1);
      expect(t.starts, [0, 1000]);
      t.elapseMs(3600000 - 1000);
      expect(t.starts, pace(0, 3600000));
      expect(shown, isEmpty);
      expect(t.status, v004.Status.connecting);
      expect(t.sent, isEmpty);
      t.elapseMs(60000);
      expect(t.starts.last, 3660000); // still trying
    });
  });

  test('admitted by spec 004\'s server, then lost at the deploy, then every '
      'attempt refused -> stays Reconnecting and retries at spec 004 FR-2\'s '
      'pace, never room-full, nothing sent on the refused attempts (005 '
      'FR-32)', () {
    fakeAsync((async) {
      final t = _Tab(async, refuse: false);
      // Spec 004's welcome: no version.
      t.controllers.last.foreign.sink.add('{"type":"welcome","color":2,'
          '"life":1}');
      async.flushMicrotasks();
      expect(t.status, v004.Status.connected);
      t.client.strokeDown(const Offset(1, 1)); // an unsent stroke
      t.client.strokeUp(null);
      t.elapseMs(10000 - 1);
      t.controllers.last.foreign.sink.add('{"type":"ping"}');
      async.flushMicrotasks();
      final sentBefore = t.sent.length;
      t.refuse = true;
      final shown = t.watch();
      // The deploy restarts the room: the server closes the socket.
      t.controllers.last.foreign.sink.close();
      async.flushMicrotasks();
      final lostAt = async.elapsed.inMilliseconds;
      expect(shown, [v004.Status.reconnecting]);
      t.elapseMs(3600000);
      expect(
        t.starts.skip(1),
        pace(lostAt, lostAt + 3600000),
      );
      expect(shown, [v004.Status.reconnecting]);
      expect(t.status, v004.Status.reconnecting);
      expect(t.sent, hasLength(sentBefore));
    });
  });
}
