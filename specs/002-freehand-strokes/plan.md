# Plan 002 — Freehand strokes with colors
Implements: `specs/002-freehand-strokes/spec.md` (approved 2026-11-30; re-approved 2026-12-05, amended per Q14).
Status: approved (2026-12-05; amended per Q14; previously approved 2026-12-02)

Change 2026-12-05 (during T10, decided by the user; spec change Q14): NFR-2's target is 10 s instead of 5 s. On the GPU-less reference runner the browser spends about 4.7 s drawing a full board (`toImageSync` about 6 ms per stroke without a GPU, D7), while the server delivers it in about 0.25 s. `tools/measure.mjs`'s NFR-2 threshold changes from 5000 to 10000 ms. Updated here: D4 (rejected alternative), D7 (why), Free-tier check (Join time).

Builds on spec 001's code and plan (`specs/001-shared-room-live-cursors/plan.md`, decisions cited as 001-D1 … 001-D21). Spec 001's behaviour and tests stay as they are; the only spec 001 test edits are two places in `server/test/room.test.ts` that reach into the Durable Object's internals (D2). No new dependency.

## Needs approval
Approving this plan approves the following. Each has a suggested default; say so at approval to change any.

1. **Protocol additions** (data format, P7): five new message types (`start`, `points`, `end`, `accepted`, `refused`) and three new fields (`stroke`, `width`, `points`) in `protocol/messages.schema.json`, regenerated Dart and TypeScript. See "Protocol". Existing messages are unchanged.
2. **Reverse 001-D6 (WebSocket Hibernation API)** (D2): participants' sockets are accepted with the standard WebSocket API (`ws.accept()`), so the room's Durable Object stays in memory while anyone is in the room and its strokes live in memory only. Nothing is written to SQLite. Why, with numbers: "Free-tier check" below.
3. **Points recorded at 0.1 logical pixel** (D4, data format): every recorded point is rounded to one decimal before it is drawn or sent, which bounds the size of a full room for NFR-2.
4. **Measurement and checks against the public address** (D10, D11): `tools/measure.mjs` seeds a 500×500 room through the public protocol (about 26,000 incoming messages, about 1,300 of the 100,000 daily Durable Object requests per run); `tools/check-deployed.mjs` gains spec 002 checks; `?measure` mode gains three console lines.
5. **Deployed acceptance from the branch** (open question Q1, suggested default): run "deploy" and "measure" on `spec/002-freehand-strokes` from the Actions tab, merge to `main` after validation.
6. **New files:** `lib/strokes.dart`, `lib/stroke_outbox.dart`, `test/strokes_test.dart`, `test/stroke_outbox_test.dart`. Everything else is a change to an existing file.

## Protocol (P7)
`protocol/messages.schema.json` keeps one flat `Message`. `type` gains `start`, `points`, `end`, `accepted`, `refused`. New optional fields: `stroke` (integer 0–499, the stroke's number in the room), `width` (number), `points` (array of numbers, flat `[x0, y0, x1, y1, …]` board positions). `color` (0–9) means the participant in `cursor`/`hide`/`welcome` and the stroke color in `start`.

| Message | Direction | Fields | Meaning | FR |
|---|---|---|---|---|
| `start` | client → server | `color`, `width`, `points` (exactly one point) | I start a stroke here, in this color and width. | FR-1, FR-15 |
| `points` | client → server | `points` (one or more points) | More points of my stroke in progress. | FR-15, FR-16 |
| `end` | client → server | — | My stroke in progress ends at its last point. | FR-16 |
| `start` | server → client | `stroke`, `color`, `width`, `points` (all points so far) | Stroke number `stroke` exists, drawn so far. Live: one point; on join: every point (FR-19). | FR-17, FR-19 |
| `points` | server → client | `stroke`, `points` | More points of stroke `stroke`. | FR-17 |
| `end` | server → client | `stroke` | Stroke `stroke` is finished. | FR-16, FR-19, FR-20 |
| `accepted` | server → drawer only | `stroke` | Your oldest unanswered start is stroke number `stroke`. | FR-18 |
| `refused` | server → drawer only | — | Your oldest unanswered start was refused (room has 500 strokes). | FR-24, FR-26 |

Stroke numbers are given by the server in the order it accepts starts: 0, 1, 2, … (D3). The drawer never receives its own `start`/`points`/`end` (as for cursors, spec 001 FR-11). Widths travel as numbers (`4` or `4.0`); the server accepts exactly 2, 4 and 8.

## Files and responsibilities
New files in bold.

| File | Responsibility | FR |
|---|---|---|
| `protocol/messages.schema.json`, `lib/protocol.g.dart`, `server/src/protocol.ts` | The new types and fields; regenerated with `npm run gen` (001-D2). | P7, FR-15 to FR-19, FR-24, FR-26 |
| `server/src/logic.ts` | `parseClientMessage` also accepts `start`/`points`/`end`; new `strokeDecision`; constants `MAX_STROKE_POINTS = 500`, `MAX_STROKES = 500`, `STROKE_WIDTHS = [2, 4, 8]`. `allowUpdate` is reused for FR-27's window. | FR-25, FR-26, FR-27 |
| `server/src/index.ts` | `Room`: participants on the standard WebSocket API in a `Map` (D2); the room's strokes in memory; forwarding, `accepted`/`refused`, the board on join, ending a removed participant's stroke, clearing the board when the room ends, FR-27's disconnect. | FR-15 to FR-21, FR-25 to FR-27 |
| `server/test/logic.test.ts` | New cases for the stroke messages and `strokeDecision`. | FR-25, FR-26 |
| `server/test/room.test.ts` | New stroke scenarios; the two spec 001 tests that read socket attachments read the `Room` instance instead (D2). | FR-15 to FR-21, FR-25 to FR-27 |
| `server/test/repo.test.ts` | Contrast of the controls (ring, width sample, check mark) and the notice. | NFR-3 |
| **`lib/strokes.dart`** | Pure: `Board`, `Stroke`, `emptyBoard`, `admittedBoard`, `applyStrokeMessage`, `pressStroke`, `moveStroke`, `releaseStroke`, `endOwnStroke`, `strokeCount`, `finishedPrefix`, `overBoard`. | FR-1 to FR-3, FR-8, FR-9, FR-12, FR-13, FR-17 to FR-20, FR-22 to FR-24, FR-28 |
| **`lib/stroke_outbox.dart`** | Pure: `StrokeOutbox`, `nextStrokeSend` (at most 10 points per send, 50 ms apart). | FR-15, FR-16 |
| `lib/room_client.dart` | Holds the `board` (a second `ValueNotifier`) and the outbox; stroke calls only while Connected; selection on admission; stroke messages from the server; loss ends the own stroke and drops the outbox. | FR-1 to FR-3, FR-5, FR-6, FR-8, FR-12, FR-15 to FR-17, FR-19, FR-24, FR-27 |
| `lib/board_screen.dart` | Strokes layer (with the finished-strokes image cache, D7) under the cursors layer; pointer mapping for drawing (primary button, over the board); color and width controls; the stroke-limit notice. | FR-1 to FR-7, FR-10, FR-11, FR-14, FR-17 to FR-19, FR-23, FR-24, FR-28, NFR-3, NFR-4 |
| `lib/colors.dart` | `strokeColorNames` (the spec's names, index = color). No new color values (D8). | FR-7, NFR-3 |
| `lib/main.dart` | Passes `client.board` and the stroke and selection callbacks to `BoardScreen`; `?measure` lines `point`, `point-shown`, `board`. | NFR-1, NFR-2 |
| `test/strokes_test.dart`, `test/stroke_outbox_test.dart` (new), `test/room_client_test.dart`, `test/board_screen_test.dart` | Flutter tests; the existing `BoardScreen` helper only gains the new arguments. | see Testing |
| `tools/measure.mjs`, `tools/measure.test.mjs` | Room seeding over raw WebSockets; spec 002 NFR-1, NFR-2, NFR-4 next to spec 001's NFR-1/NFR-2; exit 1 on any FAIL. | NFR-1, NFR-2, NFR-4 |
| `tools/check-deployed.mjs` | Spec 002 server checks in a second fresh room, after spec 001's 9 checks. | FR-15 to FR-21, FR-25 to FR-27 |
| `MEMORY.md`, `CLAUDE.md` (last task) | Decision rows, current state. | — |

Unchanged: `ci.yml`, `deploy.yml`, `measure.yml` (they already run the tools above), `wrangler.jsonc` (no migration: the class stays SQLite-backed, it just stores nothing), `package.json`, `pubspec.yaml`, `lib/room_state.dart`, `lib/throttle.dart`.

## Pure functions
Time is a parameter (`nowMs`, a monotonic millisecond clock, P8).

Dart, `lib/strokes.dart`:
- `typedef Stroke = ({int? number, int? local, int color, double width, List<double> points, bool done})` — `number`: the server's stroke number, null while the tab's own stroke is unanswered; `local`: an id for the tab's own strokes; `points` flat `[x0, y0, …]`.
- `typedef Board = ({List<Stroke> strokes, int? drawing, int? lastPointMs, int nextLocal, int color, double width, bool notice})` — `strokes` in paint order: numbered strokes by number (always 0..n-1, D3), then the own unanswered strokes, oldest first; `drawing`: `local` of the own stroke in progress; `color`, `width`: the selection; `notice`: the stroke-limit notice shows.
- `Board emptyBoard` and `Board admittedBoard(int ownColor)` — no strokes; selection = own cursor color and 4. FR-8, FR-12.
- `Board applyStrokeMessage(Board b, Message m)` — server `start`/`points`/`end`/`accepted`/`refused` (algorithm below); anything that doesn't fit leaves `b` unchanged. FR-17 to FR-20, FR-24.
- `StrokeStep pressStroke(Board b, Offset p, int nowMs)`, `StrokeStep moveStroke(Board b, Offset? p, int nowMs)`, `StrokeStep releaseStroke(Board b, Offset? p, int nowMs)` with `typedef StrokeStep = ({Board board, List<Message> send})` — `p` is null when the pointer is not over the board; `send` lists the messages to queue, each `points` message carrying one point. FR-1 to FR-3, FR-9, FR-13, FR-22, FR-23, FR-28.
- `Board endOwnStroke(Board b)` — the own stroke in progress becomes done; nothing to send (connection lost). FR-3, FR-6.
- `int strokeCount(Board b)` — strokes on the board, finished and in progress. FR-23.
- `int finishedPrefix(Board b)` — how many leading strokes are numbered and done (what the image cache may hold, D7). NFR-4.
- `bool overBoard(Offset p, Size board, List<Rect> excluded)` — inside the board and outside every excluded rectangle (controls, notice). Definitions: over the board.
- Rounding: every recorded point is `(v * 10).round() / 10` on each axis (D4).

Dart, `lib/stroke_outbox.dart`:
- `typedef StrokeOutbox = ({List<Message> queue, int? lastSentMs})`; `OutboxStep nextStrokeSend(StrokeOutbox o, int nowMs)` with `typedef OutboxStep = ({StrokeOutbox outbox, Message? send, int? wakeAtMs})`. FR-15, FR-16.

TypeScript, `server/src/logic.ts`:
- `parseClientMessage(raw)` — also returns `{type: "start", color, width, points}` (keys exactly `type,color,width,points`; `color` an integer 0–9; `width` 2, 4 or 8; `points` exactly 2 numbers), `{type: "points", points}` (keys exactly `type,points`; a non-empty array of even length), `{type: "end"}` (key `type` only). Every point coordinate passes the existing `isPosition` (finite, 0..100000). Size limit 1024 bytes as before. FR-25 (stateless part).
- `strokeDecision(s: {drawingPoints: number | null; strokes: number}, m): "accept" | "discard" | "refuse"` — `drawingPoints`: points of the sender's stroke in progress, null if none; `strokes`: strokes in the room. `start` while drawing → discard; `points`/`end` while not drawing → discard; `points` making the stroke exceed 500 → discard; `start` with 500 strokes → refuse; else accept. Discard is checked before refuse (FR-25 before FR-26). FR-25, FR-26.
- `allowUpdate(window, nowMs)` — unchanged; a second window per participant for stroke messages. FR-27.

Tools, `tools/measure.mjs`:
- `strokeMessages(i, pointsPerStroke): string[]` — the client messages of seeded stroke `i`: one `start`, `points` of at most 10 points, one `end`; one-decimal coordinates inside 1240×640, each message ≤ 1024 bytes. NFR-2, NFR-4.

## Algorithm
**Room Durable Object** (`server/src/index.ts`, D2, D3, D5, D6). In memory:

    participants: Map<WebSocket, {color, lastSeenMs, cursorWindow, strokeWindow, drawing: number | null}>
    strokes: Array<{color, width, points: number[] | null, json: string | null}>
        in progress: points;  finished: json = its server `start` message with every point, points = null

    fetch (upgrade): color = pickColor(colors in participants)
        null -> as in spec 001 (plain socket, `full`, close)
        else  -> ws.accept(); participants.set(ws, {...}); on message -> onMessage; on close/error -> remove(ws)
                 send welcome(color)
                 for each stroke n: send(json ?? start(n, color, width, points)); if json: send end(n)     FR-19
                 arm the alarm if none
    onMessage(ws, raw): p = participants.get(ws); m = parseClientMessage(raw); if !p or !m: return   spec 001 FR-16, FR-25
        pong, cursor, hide -> as in spec 001 (cursorWindow)
        start/points/end:
          d = strokeDecision({drawingPoints, strokes: strokes.length}, m)
          discard -> return                                      FR-25
          refuse  -> send(ws, refused); return                    FR-26
          w = allowUpdate(p.strokeWindow, now); if !w: remove(ws); return      FR-27
          start  -> n = push stroke; p.drawing = n; send(ws, accepted(n)); to others start(n, color, width, points)
          points -> append; to others points(p.drawing, points)
          end    -> finish(p)
    finish(p): n = p.drawing; json = start(n, …all points); points = null; p.drawing = null; to others end(n)
    remove(ws): p = participants.get(ws); if !p: return; delete; close ws
        if p.drawing != null: finish(p)                           FR-20 (last accepted point)
        to others hide(color)                                     spec 001 FR-14
        if participants is empty: strokes = []                    FR-21, spec 001 FR-22
    alarm: as in spec 001, over participants

FR-27 ends the connection with `ws.close()`, so the tab's stream ends and it shows Disconnected at once (spec 001's `onDone`), well within 30 s. Removal is immediate in every path, so FR-27's 2 s holds.

**Client board** (`applyStrokeMessage`, D3):

    start(n, …)   n == count of numbered strokes -> insert as numbered stroke n (before the own unanswered ones)
    points(n, ps) stroke n numbered, not done  -> append
    end(n)        stroke n numbered             -> done
    accepted(n)   an own unanswered stroke exists and n == count of numbered -> the oldest one gets number n
                  (same points, done flag and local id, so a stroke still in progress keeps growing)
    refused       an own unanswered stroke exists -> remove the oldest; if it is the stroke in progress, drawing = null;
                  notice = true                                                                  FR-24
    otherwise     unchanged

Answers come back in the order of the starts (one socket, processed in order), and an honest client never sends a start the server discards (it never starts while drawing), so "oldest unanswered" always matches.

**Drawing** (`pressStroke`/`moveStroke`/`releaseStroke`):

    press(p):    drawing != null -> unchanged (a second finger)
                 strokeCount >= 500 -> notice = true, nothing sent                                       FR-23
                 else new own stroke [round(p)] in the selected color and width; drawing = it; lastPointMs = now;
                      send start                                                                         FR-1, FR-9, FR-13
    move(p):     drawing == null -> unchanged                                                            FR-28
                 p == null (not over the board) -> done; drawing = null; send end                        FR-3
                 now - lastPointMs >= 16 -> append round(p); lastPointMs = now; send points([p])         FR-2
                        and if the stroke now has 500 points -> done; drawing = null; send end           FR-22
    release(p):  drawing == null -> unchanged
                 p != null, round(p) differs from the last point, fewer than 500 points -> append, send points
                 done; drawing = null; send end                                                          FR-3

A stroke ended by a move off the board, the limit, a refusal or a loss leaves `drawing` null, and only a new press starts a stroke: moving back over the board with the button held draws nothing (FR-28).

**Outbox** (`nextStrokeSend`, FR-15, FR-16):

    queue empty                                -> nothing
    lastSentMs != null and now - lastSentMs < 50 -> wake at lastSentMs + 50
    head is start or end                       -> send it
    head is points                             -> merge the leading points messages, at most 10 points, into one
    lastSentMs = now; wake at now + 50 if the queue is not empty

Every stroke message goes through it, so sends are ≥ 50 ms apart (start and end included) and the end of a stroke goes out no later than 50 ms after it ended. Ten points at the largest allowed coordinate (`100000.0` as Dart writes it) make about 220 bytes, under 1024.

**RoomClient** additions (`lib/room_client.dart`):

    board = ValueNotifier(emptyBoard); outbox = empty
    welcome (Connecting -> Connected): board = admittedBoard(welcome.color)                  FR-8, FR-12
    start/points/end/accepted/refused while Connected: board = applyStrokeMessage(board, m)   FR-17, FR-19, FR-24
    strokeDown(p) / strokeMove(p?) / strokeUp(p?): ignored unless Connected                  FR-5
        step = press/move/release(board, p, now); board = step.board; queue step.send; pump()
    selectColor(c) / selectWidth(w): ignored unless Connected; changes only the selection    FR-9, FR-13
    pump(): r = nextStrokeSend(outbox, now); send r.send; one-shot timer at r.wakeAtMs -> pump()
    lost(): as today, plus board = endOwnStroke(board); outbox emptied; its timer cancelled   FR-3, FR-6, FR-16

The cursor (`pointer`) path and its throttle are unchanged; cursor and stroke sends are spaced independently (spec 001 FR-8 and this spec's FR-15 each limit their own kind).

**Painting** (`lib/board_screen.dart`, D7):

    strokes layer (RepaintBoundary), under the cursors layer (RepaintBoundary):
      clip to the board
      k = finishedPrefix(board)
      if the board size or device pixel ratio changed: drop the cache
      if k > cache.count: record [cache.image] + strokes[cache.count .. k) into a picture; cache.image = toImageSync(size × dpr)
      draw cache.image (scaled 1/dpr); then draw strokes[k ..] one by one
      draw a stroke: one point -> filled circle of diameter `width`; else a path through its points,
                     stroke style, round caps and joins, its width and its color (cursorColors[color])   FR-4, FR-10, FR-14

Numbered strokes are never removed in this spec (refusals only remove own unanswered strokes, which are never in the cache), so the cache only grows; on a window resize it is rebuilt once.

## Interface
The status bar is unchanged. Inside the board area, while the tab shows Connected:
- **Toolbar**, top-left of the board with an 8 px margin, on the board's white background: the 10 color controls (red … gray, in the color order) then the 3 width controls (Thin, Medium, Thick), each 40×40 logical px, edge to edge in one row, so the toolbar's rectangle is exactly the union of the controls (the gaps question of "over the board" doesn't arise).
  - Color control: a 24 px circle in its color. Selected: a white check mark on the circle and a 2 px `statusForeground` ring around it (shape, not only color).
  - Width control: a 20 px horizontal line in `statusForeground` with round caps at that width. Selected: the same 2 px ring.
  - Keyboard focus: a 2 px `statusForeground` square outline at the control's edge (separate from the round selection ring), on white.
  - Each control is a semantics button with its name (`strokeColorNames[i]`, or Thin / Medium / Thick), `selected` set, in a mutually exclusive group; Tab reaches each, Enter and Space select it (Flutter's default activate shortcuts).
- **Stroke-limit notice**, below the toolbar with an 8 px margin (shown also while not Connected, once it has appeared): "No more strokes can be added to this board." in `statusForeground` on `statusBackground` (14.46:1), padding 8 px. Exposed as text, announced once with `SemanticsService.sendAnnouncement` when it appears (as the statuses, 001-D10); focus doesn't move.
- **Pointer:** one `Listener` and `MouseRegion` wrap the whole board area (strokes, cursors, toolbar, notice), so the live cursor keeps reporting positions over the controls and the notice (Definitions). For drawing: a pointer down with the primary button (mouse) or a touch, at a position `overBoard`, calls `strokeDown`; moves call `strokeMove(overBoard ? pos : null)`; up calls `strokeUp(overBoard ? pos : null)`; cancel calls `strokeMove(null)`. Excluded rectangles: the toolbar while shown and the notice while shown, read from their render boxes.

## Decisions
| # | Decision | Why | Rejected |
|---|---|---|---|
| D1 | Three client stroke messages (`start` with the first point, `points`, `end`) and five server ones (the same three with `stroke`, plus `accepted`, `refused`); flat point arrays. | The smallest set that covers live drawing, the join (a `start` with every point, then `end`), FR-18's order (`accepted`) and FR-24 (`refused`). Flat arrays are the shortest JSON quicktype handles in both languages. | A separate `board` snapshot message (a second encoding of the same data); `[[x, y], …]` pairs (longer); points on `start` and `end` too (more rules for a few saved messages). |
| D2 | Participants' sockets use the standard WebSocket API (`ws.accept()` and event listeners), held in a `Map`; the room's strokes are in memory only; nothing goes to SQLite. Reverses 001-D6. | With the Hibernation API the object may leave memory while participants stay connected, and in-memory strokes would be lost, breaking FR-21. A Durable Object with standard WebSockets stays in memory while any is open. Storing strokes in SQLite instead costs about one row written per stroke message, which the free tier can't sustain (Free-tier check). Duration is probably unchanged: spec 001's 10 s ping alarm and pong already leave no 10 s idle gap, so the object likely never hibernates with participants anyway. The `Map` also replaces the attachments and the `windows` map, so `index.ts` gets simpler. | Hibernation plus SQLite writes per message (about 83 minutes of continuous drawing a day on the whole service, and 26,000 rows per seeded measurement room); hibernation plus memory (strokes lost if it hibernates); hibernation plus SQLite flushes on a timer (more code; safe only if timers really block hibernation; rows read on every wake). |
| D3 | The server numbers strokes in the order it accepts their starts, and every board stacks numbered strokes by number; the drawer's own strokes go on top until `accepted` gives them their number. | One total order every board agrees on (P3, FR-18), whatever the arrival order. It satisfies "drawn over every stroke that had already finished on its drawer's board when it was started": that stroke's start reached the server before its points or end were forwarded to the drawer, so before the new start. The own stroke shows at once (P2) and may be re-stacked once answered (spec edge case). | Client-side Lamport clocks with color tie-break (colors are reused across participants, 001-D3); stacking by arrival (differs between boards). |
| D4 | Points are rounded to 0.1 logical px when recorded, on the drawer's side, before they are drawn or sent. | Bounds a full room's size for NFR-2: Flutter web positions can be long fractions (e.g. `263.98000000000002`, 18 bytes); rounded, a coordinate is at most `1234.5` plus a comma, about 7 bytes, so 500×500 points are about 3.5 MB. The drawer draws the rounded value, so every board has the same points (P3); 0.05 px is far below the thinnest width (2 px). | Full precision (a full room up to about 9.5 MB, about 7.6 s at 10 Mbit/s, which with the GPU-less raster pass of about 4.7 s (D7) is over NFR-2's 10 s); whole pixels (2.5 MB, but visible steps on high-density screens); delta encoding (decoding on both sides; the server must check absolute ranges, FR-25). |
| D5 | A finished stroke is kept on the server as its ready-to-send `start` message (`json`); only strokes in progress keep a number array. | A join then sends at most 500 stored strings plus up to 10 serialized strokes in progress, so its CPU stays small whatever the Free plan's per-event CPU limit is (checked in T3); finished strokes never change in this spec. | Serializing 250,000 points on every join (tens of ms of CPU per join). |
| D6 | FR-27 uses a second `allowUpdate` window per participant, checked after FR-25 and FR-26; over the limit the server calls the same `remove()` as a clean leave. | Reuses spec 001's tested sliding window; one removal path gives FR-20's stroke end and spec 001 FR-14's `hide` within 2 s. | A token bucket (a second rate algorithm); a separate close path. |
| D7 | Finished strokes are painted into a cached image (`Picture.toImageSync`), extended with each newly finished leading stroke; strokes after the first unfinished one are painted as paths every frame; cursors are a separate layer. | NFR-4 measures cursor latency over 250,000 points of strokes on the runner, which renders without a GPU: re-rasterizing every stroke on each cursor frame would be slow, a cached image is one blit. Extending the image (rather than rebuilding it) keeps the 500-stroke join (NFR-2) to one raster pass in total. Without a GPU that raster pass is the main NFR-2 cost (`toImageSync` about 6 ms per stroke, about 4.7 s for a full board on the runner; spec Q14). Order is exact because only the finished prefix is cached. | One `CustomPainter` for everything (every cursor frame rasterizes all strokes); caching every finished stroke regardless of order (stacking would change when an older stroke finishes); a `Picture` cache (still rasterized every frame). |
| D8 | Controls on the board's white background with `statusForeground` rings, outline and width lines; a white check mark on the selected color; the notice in the status bar's colors. No new color values. | Every needed contrast already holds and is tested: each stroke color ≥ 3:1 against white (so a white check on it is ≥ 3:1 too), `statusForeground` on white about 16:1, the notice text 14.46:1. | A tinted toolbar panel (lowers the swatches' contrast, e.g. orange about 3.9:1 on `#F1F3F4`); a new focus color (another constant to check). |
| D9 | Board state lives in a second notifier on `RoomClient` (`board`), next to `state`; `RoomState` and its reducer are unchanged. | Spec 001's reducer, its tests and `main.dart`'s invalid-link state stay as they are; strokes change far more often than the status. | Adding strokes to `RoomState` (touches every spec 001 test that builds a state). |
| D10 | `measure.mjs` seeds the 500×500 room itself over raw WebSockets (Node's built-in `WebSocket`, as `check-deployed.mjs`): 8 seeding sockets, about 16 messages a second each (under FR-27's 30), answering pings; one seeded room serves spec 002 NFR-2 (5 joins with one seeder still in the room, so the room exists) and NFR-4 (two tabs join, then every seeder leaves, so only the two measuring tabs remain). | No new dependency; seeding by hand is impossible (≥ 8 s per stroke); one seeding (about 3.5 minutes) per run. Strokes use the client's coordinate format (D4), so message sizes match real ones. | Drawing 500 strokes with the mouse in Chrome (over an hour); a server-side test hook to load strokes (server code outside the spec, and the deployed path wouldn't be measured). |
| D11 | Spec 002 NFR-1: the drawing tab is brought to the front, presses, moves 300 times 1 px apart every 30 ms, releases (one stroke of about 300 points, under 500). The drawer logs `tandem:point t x y` when a point is recorded; the other tab logs `tandem:point-shown t x y` after the frame that shows it; matched by position with the existing `matchLatencies`. NFR-2: the joiner logs `tandem:board t <strokes> <points>` after each frame where the board changed; the time is from its `status connected` line to the first line with 500 strokes and 250,000 points. | Same method and clock as spec 001's NFR-1 (001-D15), so the numbers compare. `bringToFront()` avoids the local `mouse.move` slowdown seen in spec 001's T9 (about 1 s per move when the other window was in front). Added 2027-01-01 (during spec 006, after its T13): Chrome also gives the tool's window the computer's real pointer, with no button held. If that arrives between the tool's press and its release (a move, or the pointer leaving the window), Flutter's web engine reads it as the release and the app, correctly, ends the stroke there. `measure.mjs` now stops those two events before the app gets them, in every page it opens and only between the press and the release, and prints how many it stopped (`blockStrayEvents`). The method, the timing and the targets are the same; a real click in the window is not stopped. | A second tool; timing from the server. |
| D12 | `check-deployed.mjs` gains the spec 002 server checks in a second fresh room after the 9 spec 001 checks, printed as `PASS 002 FR-x`. | Evidence against the deployed system for the server-side FRs, run by `deploy.yml` from the runner with no workflow change (001-D16, 001-D21). | A separate tool and workflow step. |

## Free-tier check (spec Q6, P12)
Limits from `MEMORY.md` (Durable Objects pricing page dated 2026-11-13): 100,000 requests a day with incoming WebSocket messages counted 20:1 (so 2,000,000 incoming messages); 13,000 GB-s of duration a day; SQLite 5 M rows read, 100,000 rows written a day, 5 GB stored; 128 MB of memory per isolate (Durable Objects limits page; the implementer re-reads it in T2).

- **Memory (strokes in memory, D2, D5):** a finished 500-point stroke is about 500 × 2 × 7 bytes ≈ 7 KB of JSON (D4), so a full room is about 3.5 MB; strokes in progress at most 10 × 500 × 2 × 8 bytes = 80 KB. A hostile client sending 17-digit coordinates (allowed by FR-25) could reach about 25 bytes per coordinate, about 12.5 MB for a full room. Several Durable Objects may share an isolate: about 35 normal full rooms (or 10 hostile ones) per 128 MB. Fine for a portfolio demo; noted as a ceiling.
- **SQLite:** not used: 0 rows read, 0 rows written, 0 bytes stored. For comparison, persisting each accepted stroke message (the alternative in D2) would cost one row each: at 20 messages a second per drawer, 100,000 rows last about 83 minutes of drawing a day across the whole service; one seeded 500×500 room alone is 26,000 rows (500 starts + 25,000 points messages + 500 ends), and each join would read about 26,000 rows (5 M / 26,000 ≈ 190 full-room joins a day).
- **Requests:** a drawer sends at most 20 stroke messages and 20 cursor messages a second (FR-15, spec 001 FR-8): 40 messages = 2 requests a second, so 100,000 requests are about 13.9 hours of continuous drawing a day; a pong every 10 s is 0.005 requests a second per participant. One seeded room: about 26,000 messages ≈ 1,300 requests; a whole `measure` run about 1,500; `check-deployed`'s spec 002 part (a 500-stroke room for FR-26: about 1,000 messages) about 60. Outgoing messages, such as sending a full room to a joiner, aren't billed.
- **Duration:** 13,000 GB-s ÷ 0.128 GB = 101,562 s ≈ 28.2 hours a day of rooms with at least one participant. With D2 a room is in memory while anyone is in it; spec 001's 10 s alarm most likely already keeps it there (D2), so this is not a new cost. Ceiling: a tab left open all day keeps its room for 24 h (about 85% of the daily duration). Same as today; an idle timeout is a backlog item.
- **Join time (NFR-2, 10 s):** about 3.5 MB to send. At the reference minimum of 10 Mbit/s that is about 2.8 s, leaving about 7 s for parsing and the one raster pass (D7); from the runner (77–573 Mbit/s measured in spec 001) about 0.1–0.4 s (a full board measured at about 0.25 s). Without a GPU the raster pass is the larger cost: software rendering takes about 6 ms per stroke, about 4.7 s for a full board on the runner (spec Q14). Per-message size is at most about 8 KB (one stroke), far below any WebSocket message limit.
- **CPU per event:** a stroke message is one parse, one decision and up to 9 sends; a join sends stored strings (D5). The implementer reads the Durable Objects CPU limit for the Free plan in T3 and reports if it is below what a 500-stroke join needs.
- **Workers requests and static assets:** one request per WebSocket connection, as in spec 001; the app build grows by a few KB. No change.

## Testing strategy
Runner: `flutter test` and `npm test` (vitest `workers` and `node` projects), as in spec 001. Every logic task writes its tests first.

| Test file | Covers | Spec edge cases included |
|---|---|---|
| `server/test/logic.test.ts` | `parseClientMessage` accepts valid `start`/`points`/`end` and rejects: bad JSON, extra or missing keys, `color` 10 or 1.5 or `"1"`, `width` 3 or `"4"`, a `start` with 0 or 2 points, an odd-length or empty `points`, a coordinate −0.0001, 100000.0001 or `1e999`, 1025 bytes; accepts 0, 100000, fractions and `4.0`. `strokeDecision` for each rule, the 500-point boundary (500 accepted, 501 discarded), the 500-stroke boundary, discard before refuse. FR-25, FR-26 | Malformed and oversized input, unknown colors and widths, strokes that aren't the sender's, too many points. |
| `server/test/room.test.ts` | Spec 001's scenarios unchanged (two internal reads now through the `Room` instance). New: start → `accepted(0)` to the drawer, `start(0, color, width, point)` to the others, never to the drawer; points and end forwarded with the stroke number; numbers 0, 1, 2 in acceptance order across drawers; a joiner gets welcome, then every finished stroke as `start` with all points plus `end`, and a stroke in progress as drawn so far, then its later points; a drawer's clean leave mid-stroke → `end(n)` then `hide` to the others, and a new joiner sees it finished; an alarm removal mid-stroke does the same; everyone leaves → a rejoin gets only `welcome`; each FR-25 kind is not forwarded, nothing is sent back, the socket stays open; at 500 strokes a start gets exactly `refused`, nothing reaches the others, the socket stays open and a refused start doesn't count for FR-27; 30 accepted stroke messages then one more within 1 s → the sender's socket is closed, the others get the 29 points, `end` and `hide`; cursor floods still only discarded. FR-15 to FR-21, FR-25 to FR-27 | A tab joins while someone draws; drop while drawing; room reaches 500; two starts racing for the 500th; flood including a bunched normal tab; everyone leaves and rejoins. |
| `server/test/repo.test.ts` | Drift test (unchanged, now over the new schema); `statusForeground` on `boardBackground` ≥ 3:1 (rings, focus outline, width lines); `boardBackground` against each stroke color ≥ 3:1 (white check mark); notice text 4.5:1 (existing status check). NFR-3 | — |
| `test/strokes_test.dart` | `admittedBoard`; each `applyStrokeMessage` rule; `accepted` while the own stroke is still in progress keeps it growing; `refused` removes the oldest own stroke even if already ended, sets the notice, and ends drawing if it was in progress; press/move/release: start in the selected color and width, the 16 ms rule (15 ms dropped, 16 ms recorded), rounding to 0.1, the release point only if different, a click gives one point, ending at 500 points, moving off the board ends it and moving back draws nothing until a new press, a press at 500 strokes sets the notice and sends nothing, changing the selection mid-stroke changes only the next stroke; `endOwnStroke`; `strokeCount`; `finishedPrefix`; `overBoard`. **P3 order test (P9):** the same strokes reach three boards by different paths (the drawer: own strokes answered by `accepted` before and after others' starts; an observer: live messages; a joiner: the join sequence) and all three end with the same strokes in the same order. FR-1 to FR-3, FR-8, FR-9, FR-12, FR-13, FR-17 to FR-20, FR-22 to FR-24, FR-28 | Click without movement; two drawers crossing; stroke started after another finished; pointer leaving the board; color change mid-stroke; very long stroke; fast pointer; room reaching 500; racing for the 500th. |
| `test/stroke_outbox_test.dart` | First send at once; sends never < 50 ms apart (start and end included); at most 10 points per send, merged in order, nothing lost; 25 queued points go out as 10, 10, 5 at 50 ms steps; the end goes out ≤ 50 ms after it is queued; empty queue → no wake; the encoded message stays ≤ 1024 bytes with 10 points at 100000. FR-15, FR-16 | A delayed send with more than 10 points waiting. |
| `test/room_client_test.dart` | With `fake_async`: welcome selects the welcome color and width 4; stroke calls do nothing unless Connected; a drawn stroke reaches the wire as `start`, `points` (≤ 10 points), `end`, ≥ 50 ms apart; the board shows own points at once (before any reply); server stroke messages update the board; `refused` removes the stroke and shows the notice at once; a loss mid-stroke ends the stroke, keeps every stroke on the board, sends nothing more; the server closing the socket (FR-27) → Disconnected at once. Spec 001's cases unchanged. FR-1 to FR-3, FR-5, FR-6, FR-8, FR-12, FR-15 to FR-17, FR-19, FR-24, FR-27 | Drawer's tab notices the loss mid-stroke; tab shows Disconnected. |
| `test/board_screen_test.dart` | Spec 001's cases unchanged. New: strokes painted in board order with their colors and widths and round caps and joins, a one-point stroke as a dot of that diameter, clipped to the board, cursors above strokes; finished leading strokes drawn from an image, later ones as paths; strokes stay when Disconnected; a primary press over the board calls `strokeDown` with the board position; secondary and middle buttons don't; a press on a control doesn't draw but selects it; moving onto a control or off the board while pressed calls `strokeMove(null)`; the live cursor is still reported over the controls; touch draws; controls only while Connected; 13 controls reached with Tab in order, each a button with its name and selected state, Enter and Space select; the selected one shows the ring (and the check mark for colors); the focused one shows the outline; the notice shows its exact text, is announced once, focus doesn't move, and stays when Disconnected. FR-1 to FR-7, FR-10, FR-11, FR-14, FR-17 to FR-19, FR-23, FR-24, FR-28, NFR-3 | Right/middle button; pressing a control; pointer leaving the board; a Connecting, room-full or invalid-link tab (no controls, no drawing); different window sizes (clipping); touch. |
| `tools/measure.test.mjs` | Existing helpers; `parseLine` for `point`, `point-shown`, `board`; `strokeMessages` gives 500 points in ≤ 10-point messages, each ≤ 1024 bytes, one-decimal coordinates inside the area. NFR-1, NFR-2, NFR-4 | — |

Not automated (checked by hand in the last task, with the reason): drawing in real browsers and the stacking seen on two screens (FR-1 to FR-18, completion criteria), the pointer leaving the browser window while drawing (FR-3, FR-28; depends on the browser's pointer capture), the three desktop browsers (spec 001 NFR-5), a reload and an empty room on the public address (FR-19, FR-21). The deployed server FRs are checked by `check-deployed.mjs` from the runner; NFR-1, NFR-2 and NFR-4 by `measure.mjs` from the runner (001-D20).

## Principles check
- **P1** OK: still no account; spec 001 NFR-2 (load time) re-measured.
- **P2** OK with the recorded temporary exception (drawing only while Connected, FR-5). While Connected, the own stroke is drawn from the local board before anything is sent (D3, RoomClient).
- **P3** OK: one server order for every stroke (D3), identical points on every board (D4), and the order test in `strokes_test.dart` (P9).
- **P4** OK with the recorded exceptions (room end, unaccepted points after a connection ends, a refused start). Every other finished stroke stays while the room exists: kept in memory by a Durable Object that can't hibernate while anyone is connected (D2), ended at its last accepted point when its drawer is removed (FR-20).
- **P5** OK: NFR-1, NFR-2 and NFR-4 have numbers and are measured by `measure.mjs` (D10, D11).
- **P6** OK: two new files of pure logic, no dependency, no new interface. Two pieces of added complexity, each required by a number in the spec: the image cache (D7, NFR-4 on a GPU-less runner) and the stored `start` strings (D5, join CPU). D2 removes code (attachments and the `windows` map).
- **P7** OK with the same small flag as spec 001: messages come from one schema. Limits that both sides need (500 points, 500 strokes, the widths 2/4/8) are written as constants in Dart and TypeScript, because quicktype emits no constants; each side's tests check them against the spec's numbers.
- **P8** OK: logic in `strokes.dart`, `stroke_outbox.dart` and `logic.ts`, with time as a parameter; `RoomClient`, `BoardScreen` and `index.ts` stay thin.
- **P9** OK: tests first in every logic task; the P3 order test is in `strokes_test.dart`.
- **P10** OK: every stroke message is checked for size, shape, ranges, color, width, ownership, point count, the room limit and rate (FR-25 to FR-27).
- **P11** OK: no new secrets; workflows unchanged.
- **P12** OK: see "Free-tier check"; SQLite unused, about 1,500 requests per measurement run, duration as today.
- **P13** OK: the only web-specific code is still `lib/main.dart` (the new `?measure` lines); `toImageSync` and the pointer handling are cross-platform Flutter.
- **P14** OK: NFR-3 controls and notice, tested; the board itself is exempt.
- **CLAUDE.md** OK: common check after every task; `MEMORY.md` updated in the last task; nothing for later in the code.

## FR coverage
| FR | Implemented in | Tested in |
|---|---|---|
| FR-1 | `strokes.dart` (`pressStroke`), `room_client.dart`, `board_screen.dart` (primary button, over the board) | `strokes_test`, `room_client_test`, `board_screen_test`; T10 |
| FR-2 | `strokes.dart` (`moveStroke`, 16 ms), `room_client.dart` (board updated before sending) | `strokes_test`, `room_client_test`; T10 |
| FR-3 | `strokes.dart` (`moveStroke(null)`, `releaseStroke`, `endOwnStroke`), `room_client.dart` (loss) | `strokes_test`, `room_client_test`, `board_screen_test`; T10 |
| FR-4 | `board_screen.dart` (strokes painter) | `board_screen_test`; T10 |
| FR-5 | `room_client.dart` (Connected only), `board_screen.dart` | `room_client_test`, `board_screen_test`; T10 |
| FR-6 | `room_client.dart` (board kept on loss), `board_screen.dart` | `room_client_test`, `board_screen_test`; T10 |
| FR-7 | `board_screen.dart` (color controls), `colors.dart` (names) | `board_screen_test`; T10 |
| FR-8 | `strokes.dart` (`admittedBoard`), `room_client.dart` (welcome) | `strokes_test`, `room_client_test`; T10 |
| FR-9 | `strokes.dart` (selection copied at press), `room_client.dart` | `strokes_test`; T10 |
| FR-10 | protocol (`color` on `start`), `board_screen.dart` | `room.test.ts`, `board_screen_test`; `check-deployed`; T10 |
| FR-11 | `board_screen.dart` (width controls) | `board_screen_test`; T10 |
| FR-12 | `strokes.dart` (`admittedBoard`), `room_client.dart` | `strokes_test`, `room_client_test`; T10 |
| FR-13 | `strokes.dart`, `room_client.dart` | `strokes_test`; T10 |
| FR-14 | protocol (`width`), `board_screen.dart` | `room.test.ts`, `board_screen_test`; `check-deployed`; T10 |
| FR-15 | `stroke_outbox.dart`, `room_client.dart`, `index.ts` (forwarding) | `stroke_outbox_test`, `room_client_test`, `room.test.ts`; `check-deployed`; NFR-1 run |
| FR-16 | `stroke_outbox.dart`, `strokes.dart` (end queued), `index.ts` | `stroke_outbox_test`, `room_client_test`, `room.test.ts`; `check-deployed` |
| FR-17 | `strokes.dart` (`applyStrokeMessage`), `room_client.dart`, `board_screen.dart` | `strokes_test`, `room_client_test`; T10 |
| FR-18 | `index.ts` (numbering), `strokes.dart` (order, `accepted`) | `strokes_test` (P3 order test), `room.test.ts`; `check-deployed`; T10 |
| FR-19 | `index.ts` (board on join), `strokes.dart` | `room.test.ts`, `strokes_test`, `room_client_test`; `check-deployed`; T10 |
| FR-20 | `index.ts` (`remove` → `finish`) | `room.test.ts`; `check-deployed` |
| FR-21 | `index.ts` (memory, D2; cleared when empty) | `room.test.ts`; `check-deployed`; T10 |
| FR-22 | `strokes.dart` (end at 500), `logic.ts` (`strokeDecision`) | `strokes_test`, `logic.test.ts`; `check-deployed` |
| FR-23 | `strokes.dart` (`pressStroke`), `board_screen.dart` (notice) | `strokes_test`, `board_screen_test` |
| FR-24 | `strokes.dart` (`refused`), `room_client.dart`, `board_screen.dart` | `strokes_test`, `room_client_test`, `board_screen_test`; `check-deployed` (server side) |
| FR-25 | `logic.ts` (`parseClientMessage`, `strokeDecision`), `index.ts` | `logic.test.ts`, `room.test.ts`; `check-deployed` |
| FR-26 | `logic.ts`, `index.ts` | `logic.test.ts`, `room.test.ts`; `check-deployed` |
| FR-27 | `index.ts` (second window, `remove`), `room_client.dart` (existing `onDone`) | `room.test.ts`, `room_client_test`; `check-deployed` |
| FR-28 | `strokes.dart` (`drawing` null until a new press) | `strokes_test`, `board_screen_test`; T10 |
| NFR-1 | `main.dart` (`point`, `point-shown`), `measure.mjs` | `measure.test.mjs`; `measure.yml` run (T10) |
| NFR-2 | `index.ts` (D5), `board_screen.dart` (D7), `main.dart` (`board`), `measure.mjs` (seeding) | `measure.test.mjs`; `measure.yml` run (T10) |
| NFR-3 | `board_screen.dart` (controls, notice), `colors.dart` | `board_screen_test`, `repo.test.ts` (common check) |
| NFR-4 | `board_screen.dart` (D7), `measure.mjs` (cursor latency in the seeded room) | `measure.yml` run; spec 001's other checks: `check-deployed` 001 lines, spec 001 NFR-2 in `measure.mjs`, NFR-3 tests, Free plan, three browsers and CI in T10 |

## Order of work
Each step leaves the common check green.
1. Protocol and server pure logic (T1).
2. `Room` on the standard WebSocket API, no behaviour change (T2); then strokes in the `Room` (T3).
3. Client pure logic: board (T4), outbox (T5); `RoomClient` (T6).
4. Board screen: strokes, drawing and wiring, first local run (T7); controls and notice (T8).
5. Measurement and deployed-check tools, local runs (T9).
6. Deploy and measure from the runner, manual acceptance, docs (T10).

## Open questions
- [RESOLVED 2026-12-02: (a), by the user: "deploy" and "measure" run on `spec/002-freehand-strokes` from the Actions tab; the user merges to `main` after validation.] **Q1. Where the deployed acceptance runs.** `deploy.yml` and `measure.yml` are on `main`, so they can be started on any branch from the Actions tab ("Use workflow from"); either way they deploy to the one production Worker. Options: **(a, suggested)** run "deploy" and then "measure" on `spec/002-freehand-strokes`; the public address serves the branch during acceptance; the user merges to `main` after validation (Phase 5), so `main` only ever holds accepted work, and no redeploy is needed since the merged code is the same. (b) Merge the branch to `main` first, then deploy and measure on `main`, as in spec 001; any fix found in acceptance goes to `main` too. A separate staging Worker is not an option at $0 without more setup (preview URLs don't support Durable Objects; a second Worker needs its own config and token scope). Tasks are written for (a); with (b), T10's first **[USER]** step becomes "merge to `main` and push".

Spec 001 backlog items (unused `cupertino_icons`, the FR-7 socket-after-deadline edge, reserved `/ws/` paths, the widget contrast test, stale docs) are not needed by this plan and are not bundled.

Risks the implementer checks early (no spec impact): that a Durable Object with standard (non-hibernatable) WebSockets stays in memory while they are open, from the current Durable Objects docs, quoted with the URL (T2; if not, stop and report); whether the runtime replies to a client's close frame by itself at this `compatibility_date` or `remove()` must call `ws.close()` (T2); the Free plan's Durable Objects CPU limit per event against a 500-stroke join (T3; if it may be exceeded, report before T9); that `Picture.toImageSync` works in the web build (CanvasKit) (T7; if not, stop and report); that Flutter web keeps delivering moves and the release when the pointer leaves the browser window while pressed (T7; if not, report the behaviour); the local `mouse.move` slowdown in `measure.mjs` (T9; `bringToFront()` first, D11); that seeding at about 16 messages a second per socket never trips FR-27 from the runner (T9 locally, T10 on the runner; the tool fails with a clear message if a seeder is closed).
