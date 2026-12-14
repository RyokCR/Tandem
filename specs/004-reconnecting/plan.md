# Plan 004 — Reconnecting
Implements: `specs/004-reconnecting/spec.md` (approved 2026-12-09).
Status: approved (2026-12-10); corrected 2026-12-12 after validation round 1 (user decision): the 50 ms spacing between stroke sends carries over a loss and a readmission (FR-12; D6, `lostConnection`, `readmit`, Testing); corrected again 2026-12-12 after the re-validation (user decision): so does the 50 ms spacing between live cursor sends (FR-10, spec 001 FR-8; D8, RoomClient's algorithm, Testing, FR coverage); corrected a third time 2026-12-12 after the final validation (the user allowed one extra fix round, for B4): the strokes image cache reuses a cached stroke only if its picture is the same, not just its identity (FR-14 to FR-17 on screen, P3; D14, `samePicture`, Painting, Files, Testing, FR coverage, Risks)

Builds on the code and plans of specs 001 to 003 (decisions cited as 001-Dx, 002-Dx, 003-Dx). Their behaviour stays as their specs say, except where spec 004's Context changes it. No new file and no new dependency: every change is to an existing file. Toolchain unchanged (Flutter 3.44.2 pinned in CI and deploy, Node 24); the Flutter upgrade is a separate, later change.

## Needs approval
Approving this plan approves the following. Each has a suggested default; say so at approval to change any.

1. **Protocol change** (data format, P7; D1, D3 to D5):
   - The room connection's address gains three query parameters, `/ws/<roomId>?tab=<key>&conn=<n>&seen=<n>`: a secret key the tab makes at page load (same 22-character format as a room ID), the number of the join attempt (0, 1, 2, … since page load) and how many start answers the tab has received since page load. An address with no query is a join exactly as today (the 001–003 deployed checks and measurement seeders use it); a malformed or partial query gets HTTP 400.
   - For joins with a key only: `welcome` gains a field `life` (the room life's random number); the server replays, right after `welcome`, the `accepted`/`refused` answers to this tab's starts that the tab may have missed; and after the board it sends a new message type `ready` (end of the board, with optional `stroke` and new field `count`: the tab's stroke that the server ended at its last applied point, and how many points it kept).
   - Schema: type `ready`; fields `life` (integer 0–9007199254740991) and `count` (integer 1–500); the join query described in the schema's description. Regenerated `lib/protocol.g.dart` and `server/src/protocol.ts` (`npm run gen`, 001-D2), drift test unchanged.
2. **Server memory per room life** (D4): for each tab key, the outcome of its last 1000 starts and the stroke a removal of its connection last cut; kept for up to 100 tabs with no live connection (beyond that, the oldest-created such log dropped first); cleared when the room life ends. The ceiling this leaves is accepted as a known limit (Q1 answered (a) 2026-12-10).
3. **Client structure** (D6 to D8, D12): `RoomClient` takes a function that opens a room connection, instead of one channel, and makes the attempts itself; spec 001's startup deadline is removed from `main.dart`; `Status.disconnected` is removed and `Status.reconnecting` added; `Board.answered` is replaced by the outbox's list of starts awaiting an answer; a readmission builds the room's board aside and merges it at `ready`. Spec 001–003 tests that expect Disconnected, the startup deadline, or a stroke sent and then removed (spec Q26) change with it (listed in Testing).
4. **Leave-page confirmation** (D9): `main.dart` listens to the browser's `beforeunload` and asks for the browser's own dialog while anything is unsent.
5. **Measurement and deployed checks** (D10, D11): `measure.mjs` gains a "004" run after spec 003's: 5 trials in fresh rooms, cutting only tab A's room connection with playwright-core's `routeWebSocket` (already installed, version 1.65), about 6 more minutes per run; `check-deployed.mjs` gains `004 FR-x` lines with keyed raw WebSockets (about 40 requests).
6. **Deployed acceptance from the branch** (suggested default, as spec 002's Q1 (a)): "deploy" and "measure" run on `spec/004-reconnecting` from the Actions tab ("Use workflow from"); the user merges to `main` after validation. The deploy restarts every room (spec Q20).
7. **Closing MEMORY.md's open question "How changes sync"** (D13): the server keeps deciding the order of every change; no CRDT for v1.

## Protocol (P7)
`protocol/messages.schema.json` keeps one flat `Message`. `type` gains `ready`. New optional fields `life` (integer 0–9007199254740991) and `count` (integer 1–500). Its top-level description gains the join query: `tab` = 22 characters of `A-Z a-z 0-9 - _` (the room ID rule, `protocol/room-ids.json`), `conn` and `seen` = decimal integers 0–9007199254740991 with no sign, no leading zero (except `0` itself) and no other characters.

| Message | Direction | Fields | Meaning | FR |
|---|---|---|---|---|
| join `/ws/<roomId>?tab&conn&seen` | client → server (upgrade request) | `tab`, `conn`, `seen` | Join as this tab's attempt `conn`. The tab's connections with a smaller `conn` are its earlier connections: they don't count toward the 10, and are removed before the tab is admitted. `seen`: answers to this tab's starts it has received since page load. | FR-4, FR-5, FR-13, FR-22 |
| `welcome` | server → keyed joiner | `color`, `life` | Admitted; `life` names the room life (random per life). | FR-17 to FR-19 |
| `accepted` / `refused` (replayed) | server → keyed joiner, right after `welcome` | as spec 002 | The answers to this tab's starts numbered `seen` and up in this room life, in order. | FR-13, FR-16, FR-23, FR-24 |
| board (`start`, `end`) | server → joiner | as spec 002 | Unchanged (002 FR-19). | FR-15 |
| `ready` | server → keyed joiner, after the board | `stroke`?, `count`? | The board is complete. If a removal of one of this tab's connections ended its stroke in progress (002 FR-20), `stroke` is that stroke and `count` its points (the last removal that did so). | FR-12, FR-14 |

Keyless joins get exactly today's messages. Client messages are unchanged. Sizes: client messages as before (≤ 1024 bytes); `welcome` and `ready` under 100 bytes; a replay is at most 1000 small messages, in practice 0 to 2.

## Files and responsibilities
No new files.

| File | Responsibility | FR |
|---|---|---|
| `protocol/messages.schema.json`, `lib/protocol.g.dart`, `server/src/protocol.ts` | Type `ready`, fields `life`, `count`, the join query description; regenerated. | P7, FR-12, FR-14, FR-17, FR-22 |
| `server/src/logic.ts` | `parseJoin`; `TabLog`, `logAnswer`, `replayFrom`; constants `MAX_ANSWERS = 1000`, `MAX_DEPARTED_TABS = 100`. | FR-13, FR-21, FR-22 |
| `server/src/index.ts` | Entry: 400 for a malformed join. Room: participants' `tab`/`conn`; earlier connections not counted and removed before `welcome` without ending the room life; `life`; the tab logs (answers, cut); replay and `ready`. | FR-4, FR-5, FR-13, FR-14, FR-17, FR-19, FR-21, FR-22 |
| `server/test/logic.test.ts`, `server/test/room.test.ts` | New cases (Testing). | as above |
| `lib/room_state.dart` | `Status.reconnecting` ("Reconnecting…"), `disconnected` removed; transitions; retry pacing `nextAttemptAtMs`, `runAfterLoss` and constants. | FR-1, FR-2, FR-4 to FR-6, NFR-3 |
| `lib/strokes.dart` | `Board.answered` removed, `Board.unstarted` added; `Stroke.before` (FR-8's 500 across both parts); `answerStroke`; `applyStrokeMessage` no longer handles answers; `samePicture` for the image cache (D14). | FR-8, FR-14 to FR-17 |
| `lib/stroke_outbox.dart` | Items tagged with their stroke's local; `inFlight`, `awaiting`, `seen`; `takeAnswer` (replaces `answerStart`), `lostConnection`, `hasUnsent`, FR-24's drop in `queueRemovals`; `readmit`. | FR-12 to FR-20, FR-23, FR-24 |
| `lib/room_client.dart` | Attempts and retrying through a `connect` function; statuses; late admissions left; drawing, erasing and selecting while Reconnecting; replayed answers; the board built aside and `readmit` at `ready`; sends only while Connected and after `ready`; `hasUnsent`. | FR-1 to FR-24 (client side) |
| `lib/board_screen.dart` | Controls while Connected or Reconnecting; Reconnecting announced as every status; the strokes image cache remembers each stroke as drawn and redraws, by area, one whose picture changed under the same identity (D14, Painting). | FR-7, FR-9, FR-14 to FR-17, NFR-3, NFR-4 |
| `lib/main.dart` | The tab key; `connect(conn, seen)` building the join address (wrapped by `_timed` under `?measure`); startup deadline removed; `beforeunload`. | FR-20, FR-22, NFR-1, NFR-2 |
| `test/room_state_test.dart`, `test/strokes_test.dart`, `test/stroke_outbox_test.dart`, `test/room_client_test.dart`, `test/board_screen_test.dart` | New and changed cases (Testing). | see Testing |
| `tools/measure.mjs`, `tools/measure.test.mjs` | The 004 run (routed tab A, 5 trials), `trialVerdict`. | NFR-1, NFR-2 |
| `tools/check-deployed.mjs` | `004 FR-x` lines. | FR-4, FR-5, FR-13, FR-14, FR-17, FR-22 |
| `MEMORY.md`, `AGENTS.md` (T1 and last task) | Decision rows (below), current state, Status. | — |

Unchanged: `ci.yml`, `deploy.yml`, `measure.yml` (they already run the tools), `wrangler.jsonc`, `package.json`, `pubspec.yaml`, `lib/throttle.dart`, `lib/colors.dart`, `lib/room_id.dart` (`newRoomId` makes the tab key).

## Pure functions
Time is a parameter (`nowMs`, a monotonic millisecond clock, P8).

TypeScript, `server/src/logic.ts`:
- `type Join = { tab: string; conn: number; seen: number } | { tab: null }`.
- `parseJoin(search: string): Join | null` — `""` → `{tab: null}` (keyless); exactly the three keys `tab`, `conn`, `seen` once each, `tab` passing `isValidRoomId`, `conn` and `seen` as in Protocol → the keyed join; anything else (a missing or extra key, a repeated key, a bad value) → null. FR-22, P10.
- `type TabLog = { first: number; answers: (number | null)[]; cut: { stroke: number; count: number } | null }` — `answers[i]` is the answer to the tab's start number `first + i` in this room life (an identity, or null for refused).
- `logAnswer(log: TabLog, answer: number | null): TabLog` — appends; beyond `MAX_ANSWERS` drops the oldest and advances `first`. FR-13 (D4).
- `replayFrom(log: TabLog, seen: number): (number | null)[]` — the answers numbered `seen` and up that the log still holds, in order (from `max(seen, first)`). FR-13, FR-23.

Dart, `lib/room_state.dart`:
- `enum Status { connecting, connected, reconnecting, invalidLink, roomFull }`; `statusText(Status.reconnecting) == 'Reconnecting…'`. Definitions, FR-6.
- `applyServerMessage(RoomState s, Message m)` — `welcome` from Connecting or Reconnecting → Connected; `full` from Connecting → room-full (RoomClient passes only the current attempt's messages, FR-5, Q33); cursors as before. FR-3, FR-5, FR-6.
- `applyConnectionLost(RoomState s)` — Connected → Reconnecting with every cursor hidden; any other status unchanged. FR-1, FR-6.
- Constants `attemptTimeoutMs = 10000`, `fastPhaseMs = 300000`, `fastGapMs = 1000`, `slowGapMs = 60000`.
- `int nextAttemptAtMs(int runStartMs, int previousStartMs, int failedAtMs)` — `max(failedAtMs, previousStartMs + gap)`, gap = `fastGapMs` if `previousStartMs − runStartMs < fastPhaseMs`, else `slowGapMs`. `failedAtMs` is when the previous attempt failed, or when the tab started showing Reconnecting if it was admitted. FR-2, FR-5.
- `int runAfterLoss(int? runStartMs, int connectedSinceMs, int nowMs)` — the retry run after a loss noticed at `nowMs`: `nowMs` if there is no run or the tab has been Connected since `connectedSinceMs` for at least `fastPhaseMs`, else `runStartMs`. Definitions: retry run; FR-2.

Dart, `lib/strokes.dart`:
- `Stroke` gains `int before` (points drawn in an earlier part of the same press: 0, or k − 1 for a cut stroke's second part). `_record` ends the stroke when `points / 2 + before` reaches 500. FR-8.
- `Board` loses `answered` and gains `int? unstarted` (the local of a second part in progress whose start is not made yet: its first new point makes the start, D7). `admittedBoard`, `emptyBoard` as before otherwise.
- `Board answerStroke(Board b, int local, int? number)` — the answer for own stroke `local` (on the board or not): `number` → numbered and moved right after the numbered strokes (stacking by identity, 002 FR-18); null → removed, notice shown, `drawing` cleared if it was this stroke (002 FR-24, FR-16). Replaces `applyStrokeMessage`'s `accepted`/`refused` cases. FR-16, FR-28 of 003.
- `pressStroke`/`moveStroke`/`releaseStroke` — with `unstarted`: the first new point emits `start` (at the stroke's single point) then `points`; a release or leaving the board with no new point removes the one-point part and emits nothing (FR-14: only the end was unsent).
- `bool samePicture(Stroke a, Stroke b)` — whether the two are drawn alike: equal `color`, `width` and `points`, compared by value with `listEquals` (which answers at once when both hold the same list object). Those three are everything `_stroke` draws from; `number`, `local`, `done` and `before` don't show. FR-14 to FR-17 (D14). `planCache` (003) is unchanged.

Dart, `lib/stroke_outbox.dart` (D6, D7):
- `typedef OutboxItem = ({Message message, int seq, int? local})` — `local` now on every `start`/`points`/`end` (its stroke), null on `erase` items.
- `typedef StrokeOutbox = ({List<OutboxItem> queue, List<OutboxItem> inFlight, List<({int local, int seq})> held, List<int> awaiting, Map<int, int> startSentMs, int nextSeq, int seen, int? lastSentMs})` — `inFlight`: items sent on the current connection, unmerged, oldest first; `awaiting`: locals of starts sent and not yet answered, in send order, kept across losses; `seen`: answers taken since page load.
- `queueStroke(o, send, local)` — as before, `local` on every item.
- `queueRemovals(o, removed)` — an own unnumbered stroke whose local is not in `awaiting` and whose `start` is still in `queue` has had none of its changes sent: its items are removed and its removal dropped (FR-24, Q26, Q32); any other own unnumbered stroke is held (003 FR-13, FR-23); numbered strokes as `erase` items.
- `({StrokeOutbox outbox, int? local}) takeAnswer(StrokeOutbox o, int? number)` — the next answer (live or replayed) is for `awaiting.first`: pops it, `seen + 1`, forgets its send time, releases or drops its held removal as `answerStart` did, and drops from `inFlight` every item up to and including that start (the server handles a connection's messages in order, so they were applied). `local` null if nothing was awaiting (a stray answer, ignored). FR-13, FR-23.
- `nextStrokeSend(o, nowMs)` — as before, plus: the taken items move to `inFlight` unmerged; a sent `start` appends its local to `awaiting`.
- `StrokeOutbox lostConnection(StrokeOutbox o)` — `queue = inFlight + queue`, `inFlight = []`, `startSentMs = {}` (003 FR-32's 5 s stop, FR-23); `lastSentMs`, `awaiting` and `held` kept (`lastSentMs`: the 50 ms between stroke sends count from the tab's last one on any connection, FR-12). FR-12, FR-13, FR-23.
- `bool hasUnsent(StrokeOutbox o)` — `queue` or `held` not empty (in-flight items don't count, Q29, Q31). FR-20.
- `({Board board, StrokeOutbox outbox}) readmit(Board visible, Board incoming, StrokeOutbox o, {required bool sameLife, int? cutStroke, int? cutCount})` — the merge at `ready` (Algorithm); `lastSentMs` kept in both results, same life and new life (FR-12). FR-8, FR-12 to FR-19, FR-23, FR-24.
- Constants as before.

Tools, `tools/measure.mjs`:
- `trialVerdict(samples: number[], limit: number, trials: number): boolean` — `samples.length === trials` and every sample ≤ `limit`. NFR-1, NFR-2.

## Algorithm
**Join** (`server/src/index.ts`, D1 to D5):

    entry fetch: path, room ID, upgrade as before; parseJoin(url.search) null -> 400 "Invalid join"
    Room.fetch(request):
      j = parseJoin(search)
      earlier = participants whose tab == j.tab (j.tab not null) and conn < j.conn          Definitions: earlier connection
      color = pickColor(colors of participants not in earlier)                               FR-22, FR-4, FR-5
      if color null: full, close (as today; only reachable with earlier empty, since a room holds 10)
      for ws of earlier: remove(ws, keepLife = true)        hide to others; stroke in progress finished (log.cut); socket closed
      if life == null: life = random integer 0..2^53-1                                       a room life starts
      register {color, ..., tab: j.tab, conn: j.conn}
      welcome {color, life if keyed}
      if keyed: log = tabs.get(tab) ?? new {first: seen, answers: [], cut: null} (when more than MAX_DEPARTED_TABS
                  logs have no live connection, dropping those logs oldest-created first)
                for a of replayFrom(log, seen): a == null ? refused : accepted(a)                 FR-13, FR-23
      board as today                                                                           002 FR-19
      if keyed: ready {stroke: log.cut?.stroke, count: log.cut?.count}
      (all of the above runs before the first await, so nothing else interleaves)
    start answered (accepted id or refused) for a keyed participant: log = logAnswer(log, id or null)
    remove(ws, keepLife = false): as today; if it finishes a stroke: log.cut = {stroke, count: points / 2}
      when participants become empty and !keepLife: strokes, nextStroke, tabs and life cleared   room life ends

A late admission (attempt `c` after the live attempt `c' > c`) removes only connections with `conn < c`, so never the live one (FR-22, Q33). A join that names another tab's key can only do so by knowing it: the key is 132 random bits and the server never sends it to anyone (P10).

**RoomClient** (D7, D8):

    state: status, conn counter, current attempt {channel, sub, startedMs, timer}, runStartMs?, connectedSinceMs?,
           life?, admitted once?, incoming board? (null = not downloading), visible board, outbox
    attempt(): conn++, startedMs = now, channel = connect(conn, outbox.seen), timer attemptTimeoutMs -> fail
    fail():  cancel sub and timer, close the channel (a late admission is thus left at once, clean leave)
             if Connecting and no run: runStartMs = startedMs                                        Definitions
             schedule attempt() at nextAttemptAtMs(runStartMs, startedMs, now)
    message on the current attempt before welcome:
      welcome  -> Connected, connectedSinceMs = now, watchdog; first admission: board = admittedBoard(color),
                  life = m.life (spec 002/003 as today, sending allowed at once); readmission: incoming = empty
                  board, newLife = m.life
      full     -> Connecting: room-full, stop for good; Reconnecting: fail()                       FR-4, FR-5
      error/close/timer -> fail()
    while Connected:
      accepted/refused -> (outbox, local) = takeAnswer(outbox, number); board = answerStroke(board, local, number)
      start/points/end while incoming != null -> incoming = applyStrokeMessage(incoming, m)       aside (D7)
      ready while incoming != null -> (board, outbox) = readmit(board, incoming, outbox, sameLife: newLife
                  == life, cutStroke, cutCount); life = newLife; incoming = null; pump()
      ready on the first admission -> ignored
      other messages as today; pump() only when incoming == null
    lost (watchdog 25 s, error, close, 003 FR-32 expiry):
      status Reconnecting at once (cursors hidden); stroke and erase in progress go on (FR-8)
      outbox = lostConnection(outbox); incoming = null; cancel timers; close channel
      cursor throttle: pending cleared (FR-10), lastSentMs kept (001 FR-8: 50 ms between any two cursor
        sends from the tab, whatever the connection)
      runStartMs = runAfterLoss(runStartMs, connectedSinceMs, now)
      schedule attempt() at nextAttemptAtMs(runStartMs, admitted attempt's startedMs, now)        usually now
    pointer, strokeDown/Move/Up, select*, toggleEraser, selectEraserSize: allowed while Connected or Reconnecting
      (FR-7, FR-11); pointer only while Connected, nothing sent or queued while Reconnecting (FR-10): the first
      pointer movement after a readmission is sent at once if 50 ms have passed since the tab's last cursor send
      on any connection, otherwise as soon as they have (001 FR-8, FR-19); stroke changes queued, pumped only
      while Connected with no download in progress (FR-12)
    hasUnsent = hasUnsent(outbox)

**readmit** (D7), at `ready` of a readmission:

    unknown = o.awaiting; o.awaiting = []                     starts sent on lost connections, never applied (Q32)
    if !sameLife:                                              FR-17, FR-18, FR-19
      own = visible's own strokes that are not fully applied (number null, or items still queued, or in progress)
      board = incoming + own (numbers cleared, order kept); queue = for each own stroke: start, each point, end if done
      held, inFlight dropped; every removal dropped; erased own strokes are not on visible, so never sent (Q27);
      lastSentMs kept, as in the same life (below)
      return
    held: a held removal of a stroke in unknown -> dropped with every item of that stroke                 FR-23, FR-24
    for each own stroke L with items in queue:
      L in unknown or never sent -> keep its items (start goes out again)                                   FR-13
      L numbered n -> a = cutStroke == n ? cutCount : incoming has n ? its points : all of L's sent points
          drop L's start and its first a points; drop its end if no point remains (the server's end stands)
          remaining points and L still on visible (not erased):                                          FR-14
            L2 = nextLocal++; insert start(L2, L's point a) right before the first remaining point     FR-12
            the remaining items become L2's; on the board: n from incoming + own L2 (points from a,
            before = a - 1) where L was; drawing L -> L2
          remaining points and L erased while one stroke -> drop them (its removal of n stays)           FR-14
          no remaining point, L in progress -> own L2 with L's point a, unstarted = L2 (D7)
    erase items naming a stroke not on incoming -> dropped (applied)                                      Definitions: applied
    board = incoming minus strokes named by remaining erase items (FR-15: own removals keep showing),
            then the own strokes not fully applied, in visible's order; selection, notice, erase in progress kept
    lastSentMs kept                                            everything becomes ready now; the first send goes at
                                                               once, or 50 ms after the tab's last stroke send on
                                                               any connection if that is later (FR-12)

The P3 order test (P9) checks this against a model server: random losses and readmissions in one room life and across a restart, every own change applied at most once and every board equal at the end.

**Outbox order after a loss** (FR-12, Q17): `lostConnection` puts the in-flight items back in front, in the order they were sent, which is the order the queue would have sent them; their `seq`s keep 003-D5's blocking, so a stroke started while removals were pending still waits for them, removals still pass held strokes, and held strokes still go in start order. A second part's start takes its first point's place (above), so it goes out ahead of every change made after that point.

**Painting** (`_Strokes.paint`, D14; replaces 003's Painting where they differ). The cache holds, by identity in paint order, each stroke as it was drawn and its bounds:

    prefix, size and dpr check, plan = planCache(cached identities, prefix identities) or a cleared cache: as 003
    dirty = the bounds of the plan.removed strokes, forgotten                                003 FR-14
    for s of the first plan.kept prefix strokes:          every one is cached under the same identity
      if samePicture(cached stroke, s): remember s in its place        so the next check compares the same list object
      else: dirty += the old bounds and s's bounds (+1 px); remember s and its bounds      FR-14 to FR-17
    if dirty or the prefix is longer than plan.kept:
      a new image, as 003: the old image; the union of dirty, in whole device pixels, cleared and the first
        plan.kept strokes that overlap it redrawn in order; then the strokes after plan.kept added
    else the image stays as it is
    the image, then the strokes after the prefix as paths: as 003

**measure 004** (D10), per trial (5 trials, a fresh room each):

    B opens (own context), Connected; B draws one stroke (20 points along y = 300)
    A opens in a context whose /ws/ sockets are routed: proxied to the server; A Connected at its first attempt,
      showing B's stroke                                                       in no retry run (NFR-1)
    cut: A's routed socket closed both ways; until restore every new A socket is closed at once without
      reaching the server; A must log status reconnecting
    A (front) draws one stroke of 100 points along y = 500 (moves >= 20 ms apart), selects the eraser,
      presses on B's stroke, selects the eraser again (back to drawing)
    at cut + 60 s: restore (record the tool's clock)
    NFR-1 sample = A's `status connected` time - restore time                  target <= 15000 ms
    NFR-2 sample = B's first `board 1 <A's point count>` time - A's `status connected` time   target <= 3000 ms
    prints each sample; `004 NFR-1` PASS iff trialVerdict(samples, 15000, 5), `004 NFR-2` iff (…, 3000, 5)

Times come from one computer's clock (the tab lines' `performance.timeOrigin + now()` and the tool's own `performance.timeOrigin + now()`), as spec 001 NFR-1's cross-tab times already do.

## Interface
- Status bar: "Reconnecting…" in the status bar's existing colors (spec 001 Interface), announced like every status. Disconnected is never shown. FR-1, FR-6, NFR-3.
- Toolbar and eraser size row: shown while Connected or Reconnecting, as today (FR-7); not while Connecting (FR-9). No progress indicator, count or retry control (Out of scope).
- Leaving the page with unsent changes: the browser's own confirmation dialog (no custom text is possible). FR-20.

## Decisions
| # | Decision | Why | Rejected |
|---|---|---|---|
| D1 | The tab identifies itself with a random key it makes at page load (`newRoomId(Random.secure())`, kept in memory only) and numbers its attempts (`conn`), both in the join address with `seen`. A keyless join is today's join; a partial or malformed query is refused with 400. | The smallest proof that an earlier connection is the same tab's (FR-22, P10): 132 random bits never sent to anyone else, so another participant can't name them; a reload makes a new key, matching "own change … until the page is reloaded". Query parameters reach the Durable Object with the upgrade request, so the server decides counting and removal before admitting; keyless joins keep the 001–003 checks and seeders unchanged (NFR-4). Reuses the room ID's generator, validator and fixture. | A first `join` message on the socket (the server would hold sockets unadmitted and restructure `fetch`); a server-issued token in `welcome` (server state, and a tab that drops before getting it can't prove anything); recognizing by color or address (spoofable, shared networks). |
| D2 | Earlier connections (`tab` equal, `conn` smaller) are left out when picking the color and counting the 10, and removed (as a clean leave: hide, stroke ended at its last applied point, socket closed) before the new connection is registered, without ending the room life even if no one else is left. | FR-22: the board then shows everything applied over them, and nothing can be applied over them afterwards (`onMessage` ignores unknown sockets). Removing before registering keeps the hide and the stroke end off the new socket. Not ending the life keeps a lone tab's board across its own readmission. | Registering first (the new socket would get the old connection's hide and end before its `welcome`); counting them until the server notices the drop (spec Q14 changed that). |
| D3 | A room life is named by a random integer picked when it starts and sent in a keyed `welcome`. | FR-17 to FR-19: the tab must know whether its removals and identities still mean anything; identities restart at 0 in a new life (003 D2) and a restart wipes everything, so only a random name tells two lives apart. | Never resetting identities (a restart resets them anyway); a timestamp (no shorter, and two lives within one millisecond after a restart are possible). |
| D4 | For each tab key the room keeps the answers to its starts in this room life (last 1000) and the stroke a removal of its connection last cut; a keyed join replays, as ordinary `accepted`/`refused` messages, the answers numbered `seen` and up. | A start sent on a lost connection may have been accepted, refused, or never received, and an accepted stroke may since have been erased by someone else: only the server knows, so it must remember until the tab is back (FR-13, FR-23, Q32). Replaying ordinary answers reuses the client's answer path. A correct tab never misses more than about 250 answers (at most 10 starts a second, 25 s watchdog), so 1000 bounds memory (P10) without losing any. Ceiling accepted as a known limit (Q1 (a), 2026-12-10): marked `ponytail:` where each cap is applied (`logAnswer`, T1; the departed logs in `index.ts`, T2) and recorded in MEMORY.md's Known challenges at T1. | Server acknowledgements for points and removals (more traffic, P12; the board already shows them, D7); marking own strokes on the board (can't tell a refused start from a lost one, and an erased stroke leaves no trace); pruning the log by ping/pong (exact but more code, and no correct tab needs it). |
| D5 | A keyed join gets `ready` after the board, carrying the cut stroke and its point count. | The tab needs to know when it "has received that board" (FR-12) to merge and start sending; and how many points of its cut stroke were applied even if someone erased that stroke meanwhile (FR-14, FR-13): then the board can't tell. One message for both. | An end-of-board marker inferred from timing (unreliable); points counted from the board only (fails when the first part was erased); a new message carrying all of the tab's strokes (the board already has them). |
| D6 | The outbox keeps what it sent on the current connection (`inFlight`, unmerged) and puts it back in front of the queue when the loss is noticed; answers are matched to starts by an `awaiting` list kept across losses (replacing `Board.answered`); `inFlight` is trimmed at each answer. An own stroke whose start was never sent (or went out only on lost connections and was never applied) is dropped with its removal when erased. | "Unsent" (Definitions) includes what was sent on a lost connection; putting it back keeps FR-12's order, 003-D5's `seq` blocking and the 50 ms pacing with no new rule: `lastSentMs` carries over the loss and the readmission, because FR-12's 50 ms are between any two stroke sends from the tab, whatever the connection (corrected 2026-12-12). FR-24 means a stroke's local may never be sent, so a counter of answers no longer matches locals; the list matches the server's answer order (send order) exactly. Unmerged items let a cut stroke be split by point count. | Rebuilding the sends from the board's own strokes at each readmission (loses the order between removals and strokes, FR-12); keeping sent items merged (FR-14 needs single points); clearing the outbox at a loss (spec 003's behaviour, now forbidden); clearing `lastSentMs` at a loss and at a readmission (this plan until 2026-12-12: validation reproduced two stroke sends 6 ms apart, against FR-12). |
| D7 | At a readmission the room's board is built aside from `welcome` to `ready` while the visible board stays and keeps taking the participant's input; at `ready` one pure function, `readmit`, merges them and fixes the queue (Algorithm). A second part with no new point yet makes its start only at its first new point. | P2: the participant's own strokes and a stroke in progress never vanish during the download; FR-14 asks for one stroke on the drawer's board until the board has arrived and two from then on. One pure merge is testable with every edge case (P8, P9). Deferring an empty second part's start sends nothing when only the end was unsent (FR-14). | Clearing and refilling the visible board as on a first join (own strokes would vanish mid-download); merging message by message (state spread over handlers, hard to test); sending a one-point second part at once (an extra stroke for nothing). |
| D8 | `RoomClient` makes the attempts through a `connect(conn, seen)` function; one at a time; an attempt fails on an error or close before `welcome`, a `full` while Reconnecting, or 10 s without `welcome`, and is then closed and ignored. The next attempt is at `nextAttemptAtMs`, the earliest moment FR-2 allows; the run is tracked as `runStartMs`. Spec 001's startup deadline is removed. At a loss the cursor throttle (001-D7) drops its pending update and keeps `lastSentMs` (corrected 2026-12-12). | FR-1 to FR-6 with the least timing logic: starting at the earliest allowed moment meets every "no later than" bound (an attempt fails by its 10 s), and a closed failed attempt makes a late admission a clean leave at once (Definitions: join attempt, Q33). Pacing is pure (P8) and tested with a fake clock. Spec 001 FR-8's 50 ms are between any two cursor sends from the tab, whatever the connection, and FR-10 leaves nothing queued. | Exponential backoff (the spec sets fixed bounds); the browser's `online` events (unreliable, not needed); a separate retry class (one implementation, P6); resetting the whole cursor throttle at a loss (this plan until 2026-12-12: the re-validation reproduced two cursor sends 6 ms apart, against spec 001 FR-8). |
| D9 | `main.dart` listens to `beforeunload` and calls `preventDefault()` when `client.hasUnsent`. | FR-20 with the browser's own dialog; the only way a page can ask. Kept in `main.dart`, the only web file (P13). | A custom in-page dialog (browsers don't allow one on unload). |
| D10 | NFR-1 and NFR-2 are measured in `measure.mjs` by routing tab A's room sockets through playwright-core's `routeWebSocket` in A's own browser context: proxied normally, closed both ways at the cut, every new A socket closed at once while cut. Five trials, each with a fresh A (no retry run). Uses the existing `status`, `point` and `board` lines; no new app logging. | Cuts only A's room connection while B stays connected, on the runner, timed on one clock (Q22); a socket closed before reaching the server is "as if the server could not be reached" and costs no request. `routeWebSocket` exists in the installed playwright-core 1.65. | Playwright's `setOffline` (Chromium may keep open WebSockets alive under offline emulation); an app-side `?measure` hook that drops the socket (doesn't test the real close path); turning the runner's network off (cuts B and the tool too). |
| D11 | `check-deployed.mjs` gains `004 FR-x` lines with keyed raw WebSockets in fresh rooms. | Evidence for the server's FR-22, replay, `ready` and life rules on the deployed system, with no workflow change (002-D12). | A separate tool or workflow step. |
| D12 | `Status.disconnected` is removed and `Status.reconnecting` added; the controls show while Connected or Reconnecting. | FR-6: Disconnected is never shown (P6: no dead state). The status bar's colors are already tested for contrast (NFR-3). | Keeping `disconnected` for a future use (nothing reaches it). |
| D13 | Sync model: the server keeps deciding the order of every change (spec 002/003); reconnecting only resends what the server did not apply. No CRDT in v1. Closes MEMORY.md's open question "How changes sync". | FR-13 and FR-15 need nothing more (spec's note for the plan); strokes are only added or removed, so there is nothing to merge. | A small custom CRDT (the earlier suggestion: more code and tests for no requirement). |
| D14 | (Added 2026-12-12, B4; changes 003-D7.) The strokes image cache remembers each stroke as it was drawn. At every paint, a cached stroke is reused only if the board's stroke with its identity has the same picture (`samePicture`, by value); otherwise its old and new areas are cleared and redrawn, as for an erase. After an equal check the cache keeps the board's newest stroke. | Identity stopped meaning "same picture" with this spec: a new room life reuses identities from 0 (D3), and a cut own stroke keeps its identity with fewer points (D7). Comparing what is drawn with what should be drawn needs no signal from the code that changed the board, so it holds for a new life, a cut stroke, repeated losses, answers that number or restack strokes, frames skipped by a hidden tab, and any later way a finished stroke could change. **Cost:** on an ordinary paint or erase, at most 500 checks that the list object is the same, because board steps and `readmit` pass on the points list of a stroke they don't change. A readmission downloads new lists, so the first paint after it compares up to 500,000 numbers once, and redraws nothing if they are equal. A cut stroke costs one area redraw, like erasing it. A new life draws each of its strokes once, like a first join. | **Comparing object identity only:** every same-life readmission brings new lists, so it would silently rebuild the whole image (about 4.7 s on a full board without a GPU); and Dart records have no reliable identity. **Comparing by value without keeping the newest stroke:** every later paint would compare 500,000 numbers again. **A generation number on the board:** raised at every readmission, it is the next alternative; raised only when a picture changed, it needs this same comparison in `readmit`, plus a record of which strokes changed for frames that were skipped, and each new way to change a stroke must remember to raise it. **Rebuilding at every readmission:** correct, but freezes a tab with a full board for about 4.7 s (about 1 s with a GPU) even if nothing changed, on each round of a reconnect loop, and a busy tab can be removed as stale (Q11). |

## Free-tier check (P12, NFR-4 → spec 001 NFR-4)
- **Requests:** a stuck tab costs what FR-2 says (about 300 attempts in a run's first 5 minutes, then about 1,440 a day), each one Workers request and one Durable Objects request when it reaches the server. A reconnect loop also resends the board (up to about 3.5 MB) each round, at most once a minute after 5 minutes (FR-2). Resending unsent changes uses the existing 20 sends a second. Each `measure` run adds 5 trials: about 10 joins, 5 readmissions and a few hundred messages (well under 200 Durable Object requests); A's attempts while cut never reach the server. `check-deployed`'s 004 part: about 40 requests.
- **Memory:** per room, the tab logs: at most 110 logs (10 live, 100 departed) of at most 1000 answers, about 1.8 MB worst case, next to 3.5 MB for a full board; Durable Objects have 128 MB.
- **CPU per event:** a join's replay is at most 1000 small sends, normally none; parsing the query is a few string checks.

## Testing strategy
Runner: `flutter test` and `npm test` (vitest `workers` and `node` projects). Every logic task writes its tests first; timings use `fake_async` (Dart) or explicit clocks.

| Test file | Covers | Spec edge cases included |
|---|---|---|
| `server/test/logic.test.ts` | `parseJoin`: `""` keyless; a valid key with `conn`/`seen` 0 and 9007199254740991; null for each missing key, an extra key, a repeated key, a 21- or 23-character or bad-character key, `-1`, `01`, `1.0`, `1e3`, 9007199254740992, empty values. `logAnswer` (append, cap at 1000 advances `first`), `replayFrom` (from `seen`, below `first`, beyond the end). FR-22, P10 | Malformed joins; a lying `seen`. |
| `server/test/room.test.ts` | Spec 001–003 scenarios unchanged (keyless). New: keyed `welcome` has `life`, keyless has none and gets no `ready`; `ready` after the board; a second keyed join (conn 1) removes conn 0 before its `welcome`: the others get `hide` and `end` of the stroke conn 0 was drawing, conn 0's socket is closed and its later messages ignored, conn 1's board shows every point applied over conn 0 and `ready` names that stroke with its count; a room of 9 others + the tab's conn 0 admits conn 1 (conn 0 removed); with the tab's live conn 1 and 9 others in the room, a late conn 0 of the same tab, a join with another key and a keyless join each get `full` and conn 1 stays (a room can't hold 10 others plus the tab's conn 0); a late join (conn 0 after conn 1) removes nothing and conn 1 stays; another key, or a keyless join, removes nobody; the tab alone: its readmission keeps the board and `life`; everyone gone → new `life`, identities from 0, no replay; replay of `accepted`/`refused` from `seen` (0 → all, 2 → from the third) right after `welcome` and before the board; the cut recorded on a stale removal (alarm) too; a log capped at 1000; departed logs capped at 100 (logs without a live connection dropped oldest-created first, so at most 110 logs); a malformed join → 400 from the Worker entry. FR-4, FR-5, FR-13, FR-14, FR-17, FR-19, FR-21, FR-22 | Readmitted before the server noticed the drop; repeated quick losses; late admission after a later one; room full only because of the tab's own connection; full with 10 others; a join claiming another tab's connection; the tab's room life ended while it was away. |
| `test/room_state_test.dart` | Status texts (Reconnecting…); transitions: Connecting → Connected / room-full, Connected → Reconnecting (cursors hidden), Reconnecting → Connected, room-full and invalid-link final, no transition to anything else; `nextAttemptAtMs` fast and slow phase bounds (failed at once, after 10 s timeout, after an admission long ago; previous start at exactly 299,999 and 300,000 ms into the run); `runAfterLoss` (no run, Connected 299,999 vs 300,000 ms). FR-1, FR-2, FR-5, FR-6, NFR-3 | Server down for a long time; a connection that keeps dropping within 5 minutes. |
| `test/strokes_test.dart` | `answerStroke` (numbered and moved after the numbered strokes even when it is not the first own one; refused removes it and shows the notice; for a stroke no longer on the board changes nothing but the notice on refusal); `before`: a second part ends where 500 points across both parts end; `unstarted`: first new point emits `start` then `points`, release with none removes the part and emits nothing. Spec 002/003 cases with `answered` rewritten through `answerStroke` (assertions unchanged); **P3 order test (P9), extended**: the model server gains keyed joins, earlier-connection removal, logs, replay and `ready`; 300 random runs with two drawing and erasing tabs that lose connections at random (messages in flight dropped), readmit (sometimes before the server noticed), and sometimes restart the room: every board ends equal to the server's, and no own change is applied twice in a room life. FR-8, FR-13 to FR-16, FR-19 | Stroke cut mid-press and drawn on after; 500 points across both parts. |
| `test/stroke_outbox_test.dart` | Spec 002/003 cases through the new item tags (assertions unchanged except Q26's, below). New: taken items in `inFlight` unmerged, `awaiting` and `seen`; `takeAnswer` trims `inFlight`; `lostConnection` puts them back in send order with their `seq`s (a held stroke still waits; later removals still pass it); `lastSentMs` kept by `lostConnection` (the next send no sooner than 50 ms after the last one before the loss); 003 FR-32's clock stops at a loss and restarts on the resend; FR-24: an own stroke erased before its start was sent (while Connected, held under 003 FR-30, or after a loss and before its start went out again) is never sent nor its removal; one whose start is awaiting is held; `hasUnsent` with queued, held and only in-flight items. **`readmit`**, same life: known strokes' items dropped; unknown starts resent; cut stroke split (start of the second part at point a, right before its first point and ahead of an erase made after it; only the end unsent → nothing; first part erased by someone else → second part still sent with `cutCount`; erased while one stroke → only the removal of n; erased after the split → each part on its own); a held removal released when the replay says accepted, dropped with its stroke when unknown (Q32); erase items of strokes gone from the board dropped, others kept and their strokes hidden; others' new strokes and removals shown; changes made during the download sent after the backlog; `lastSentMs` kept: first send at once if the tab's last stroke send was 50 ms ago or more, otherwise exactly 50 ms after it, and then every 50 ms. New life: incoming plus own unsent strokes sent whole (including one partly applied in the old life), erased ones and every removal dropped, numbers cleared, `lastSentMs` kept, a stroke in progress continues. FR-12 to FR-20, FR-23, FR-24 | Every "Sending later" and "Room ended" edge case of the spec. |
| `test/room_client_test.dart` | With `fake_async` and a fake `connect` giving one `StreamChannelController` per attempt: a failed first join keeps Connecting and retries 1 s later, never Disconnected, no startup deadline (still trying after 1 hour); attempt timeout at exactly 10 s; a timed-out attempt's late `welcome` or `full` is ignored and the channel closed; `full` on the current attempt while Connecting → room-full, no more attempts (on a later attempt too); `full` while Reconnecting → keeps trying; loss → Reconnecting (watchdog 25 s; at once for 003 FR-32), cursors hidden, next attempt at once, then 1 s, then every 60 s after the run's first 5 minutes, run kept across a readmission lost within 5 minutes and restarted after 5 minutes Connected; `conn` and `seen` passed to `connect`; drawing, erasing and selections work while Reconnecting and are kept on readmission (color not reset to the new cursor color); no cursor sends while Reconnecting and none queued, not even the update pending at the loss; the cursor spacing across connections (001 FR-8): a cursor send at 1000, readmitted at 1020, a pointer movement then → sent at 1050, and at once when 50 ms have already passed; stroke and erase in progress survive the loss and the readmission; sends wait for `ready`, then the backlog goes out at the 50 ms pace in order; the spacing across connections: a stroke send, the loss and the readmission's `ready` all within 50 ms → the first send after `ready` exactly 50 ms after that send (for example sent at 5050, lost at 5051, `ready` at 5056 → next send at 5100), in the same room life and in a new one, and at once when 50 ms have already passed; FR-16: (a) the start of a cut stroke's second part refused after `ready`, with points of it still queued → only that part leaves the drawer's board, the first part stays, the notice shows and nothing more of that part is sent; (b) an own stroke sent whole into a new room life, its start refused with its points and end still queued → the stroke leaves the drawer's board, the new life's strokes stay, the notice shows and nothing more of it is sent; replayed answers applied; `hasUnsent` true while Reconnecting with changes, false with only in-flight ones. Spec 001–003 cases: Disconnected and deadline cases replaced by the above; the rest unchanged. FR-1 to FR-12, FR-20, FR-21, FR-22 | Background-tab timings are best effort (not tested); a tab still Connecting long after opening. |
| `test/board_screen_test.dart` | Controls shown while Reconnecting, hidden while Connecting; "Reconnecting…" shown, announced once without moving focus, in `statusForeground` on `statusBackground` (contrast already ≥ 4.5:1 in `repo.test.ts`); spec 001 cases that used Disconnected now use Reconnecting. **The picture after a readmission (D14)**, reading the strokes layer's pixels with the real `RoomClient` behind the real `BoardScreen`, and comparing them with a freshly mounted screen on the same board: (a) a new room life whose board, sent before `ready`, has a finished stroke 0 elsewhere, and (a2) one whose stroke 0 arrives after `ready` with no frame painted in between; (b) a cut stroke's second part refused; (c) a cut stroke's second part erased before its start is accepted; a same-life readmission with nothing changed keeps the very same image. With a board given directly: a shortened stroke redraws only its area, and the cache keeps the newest stroke after an equal check. FR-7, FR-9, FR-14 to FR-17, NFR-3, NFR-4 | A new room life reusing identities; a cut stroke refused or erased in part; a hidden tab that skips frames. |
| `server/test/repo.test.ts` | Unchanged: drift test over the new schema, status colors' contrast. NFR-3 | — |
| `tools/measure.test.mjs` | `trialVerdict` (5 samples within, one over, 4 samples); `parseLine` for `status reconnecting`. NFR-1, NFR-2 | — |

Spec 003 expectations that change with Q26 (an own stroke erased before any of its changes was sent is never sent): `stroke_outbox_test.dart`'s "held strokes go out in start order, each behind the removals pending when it started" (its stroke 1, removed before its start went out, is no longer sent, nor its removal) and the random interleaving test's FR-30 expectations; the implementer lists any other in T4's Done line. `stroke_outbox_test.dart:430` ("later removals pass a held stroke") stays as is (Q17).

Spec 003 test that changes with D14: `board_screen_test.dart:607` ("an erased stroke leaves the cached image…") detects a full rebuild by giving an untouched stroke a new color under the same identity and expecting the old color to stay. That expectation is B4 itself, so the test now detects a rebuild by moving the untouched stroke's points inside its own list object, which the app never does. Everything it requires of an erase stays: nothing outside the erased area is redrawn. The other cache tests, `planCache`'s unit test included, stay unchanged.

Not automated (checked by hand in the last task): the network turned off at a real computer with B on a second device (completion criteria), the browser's leave dialog, Chrome/Edge/Firefox. The server FRs on the deployed system by `check-deployed.mjs`; NFR-1 and NFR-2 by `measure.mjs` from the runner; spec 001–003 measurements and checks re-run in the same tools (NFR-4).

## Principles check
- **P1** OK: no account; the app loads as before.
- **P2** OK with the permanent, narrow exception (FR-9, Q8; recorded in MEMORY.md at T1). Once admitted, a tab always draws and erases, and a readmission never hides its own work (D7).
- **P3** OK: the server decides every order (D13); the readmission merge shows the server's board plus own unsent changes, which reach every board once; the P3 order test is extended with losses, readmissions and restarts.
- **P4** OK with the recorded exceptions (the widened permanent one, Q3/Q16; the narrowed temporary one, Q4/Q21/Q29/Q31; spec 002's exception 1 applied to restarts, Q20). **Flag:** D4's caps leave a ceiling where a tab could get a stroke applied twice or lose the tail of a cut stroke (Q1); no correct tab reaches the first cap, and the second needs 100 other tabs to leave one room life while it is away. Accepted as a known limit (Q1 answered (a) 2026-12-10): marked `ponytail:` in the code, recorded in MEMORY.md's Known challenges at T1.
- **P5** OK: NFR-1 and NFR-2 have numbers and are measured on the reference computer (D10).
- **P6** OK: no new file, no dependency. Added complexity, each required by the spec: the tab key and logs (FR-22, FR-13), the outbox's in-flight list and the readmission merge (FR-12 to FR-24), the retry pacing (FR-2).
- **P7** OK with a small flag, as spec 002's: messages come from the one schema; the join query is described there and parsed in `logic.ts`, and built in one place in `main.dart` (exercised end to end by the local run, `measure` and the manual scenario); the tab key reuses the room ID rule and fixture.
- **P8** OK: pacing in `room_state.dart`, answers and second parts in `strokes.dart`, sending and merging in `stroke_outbox.dart`, join parsing and logs in `logic.ts`, all with time as a parameter; `RoomClient`, `main.dart` and `index.ts` wire them.
- **P9** OK: tests first in every logic task; the P3 order test extended.
- **P10** OK: every message after a readmission is checked as before (FR-21); the join query is checked strictly; a join removes only its own tab's earlier connections, proven by a 132-bit secret never sent to others; the logs are bounded per tab and per room.
- **P11** OK: no secrets; workflows unchanged.
- **P12** OK: see the free-tier check; FR-2's bounds come from the spec.
- **P13** OK: `beforeunload` and the join address live in `main.dart`, the only web file; nothing else is platform-specific. Android's reconnecting is its own later spec.
- **P14** OK: NFR-3 tested; the controls unchanged.
- **AGENTS.md** OK: common check after every task; `MEMORY.md` at T1 (approval rows) and in the last task; nothing for later in the code.

## FR coverage
| FR | Implemented in | Tested in |
|---|---|---|
| FR-1 | `room_state.dart` (`applyConnectionLost`), `room_client.dart` (lost) | `room_state_test`, `room_client_test`; T10 |
| FR-2 | `room_state.dart` (`nextAttemptAtMs`, `runAfterLoss`), `room_client.dart` | `room_state_test`, `room_client_test` |
| FR-3 | `room_state.dart`, `room_client.dart` | `room_state_test`, `room_client_test`; NFR-1 run; T10 |
| FR-4 | `room_client.dart` (full while Reconnecting), `index.ts` (counting, D2) | `room_client_test`, `room.test.ts`; `check-deployed` |
| FR-5 | `room_client.dart` (attempts while Connecting, current attempt only), `index.ts` | `room_client_test`, `room.test.ts`; `check-deployed` |
| FR-6 | `room_state.dart` | `room_state_test`, `board_screen_test` |
| FR-7 | `room_client.dart`, `board_screen.dart` | `room_client_test`, `board_screen_test`; T10 |
| FR-8 | `room_client.dart` (nothing ended at loss), `strokes.dart` (`before`), `stroke_outbox.dart` (`readmit`) | `strokes_test`, `stroke_outbox_test`, `room_client_test`; T10 |
| FR-9 | `board_screen.dart`, `room_client.dart` (Connecting) | `board_screen_test`, `room_client_test` |
| FR-10 | `room_client.dart` (pointer only while Connected; at a loss the throttle's pending update cleared and its `lastSentMs` kept, 001 FR-8) | `room_client_test` |
| FR-11 | `room_client.dart` (`admittedBoard` only at the first admission) | `room_client_test`; T10 |
| FR-12 | `stroke_outbox.dart` (`lastSentMs` kept by `lostConnection` and `readmit`), `room_client.dart` (sends after `ready`) | `stroke_outbox_test`, `room_client_test`; NFR-2 run; T10 |
| FR-13 | `stroke_outbox.dart` (`lostConnection`, `takeAnswer`, `readmit`), `logic.ts`/`index.ts` (logs, replay) | `stroke_outbox_test`, `strokes_test` (P3), `room.test.ts`; `check-deployed`; T10 |
| FR-14 | `stroke_outbox.dart` (`readmit`), `strokes.dart` (`unstarted`, `before`), `index.ts` (`ready`'s cut), `board_screen.dart` (D14: the shortened first part redrawn) | `stroke_outbox_test`, `strokes_test`, `room.test.ts`, `board_screen_test` (pixels); `check-deployed`; T10 |
| FR-15 | `stroke_outbox.dart` (`readmit`), `room_client.dart` (board aside), `board_screen.dart` (D14) | `stroke_outbox_test`, `room_client_test`, `board_screen_test` (pixels); T10 |
| FR-16 | `strokes.dart` (`answerStroke`), `stroke_outbox.dart` (`takeAnswer`), `board_screen.dart` (D14) | `strokes_test`, `stroke_outbox_test`, `room_client_test` (second part; new room life), `board_screen_test` (pixels: second part refused); `check-deployed` (002/003 500-stroke lines) |
| FR-17 | `stroke_outbox.dart` (`readmit`, new life), `index.ts` (`life`), `board_screen.dart` (D14: identities reused) | `stroke_outbox_test`, `room.test.ts`, `strokes_test` (P3), `board_screen_test` (pixels); `check-deployed` |
| FR-18 | `stroke_outbox.dart` (`readmit`, new life) | `stroke_outbox_test` |
| FR-19 | `stroke_outbox.dart` (removals dropped), `room_client.dart` (`life`, no sends before `ready`) | `stroke_outbox_test`, `strokes_test` (P3) |
| FR-20 | `stroke_outbox.dart` (`hasUnsent`), `main.dart` (`beforeunload`) | `stroke_outbox_test`, `room_client_test`; T10 (dialog) |
| FR-21 | `index.ts` (unchanged checks), `room_client.dart` (server-ended connection = loss) | `room.test.ts`, `room_client_test` |
| FR-22 | `logic.ts` (`parseJoin`), `index.ts` (D2), `main.dart` (key, `conn`) | `logic.test.ts`, `room.test.ts`; `check-deployed` |
| FR-23 | `stroke_outbox.dart` (`held` kept, `takeAnswer`, `readmit`, FR-32 clock) | `stroke_outbox_test`, `room_client_test` |
| FR-24 | `stroke_outbox.dart` (`queueRemovals`, `readmit`) | `stroke_outbox_test`, `room_client_test` |
| NFR-1 | `room_client.dart`, `measure.mjs` (D10) | `measure.test.mjs`; `measure.yml` run (T10) |
| NFR-2 | `stroke_outbox.dart`, `measure.mjs` (D10) | `measure.test.mjs`; `measure.yml` run (T10) |
| NFR-3 | `room_state.dart`, `board_screen.dart` | `board_screen_test`, `repo.test.ts` (common check) |
| NFR-4 | unchanged paths for keyless joins; `board_screen.dart` (D14 keeps erases by area); 001–003 tools | `board_screen_test` (no rebuild on an erase); `check-deployed` 001–003 lines, `measure.mjs` 001–003 results (T10; again on T13's build) |

## Order of work
Each step leaves the common check green.
1. MEMORY.md approval rows; protocol and join parsing (T1); the Room's keyed joins (T2).
2. Statuses and retry pacing (T3); the outbox and answers by local (T4); the readmission merge with the extended P3 test (T5).
3. RoomClient: attempts and statuses (T6); sending across losses (T7).
4. Board screen and `main.dart` (key, `connect`, `beforeunload`), first local run (T8).
5. Measurement and deployed-check tools, local runs (T9).
6. Deploy and measure from the runner, manual acceptance, docs (T10).
7. Validation fixes, round 1: the spacing across connections and FR-16's two tests (T11).
8. Validation fixes, round 2: the cursor spacing across connections (T12).
9. Validation fixes, round 3 (the extra round the user allowed): the picture after a readmission, D14 (T13); then the reviewer's check, the commit and push of T12 and T13, one deploy for T11 to T13 together, and "measure" again on that build, because the painting code changed.

## MEMORY.md updates
Rows the implementer adds at the start of T1 (spec approved 2026-12-09; plan approved 2026-12-10), with the exact text given to the implementer with T1: spec 004's answers grouped by topic; the P2 permanent narrow exception (Q8); the P4 permanent widened exception (Q3, Q16); the P4 temporary exception narrowed and extended (Q4, Q21, Q29, Q31), closing spec 002's exception 2, its spec 003 Q24 widening, spec 003 Q11 and the temporary P2 exceptions (002 Q11, 003 Q7); spec 002's P4 exception 1 covering restarts (Q20); spec 001 Q14 reversed; v1 targets web and Android, Android in its own later spec (closes "Platforms for v1"); D1 to D5 and D13 (closes "How changes sync"); Q1's answer (a), as a decision row and a Known challenges entry. Backlog: keeping unsent changes across a reload, a closed tab or a crash; remove the spec 001 FR-7 startup-deadline item (superseded by Q1) and the spec 003 FR-12 wording item (cleared by Q12). T10 adds the results and the current state, and marks the known challenge "Reconnecting, and merging changes made while offline" resolved.

## Open questions
- **Q1. The answer log's ceiling** (D4). The room keeps each tab's last 1000 answers and the logs of at most 100 tabs that have no live connection. A tab whose log is gone when it comes back (it missed more than 1000 answers, which a correct tab can't, or 100 other tabs that drew left the same room life while it was away) can't learn what became of the starts it sent just before the loss: it resends them, so one of its strokes could show twice, and if its cut stroke was also erased meanwhile, the stroke's last unsent points are lost. This would break FR-13 and P4 in that case only. Options: **(a, suggested)** accept it as a known ceiling, marked `ponytail:` in the code and recorded in MEMORY.md's known challenges; (b) also trim logs by ping/pong and drop a log when its tab leaves the page (close code 1001), which makes the ceiling rarer but not impossible, for about 20 more lines and their tests; (c) no caps (memory then grows with every tab that ever drew in a room life, against P10). Q1 (answered 2026-12-10): (a) accepted as a known limit, marked `ponytail:` in the code and recorded in MEMORY.md's known challenges (T1).
- Risks the implementer checks early (no spec impact): that `routeWebSocket` intercepts the Flutter web app's room socket in the installed Chrome and that closing the page side makes RoomClient notice at once (T9, before writing the run); that the browsers send no stray message on a socket closed while still connecting (T6, by the late-admission test and T8's local run); that a same-life readmission with nothing changed doesn't redraw the strokes image, while a stroke whose picture changed, such as a cut one, is redrawn by its area (D14; corrected 2026-12-12: this line asked that no same-life readmission rebuild the cache, checked in T8 only by `planCache` not being null, which also let a cut stroke's old picture stay). T13 also timed the one-off comparison after a readmission on a full 500×500 board (local figures, in tasks.md T13): 15 to 22 ms with a GPU and 9 to 26 ms without, under the 50 ms limit, with no new image created.
- Known cost, already there before D14: if a replayed answer numbers an own finished stroke above strokes by others that the tab hasn't received yet, and a frame is painted before `ready`, those strokes then land between cached ones, `planCache` returns null and the whole image is rebuilt. The picture is right; the cost is a first join's. A cut stroke that crosses a crowded board costs what erasing it costs (003 Q1's accepted limit).
