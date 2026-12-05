import 'protocol.g.dart';

/// [queue]: the tab's stroke messages not yet sent, oldest first;
/// [lastSentMs]: when the last stroke send went out.
typedef StrokeOutbox = ({List<Message> queue, int? lastSentMs});

/// [send]: send this now, if not null; [wakeAtMs]: call [nextStrokeSend]
/// again at this time, if not null.
typedef OutboxStep = ({StrokeOutbox outbox, Message? send, int? wakeAtMs});

const StrokeOutbox emptyOutbox = (queue: [], lastSentMs: null);
const strokeSpacingMs = 50; // FR-15: at most 20 sends per second
const maxPointsPerSend = 10; // FR-15

/// The next stroke send (plan: Algorithm, outbox; FR-15, FR-16): nothing if
/// the queue is empty; a wake at `lastSentMs + 50` if that hasn't come;
/// else the head `start`/`end` alone, or the leading `points` messages merged
/// into one of at most 10 points (each queued `points` carries one point, as
/// `StrokeStep` gives them). [nowMs] is a monotonic millisecond clock.
OutboxStep nextStrokeSend(StrokeOutbox o, int nowMs) {
  final q = o.queue;
  final last = o.lastSentMs;
  if (q.isEmpty) return (outbox: o, send: null, wakeAtMs: null);
  if (last != null && nowMs - last < strokeSpacingMs) {
    return (outbox: o, send: null, wakeAtMs: last + strokeSpacingMs);
  }
  var taken = 1;
  var send = q.first;
  if (send.type == MessageType.POINTS) {
    final points = [...send.points!];
    while (taken < q.length &&
        q[taken].type == MessageType.POINTS &&
        points.length + q[taken].points!.length <= 2 * maxPointsPerSend) {
      points.addAll(q[taken++].points!);
    }
    send = Message(type: MessageType.POINTS, points: points);
  }
  final rest = q.sublist(taken);
  return (
    outbox: (queue: rest, lastSentMs: nowMs),
    send: send,
    wakeAtMs: rest.isEmpty ? null : nowMs + strokeSpacingMs,
  );
}
