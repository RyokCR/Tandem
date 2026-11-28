/// Minimum spacing between two sends from a tab (FR-8: at most 20 per second).
const throttleSpacingMs = 50;

/// [lastSentMs]: when the last send went out; [pending]: the latest event not
/// yet sent.
typedef ThrottleState<T> = ({int? lastSentMs, T? pending});

/// [sendNow]: send this now, if not null; [wakeAtMs]: call [throttle] again
/// with no event at this time, if not null.
typedef ThrottleStep<T> = ({ThrottleState<T> state, T? sendNow, int? wakeAtMs});

/// Leading send plus one trailing send at `lastSentMs + 50` (D7, FR-8, FR-19).
/// A new [event] replaces the pending one; call with `event: null` on wake.
/// [nowMs] is a monotonic millisecond clock.
ThrottleStep<T> throttle<T>(ThrottleState<T> state, T? event, int nowMs) {
  final pending = event ?? state.pending;
  final last = state.lastSentMs;
  if (pending == null) return (state: state, sendNow: null, wakeAtMs: null);
  if (last == null || nowMs - last >= throttleSpacingMs) {
    return (
      state: (lastSentMs: nowMs, pending: null),
      sendNow: pending,
      wakeAtMs: null,
    );
  }
  return (
    state: (lastSentMs: last, pending: pending),
    sendNow: null,
    wakeAtMs: last + throttleSpacingMs,
  );
}
