# Plan 003 — Eraser
Implements: `specs/003-eraser/spec.md` (approved 2026-12-05).
Status: approved (2026-12-06); changed 2026-12-06 (D9's grid stroke shape and the erase run's joins, D11), approved by the user

Builds on spec 001's and spec 002's code and plans (decisions cited as 001-Dx and 002-Dx). Spec 001's and spec 002's behaviour stays as their specs say, except where spec 003's Context changes it (the stroke-limit notice, the 500-stroke count, a press while erasing). No new file and no new dependency: every change is to an existing file.

## Needs approval
Approving this plan approves the following. Each has a suggested default; say so at approval to change any.

1. **Protocol change** (data format, P7; D1, D2): a new message type `erase` (client → server and server → others) with a new field `strokes` (an array of stroke identities); the `stroke` field's meaning changes from "the stroke's number, 0..n−1" to "the stroke's identity", and its range from 0–499 to 0–9007199254740991 (`Number.MAX_SAFE_INTEGER`). Identities are still given in acceptance order from 0, but erasing leaves gaps and a room can give more than 500 of them; one is never given twice while the room exists. Every other message is unchanged. Regenerated `lib/protocol.g.dart` and `server/src/protocol.ts` (`npm run gen`, 001-D2), drift test unchanged.
2. **Spec 002 client rules that change with the identities** (D3, D4): a server `start` is taken when its identity is greater than the last numbered stroke's (was: equal to the count of numbered strokes); `points`/`end`/`erase` find strokes by identity, not by position; `accepted`/`refused` are matched to the tab's own strokes with a counter, so an own stroke erased before its answer is never mistaken for the next one. A few spec 002 test expectations change accordingly (listed in Testing).
3. **Removing strokes from the image cache by redrawing only the affected area** (D7, NFR-1, NFR-4): spec 002 D7's cache only grew; now it also drops erased strokes by clearing their bounds and redrawing only the cached strokes that overlap them. Ceiling: see open question Q1.
4. **Toolbar layout** (D8, Interface): the eraser control (40×40) right after Thick; while erasing, the three eraser size controls right after it, 64×64 each (the Large dot is 48 px across, plus its ring and focus outline). The stroke-limit notice stays where it is.
5. **Measurement and deployed checks** (D9, D10): `measure.mjs` seeds a second 500×500 room per run, laid out as a grid of separate strokes so one press can remove exactly one (stroke shape and joins changed 2026-12-06, D11; about 1,300 more of the 100,000 daily Durable Object requests and about 4 more minutes per run); new `?measure` console lines `erase` and `erased-shown`; spec 002's `point-shown` logging keyed by identity instead of position in the list. `check-deployed.mjs` gains `003 FR-x` lines in fresh rooms (one filled to 500 strokes, about 50 requests).
6. **Deployed acceptance from the branch** (suggested default, as spec 002's Q1 (a)): "deploy" and "measure" run on `spec/003-eraser` from the Actions tab; the user merges to `main` after validation.

## Protocol (P7)
`protocol/messages.schema.json` keeps one flat `Message`. `type` gains `erase`. New optional field `strokes`: array of integers, each 0–9007199254740991. `stroke` keeps its type, its range becomes 0–9007199254740991, and its description becomes "the stroke's identity".

| Message | Direction | Fields | Meaning | FR |
|---|---|---|---|---|
| `erase` | client → server | `strokes` (1–10 distinct identities) | Remove these strokes from the room's board. | FR-12, FR-20, FR-21 |
| `erase` | server → others | `strokes` (the ones this message actually removed, 1–10) | These strokes were erased. Not sent when it removed none. | FR-14, FR-17 |

Nothing goes back to the eraser for an `erase` (FR-17, FR-20). Spec 002's messages are unchanged in shape; `stroke` in `start`/`points`/`end`/`accepted` now carries the identity (D2). A well-formed stroke identity (spec Definitions, FR-20) is a JSON number that is an integer from 0 to 9007199254740991 inclusive (`Number.isSafeInteger(n) && n >= 0`; `1.0` counts as 1, `"1"` and `1.5` don't).

Size: an `erase` with 10 identities of 16 digits is about 200 bytes, under FR-12's 1024.

## Files and responsibilities
No new files.

| File | Responsibility | FR |
|---|---|---|
| `protocol/messages.schema.json`, `lib/protocol.g.dart`, `server/src/protocol.ts` | Type `erase`, field `strokes`, `stroke`'s range; regenerated (`npm run gen`). | P7, FR-12, FR-14, FR-20, FR-29 |
| `server/src/logic.ts` | `parseClientMessage` also accepts `erase`; constants `MAX_ERASE_STROKES = 10`, `MAX_STROKE_ID = Number.MAX_SAFE_INTEGER`. `strokeDecision` and `allowUpdate` unchanged. | FR-20, FR-29 |
| `server/src/index.ts` | `Room.strokes` becomes a `Map<identity, Stroke>` plus a `nextStroke` counter (D3); `erase` handling (rate window, finished strokes only, forward what was removed); the 500 count is `strokes.size`. | FR-14 to FR-18, FR-21, FR-22, FR-28, FR-29 |
| `server/test/logic.test.ts`, `server/test/room.test.ts` | New erase cases; spec 002 cases that read `strokes` by index read the map. | as above |
| `lib/strokes.dart` | Board: identities with gaps, `answered`, tool and eraser size, erase in progress; `applyStrokeMessage` for `erase`; `pressBoard`/`moveBoard`/`releaseBoard` dispatching to drawing or erasing; `withEraser`; `endErase`; `erasingGesture`; geometry `touches`, `strokeBounds`; `planCache`; notice rules FR-19, FR-31. | FR-2 to FR-10, FR-14, FR-16, FR-18, FR-19, FR-24 to FR-26, FR-29, FR-31, NFR-4 |
| `lib/stroke_outbox.dart` | Outbox items with removal sequence numbers; `queueStroke`, `queueRemovals`, `answerStart`; `nextStrokeSend` also sends `erase` messages, holds removals (FR-13), holds strokes behind earlier removals (FR-30) and reports FR-32's expiry. | FR-12, FR-13, FR-30, FR-32 |
| `lib/room_client.dart` | Pointer calls go through `pressBoard`/`moveBoard`/`releaseBoard`; removals and answers into the outbox; `toggleEraser`, `selectEraserSize`; FR-32 expiry → lost; loss also ends the erase. | FR-2 to FR-4, FR-7 to FR-9, FR-11 to FR-14, FR-22, FR-24, FR-30, FR-32 |
| `lib/board_screen.dart` | Eraser control and eraser size controls; "over the board for erasing" (the notice not excluded); the notice announced each time it appears; the image cache drops erased strokes by area (D7). | FR-1, FR-3 to FR-5, FR-7 to FR-9, FR-14, FR-19, FR-23, FR-25, FR-27, NFR-1, NFR-2, NFR-4 |
| `lib/main.dart` | Passes `client.toggleEraser`/`selectEraserSize`; `?measure` lines `erase`, `erased-shown`; `point-shown` keyed by identity. | NFR-1, NFR-4 |
| `test/strokes_test.dart`, `test/stroke_outbox_test.dart`, `test/room_client_test.dart`, `test/board_screen_test.dart` | New cases (Testing); the `BoardScreen` test helper gains the two new callbacks. | see Testing |
| `tools/measure.mjs`, `tools/measure.test.mjs` | Grid seeding, the erase run, `003 NFR-1` and `003 NFR-4` after spec 002's results. | NFR-1, NFR-4 |
| `tools/check-deployed.mjs` | `003 FR-x` server checks after spec 002's. | FR-14, FR-15, FR-17, FR-18, FR-20, FR-21, FR-29 |
| `MEMORY.md`, `CLAUDE.md` (last task) | Decision rows, current state. | — |

Unchanged: `ci.yml`, `deploy.yml`, `measure.yml` (they already run the tools), `wrangler.jsonc`, `package.json`, `pubspec.yaml`, `lib/room_state.dart`, `lib/throttle.dart`, `lib/colors.dart` (no new colors, D8).

## Pure functions
Time is a parameter (`nowMs`, a monotonic millisecond clock, P8).

Dart, `lib/strokes.dart` (existing functions keep their signatures unless listed):
- `Board` gains `int answered` (own strokes answered so far: the next `accepted`/`refused` is for the own stroke with `local == answered`, D4), `bool erasing` (the tool), `double eraser` (the selected hit distance, 4, 12 or 24), `({Offset at, double hit})? erase` (the erase in progress: the eraser path's last position and its hit distance). `strokes` stays in paint order: numbered strokes by ascending identity (gaps allowed), then the own unanswered strokes, oldest first.
- Constants `eraserHits = [4.0, 12.0, 24.0]` (Small, Medium, Large), `defaultEraserHit = 12.0`.
- `admittedBoard(int ownColor)` — also `erasing: false`, `eraser: 12`, `answered: 0`. FR-2, FR-24.
- `withSelection(Board b, {int? color, double? width})` — also selects drawing. FR-4.
- `Board withEraser(Board b, {bool? erasing, double? hit})` — the eraser control (`erasing: !b.erasing`) and the size controls; an erase in progress keeps its own `hit`. FR-3, FR-4, FR-25.
- `applyStrokeMessage(Board b, Message m)` — new rules for `start`, `points`, `end`, `accepted`, `refused`, `erase` (Algorithm). FR-14, FR-16, FR-18, FR-19, FR-28, FR-29.
- `typedef BoardStep = ({Board board, List<Message> send, List<Stroke> removed})`.
- `BoardStep pressBoard(Board b, Offset p, int nowMs)`, `BoardStep moveBoard(Board b, Offset? p, int nowMs)`, `BoardStep releaseBoard(Board b, Offset? p, int nowMs)` — `p` null when not over the board (for the gesture's tool, `erasingGesture`); press dispatches on the tool, move and release on what is in progress; `removed` lists the strokes an erase removed, in removal order. Spec 002's `pressStroke`/`moveStroke`/`releaseStroke` stay as the drawing half. FR-5 to FR-10, FR-19, FR-25, FR-26, FR-31.
- `Board endErase(Board b)` — the erase in progress ends (connection lost, FR-32). FR-9.
- `bool erasingGesture(Board b)` — `b.erase != null || (b.drawing == null && b.erasing)`: the current or next gesture erases, so "over the board for erasing" applies. Definitions.
- `bool touches(Offset a, Offset b, double hit, Stroke s)` — the segment a–b (a point when a == b) comes within `hit + s.width / 2` of the stroke's centre line (its single point for a one-point stroke), inclusive. Definitions: touches; FR-26.
- `Rect strokeBounds(Stroke s)` — the bounding box of its points, inflated by `s.width / 2`. NFR-4 (D7).
- `({List<int> removed, int kept})? planCache(List<int> cached, List<int> prefix)` — the identities in the image cache and in the board's finished prefix, both in paint order: null if the cache must be rebuilt; else the cached identities no longer in the prefix, and how many leading prefix strokes the cache already holds (the rest are added). NFR-4 (D7).

Dart, `lib/stroke_outbox.dart` (D5):
- `typedef OutboxItem = ({Message message, int seq, int? local})` — a `start`/`points`/`end` (seq = its "wait": removals with a smaller seq go first, FR-30; `local` on a `start`) or an `erase` naming one stroke (seq = the removal's own number).
- `typedef StrokeOutbox = ({List<OutboxItem> queue, List<({int local, int seq})> held, Map<int, int> startSentMs, int nextSeq, int? lastSentMs})` — `held`: removals of own unanswered strokes (FR-13); `startSentMs`: when each own unanswered start was sent, by `local` (FR-32).
- `StrokeOutbox queueStroke(StrokeOutbox o, List<Message> send, int? local)` — appends stroke messages with `seq = o.nextSeq`. FR-30.
- `StrokeOutbox queueRemovals(StrokeOutbox o, List<Stroke> removed)` — each removal gets `seq = nextSeq++`: an own unanswered stroke (`local != null && number == null`) is held; any other is appended as an `erase` item. FR-12, FR-13.
- `StrokeOutbox answerStart(StrokeOutbox o, int local, int? number)` — `accepted` (number) or `refused` (null) for own stroke `local`: forgets its send time; a held removal of it is appended as an `erase` item with its original seq (accepted) or dropped (refused). FR-13.
- `nextStrokeSend(StrokeOutbox o, int nowMs)` now returns `({StrokeOutbox outbox, Message? send, int? wakeAtMs, bool expired})`. FR-12, FR-13, FR-15, FR-16, FR-30, FR-32.
- Constants `maxErasePerSend = 10`, `answerTimeoutMs = 5000`.

TypeScript, `server/src/logic.ts`:
- `parseClientMessage(raw)` — also returns `{type: "erase", strokes}`: keys exactly `type,strokes`; `strokes` an array of 1–10 well-formed identities, no duplicates; 1024-byte limit as before. FR-20.

Tools, `tools/measure.mjs`:
- `gridStrokeMessages(i): string[]` and `gridCenter(i): {x, y}` — seeded stroke `i` (0–499) for the erase run: its own cell of a 25 × 20 grid (48 × 32 px cells from board position (20, 20)), 500 points on an elliptical spiral centred in the cell (D11: 5 laps of 100 points, semi-axes shrinking from 16 × 8 to 8 × 4 px, so inside a 32 × 16 px box), color `i % 10` and width `[2, 4, 8][i % 3]` as spec 002's seeding, one-decimal coordinates, `points` messages of at most 10 points, each ≤ 1024 bytes; `gridCenter` is the cell's centre (the spiral's centre, where the run presses). NFR-1, NFR-4.
- `matchByStroke(from, to): number[]` — for each `from` line, the time to the first `to` line with the same identity at or after it. NFR-1, NFR-4.

## Algorithm
**Room** (`server/src/index.ts`, D2, D3):

    strokes: Map<identity, {color, width, points, json}>   insertion order = identity order = stacking order
    nextStroke = 0                                        reset with strokes when the room empties (FR-21 of 002)

    fetch (join): as before, iterating the map (002 FR-19); finished ones as stored json + end(id)
    start  -> strokeDecision({drawingPoints, strokes: strokes.size}, m)      FR-18 (count on the board)
              ... id = nextStroke++; strokes.set(id, …); p.drawing = id; accepted(id) to the sender; start(id, …) to the others
    points/end -> as before, with strokes.get(p.drawing)
    erase  -> (parseClientMessage already discarded malformed ones: FR-20)
              w = allowUpdate(p.strokeWindow, now); if !w: remove(ws); return        FR-21 (not applied)
              p.strokeWindow = w
              gone = m.strokes.filter(id => strokes.get(id)?.json != null)            FR-17: unknown, erased, in progress ignored
              for id of gone: strokes.delete(id)                                      FR-14, FR-15
              if gone.length: to the others erase(gone)                               FR-14; nothing back to the sender (FR-17)

Remaining strokes keep their identities, so the map's order is unchanged (FR-16). An identity is never reused: `nextStroke` only grows while anyone is in the room (FR-29; reaching 2^53 would take about 950,000 years at 300 starts a second, so no guard).

**Client board** (`applyStrokeMessage`, D4):

    last = identity of the last numbered stroke (−1 if none); own = the stroke with local == answered, if on the board
    start(n, …)   n > last                       -> insert as numbered, after the numbered ones
    points(n, ps) numbered stroke n, not done    -> append
    end(n)        numbered stroke n              -> done
    accepted(n)   answered < nextLocal:          answered + 1; if own is on the board and n > last: own.number = n
    refused       answered < nextLocal:          answered + 1; if own is on the board: remove it, drawing = null if it was in progress;
                                                 notice = true (also when own was already erased: FR-13's edge case, 002 FR-24)
    erase(ns)     remove the numbered strokes whose identity is in ns; if any removed and notice and count < 500: notice = false   FR-14, FR-19
    otherwise     unchanged

The server answers starts in the order it receives them, and own starts are sent in the order they were started (FR-30 keeps the order), with locals 0, 1, 2, … from admission, so `local == answered` is always the stroke being answered, whether or not it is still on the board.

**Gestures** (`pressBoard`/`moveBoard`/`releaseBoard`):

    press(p):    drawing != null or erase != null -> unchanged (a second finger; FR-6)
                 !erasing -> pressStroke(p) (002), which now also sets notice = false when it starts a stroke   FR-31
                 erasing  -> erase = (at: p, hit: eraser); along(p, p)                                         FR-5, FR-7, FR-25
    move(p):     drawing != null -> moveStroke(p)                                                              FR-6
                 erase != null:  p == null -> erase = null (ended; FR-9)  else along(erase.at, p); erase.at = p     FR-8
    release(p):  drawing != null -> releaseStroke(p);  erase != null -> erase = null                          FR-9
    along(a, p): removed = strokes s where s.done and touches(a, p, erase.hit, s), in board order              FR-8, FR-10, FR-26
                 strokes -= removed; if removed nonempty and notice and count < 500: notice = false            FR-19

The release position adds nothing to the eraser path (the path is the press plus pointer movements, Definitions). A move with the button released and `erase` null does nothing, so coming back over the board after an erase ended erases nothing until a new press (FR-9).

**touches** (D6): with r = hit + width / 2 and A–B the eraser segment, a one-point stroke is touched when the squared distance from its point to A–B is ≤ r²; otherwise, for each stroke segment P–Q: skip it when both P and Q lie more than r to one side of A–B's bounding box (four comparisons); else touched when the squared segment-to-segment distance ≤ r² (0 if they cross, else the least of the four point-to-segment distances). Inclusive, so a stroke exactly at the hit distance is touched.

**Outbox** (`nextStrokeSend`, D5):

    expired = some held h has startSentMs[h.local] and now − startSentMs[h.local] ≥ 5000        FR-32
    if expired: return expired (RoomClient ends the connection)
    deadline = least startSentMs[h.local] + 5000 over held h whose start was sent (null if none)
    pending  = seqs of held removals and of erase items in the queue
    sendable(item) = item is erase, or no pending seq is smaller than item.seq                    FR-30
    nothing sendable                         -> wake at deadline
    lastSentMs != null and now − lastSentMs < 50 -> wake at min(lastSentMs + 50, deadline)         002 FR-15
    first sendable item:
      erase       -> it and the following sendable erase items, up to 10, until a sendable stroke message -> erase(numbers)   FR-12
      start       -> alone; startSentMs[local] = now
      end         -> alone
      points      -> merged with the following sendable points items, ≤ 10 points (as in 002)
    remove the taken items; lastSentMs = now; wake at min(now + 50 if the queue is not empty, deadline)

A stroke started while removals are pending gets a seq above theirs, so its start, points and end are skipped until those removals are sent or dropped, while later removals and the removals it waits for pass it (FR-30); once a stroke message is blocked, every later one is (seqs only grow), so held strokes go out in the order they were started. Otherwise the queue is first in, first out: a removal released by `accepted` is appended behind its own stroke's `end`, so the server always has the finished stroke first (FR-13), and every send follows the previous one by exactly 50 ms while anything is sendable, which meets both 002 FR-16's "first send ≤ 50 ms after the end" and FR-12's "≤ 50 ms after the later of the removal and the previous send". After the last blocking removal goes out, the held stroke's first send goes at the next 50 ms wake; after a refusal drops it, RoomClient pumps at once (FR-30's 50 ms).

**RoomClient** additions:

    strokeDown/strokeMove/strokeUp(p): unless Connected, ignored (FR-11)
        step = pressBoard/moveBoard/releaseBoard(board, p, now); board = step.board
        outbox = queueRemovals(queueStroke(outbox, step.send, step.board.drawing), step.removed); pump()
    toggleEraser() / selectEraserSize(hit): unless Connected, ignored; board = withEraser(…)          FR-3, FR-25
    accepted/refused while Connected: local = board.answered; board = applyStrokeMessage(board, m)
        outbox = answerStart(outbox, local, accepted ? m.stroke : null); pump()                    FR-13
    erase while Connected: board = applyStrokeMessage(board, m)                                       FR-14
    pump(): r = nextStrokeSend(outbox, now); if r.expired: lost() and stop; else send r.send; timer at r.wakeAtMs   FR-32
    shutdown (lost, room full, FR-32): also board = endErase(board); outbox emptied as before            FR-9, FR-22

FR-32's `lost()` is spec 001's path: Disconnected at once, cursors hidden, socket closed, stroke ended (002 FR-3), erase ended; nothing in the outbox is ever sent (FR-22, the widened P4 exception).

**Painting** (`_Strokes`, D7):

    prefix = finishedPrefix strokes; ids = their identities
    if the size or dpr changed: drop the cache
    plan = planCache(cache.ids, ids) ?? (drop the cache; removed: [], kept: 0)
    if plan.removed or ids.length > plan.kept:
      record: the old image
        if plan.removed: region = union of cache.bounds[id] for removed, plus 1 px, rounded out to whole device pixels
                         clip to region (no anti-aliasing); clear it; draw the kept prefix strokes whose bounds overlap region, in order
        draw prefix[plan.kept ..] (cache.bounds[id] = strokeBounds + 1 px for each)
      cache.image = toImageSync(size × dpr); forget removed ids
    draw cache.image; then the strokes after the prefix as paths (002)

`planCache`: drop from `cached` the ids not in `prefix` (removed); if what remains equals the first `kept` ids of `prefix`, return `(removed, kept)`, else null. With identities given in increasing order and only finished strokes cached, it is null only for a cache that no longer matches (a resize already drops it), so in practice every change is an append, a removal or both. `cache.bounds` (a `Map<int, Rect>` in cache order) also remembers the bounds of strokes no longer on the board until they are cleared.

## Interface
Inside the board area, while the tab shows Connected (spec 002's toolbar at (8, 8), plus):
- **Eraser control**, right after Thick, 40×40 like the others: an eraser glyph in `statusForeground` (an outlined 18×10 px rectangle turned 45°, its lower third filled). Selected (erasing): the 2 px `statusForeground` ring of the width controls (radius 15). Keyboard focus: the same square outline. Semantics: button "Eraser", `selected` = erasing, not in a mutually exclusive group (a toggle). FR-1, FR-3, FR-4, NFR-2.
- **Eraser size controls**, only while erasing, right after the eraser control, top-aligned with the toolbar, 64×64 each: a filled `statusForeground` dot of diameter 8, 24 and 48 px. Selected: a 2 px `statusForeground` ring, radius 15 for Small and Medium, 27 for Large (2 px clear of the dot). Focus: the square outline 1–3 px inside the 64 px edge (1 px clear of the Large ring). Semantics: buttons "Small eraser", "Medium eraser", "Large eraser", `selected`, in a mutually exclusive group. FR-23, FR-27, NFR-2.
- Layout: the 14 controls of 40 px (10 colors, 3 widths, eraser) in one opaque white row (as today, now 560×40), the size controls in a second opaque white row (192×64) beside it; each row is one excluded rectangle, so the union of the excluded rectangles is exactly the controls (spec 002 Definitions). The toolbar is about 760 px wide while erasing; narrower windows clip it, as today.
- **Over the board for erasing:** pointer positions are tested with `overBoard` against the two toolbar rows, plus the notice unless `erasingGesture(board)` (the notice counts as over the board for an erase, Q20).
- **Stroke-limit notice:** unchanged in place and look (8, 56: beside the size controls, not under them); hidden when `board.notice` is false; announced with `sendAnnouncement` each time it goes from hidden to shown (FR-19), including when already shown at the first build.
- The color and width controls keep showing their selection while erasing (FR-5).

## Decisions
| # | Decision | Why | Rejected |
|---|---|---|---|
| D1 | One new message type, `erase` with `strokes`, in both directions; the server forwards only the identities it removed and sends nothing back to the eraser. | The smallest addition: the eraser already removed them (P2), and the others need only what changed. Forwarding only what was removed keeps "nothing changes on the others' boards" for ignored names (FR-17) without a client rule. | A server echo or acknowledgement (nothing in the spec needs it); separate `erased` server type (same fields, a second name for the same thing). |
| D2 | A stroke's identity is the server's acceptance counter, kept in the existing `stroke` field: 0, 1, 2, … in acceptance order, never reused while the room exists, reset only when the room ends. Range 0..2^53−1. | Keeps spec 002's single total order (002-D3, FR-18) and every message shape; only the range and the "no gaps" assumption change. 2^53−1 is the largest integer both JavaScript and Dart-on-the-web represent exactly. Resetting with the room is safe: no connection outlives it, so no late message can name an old identity. | Reusing numbers 0..499 (a late erase could remove another stroke, FR-29); random or client-made IDs (bigger messages, plus a separate order field for stacking); never resetting (needs storage across room lives for no gain). |
| D3 | The Room keeps strokes in a `Map<identity, Stroke>`; the count is its size. | JavaScript maps iterate in insertion order, which is identity order, so joins and stacking stay as they are; deletion by identity is O(1). | An array with tombstones (the count and the join need skipping); re-indexing an array (would change identities). |
| D4 | The client board numbers strokes by identity with gaps, finds them by identity, and matches `accepted`/`refused` to own strokes with an `answered` counter. | Spec 002's "oldest unanswered stroke on the board" breaks once an own stroke can be erased before its answer: the answer would go to the next one. A counter works because answers come in start order (002-D3) and own starts are sent in start order (FR-30). Linear lookups over ≤ 500 strokes are cheap next to the list copies the board already makes. | Keeping erased own strokes on the board as hidden tombstones (every paint, count and hit test must skip them); a map by identity (the board is an ordered list for painting anyway). |
| D5 | One first-in-first-out outbox for stroke and erase sends; each item carries a removal sequence number; held removals and own starts' send times live in the outbox; strokes started while removals are pending are skipped until those removals go or are dropped; `nextStrokeSend` reports FR-32's expiry. | FR-12, FR-13, FR-30 and FR-32 are all about the order and timing of the same sends, so one pure function decides them with one timer. First-in-first-out keeps 002 FR-16's and FR-12's 50 ms bounds together (a removal made after a stroke's end goes after its remaining points). | A separate erase queue with priority (a removal made just after a release would delay the stroke's remaining points past 002 FR-16's 50 ms); holding removals in the board (the board would need the outbox's send times and spacing); a separate FR-32 timer in RoomClient (logic outside the pure function). |
| D6 | Hit testing scans every finished stroke's segments with a four-comparison bounding-box reject per segment, then exact segment distance; no spatial index. | A press over a full 500×500 board is about 250,000 cheap comparisons (a few ms even without a GPU), well inside NFR-4's 100 ms; exact distances give the inclusive boundary (FR-26). P6. Marked as a `ponytail:` ceiling in the code. | A grid or R-tree index (MEMORY.md's suggestion: more code and its own tests, not needed by any target); per-stroke bounding boxes kept on the board (another field to keep in step). |
| D7 | The image cache drops erased strokes by clearing their bounds (rounded out to whole device pixels, no anti-aliased clip) and redrawing, inside that area only, the cached strokes whose bounds overlap it; the cache keeps each stroke's bounds so removed ones can still be cleared. | On the GPU-less reference computer a full redraw is about 4.7 s (002-D7, MEMORY.md 2026-12-05), far over NFR-4's 100 ms and NFR-1's 250 ms. A removal then costs one image copy plus only the overlapping strokes. Clearing whole device pixels and redrawing everything that touches them leaves no seams. | Rebuilding the whole cache on every removal (seconds per erase on the runner); one image per stroke (500 image draws every frame); no cache (every frame rasterizes 250,000 points, 002-D7); tiles (same redraw cost for strokes that cross tiles, more code). |
| D8 | The tool, the eraser size and the erase in progress live in `Board`, next to the stroke color and width; the eraser glyph and dots are painted, no icon font; no new colors. | The selection already lives there (002-D9), and the gestures need it in one pure state. `statusForeground` on white is already tested at about 16:1 (≥ 3:1 for NFR-2). Painting avoids depending on the Material icon font. | A separate tool notifier (two states to keep in step); an icon from a font. |
| D9 | The erase measurement seeds its own 500×500 room laid out as a grid of separate strokes (each a 500-point spiral in its own cell, D11), presses each target's centre with the default Medium eraser, and times by identity: `erase` in the erasing tab when the press removes a stroke, `erased-shown` in each tab after the first frame without it. Spec 002's room and measurements are unchanged. | NFR-1 and NFR-4 need presses that remove exactly one stroke; spec 002's seeded strokes cross the whole board, so any press there removes dozens. The cell's clearance (32 px horizontally and 24 px vertically from a target's centre to the nearest point of a neighbour's 32 × 16 px box) exceeds Medium's reach (12 + 4); each stroke's bounds (box + width / 2 + 1 px, at most 42 × 26 px) stay inside its 48 × 32 px cell, so D7 redraws no neighbour. Keeping 002's room as is keeps its NFR-2 and NFR-4 comparable with earlier runs (NFR-3). | Reusing 002's seeded room (no press removes only one stroke); changing 002's seeding for all measurements (its NFR-2 numbers would no longer compare); erasing in the tab's own strokes (NFR-1 and NFR-4 are about another participant's strokes, Q19). |
| D10 | `check-deployed.mjs` gains `003 FR-x` checks in fresh rooms after the spec 002 checks, including one room filled to 500 one-point strokes for FR-18. | Evidence against the deployed system for the server FRs from the runner, with no workflow change (002-D12). | A separate tool or workflow step. |
| D11 | (Changed 2026-12-06.) **Grid stroke shape:** stroke `i`'s point `j` (0–499) is at the cell's centre plus ((16 − 8s)·cos θ, (8 − 4s)·sin θ) with s = j / 499 and θ = 2πj / 100, rounded to one decimal: an elliptical spiral of 5 laps inside a 32 × 16 px box, consecutive points about 0.25–1 px apart, each turning about 3.6° (no reversals), its inner lap within 4 px of the centre (so the press there touches it). **Joins:** the two measuring tabs join after seeding, one at a time (B opens once A shows the full board), while a seeder still holds the room; each join is timed from the Connected frame to the frame showing every point (spec 002 NFR-2's lines) and printed as `003 join A: <ms>` / `003 join B: <ms>`; if a tab leaves Connected or doesn't show the full board within 30 s, the run prints `FAIL 003: tab <A/B> <status> while joining the grid room after <ms> ms (last board line …)`, exits 1 and makes no press. | The first shape (500 points zigzagging in a 24 × 8 px box: about 500 sharp reversals with round joins) made a join of the grid room take ~14.8 s without a GPU locally and roughly 3× that on the runner, past the server's 15 s pong limit (spec 001 FR-15/FR-25, met as written: a joining tab answers its first ping only after processing the whole board), so both tabs were removed before any press (diagnosis 2026-12-06). The spiral has no reversals and about 290 px of path, less than spec 002's straight seeded strokes (about 1,430 px), so its join should cost no more than 002's room (~1.6 s locally, ~4.7 s on the runner), well under 15 s. Kept: 500 strokes × 500 points (NFR-1, NFR-4), ≤ 1024-byte messages, one Medium press removing exactly one stroke (D9's clearance). Joining after seeding is the case NFR-1 describes (a room that already holds 500 strokes) and the path spec 002 NFR-4 already uses on the runner; one at a time avoids the contention that took two simultaneous joins to ~25–27 s. | Keeping the zigzag and spreading the cache work over frames so a joining tab keeps answering pings (the real fix for slow devices; MEMORY.md backlog, a later spec); joining before seeding (what T7's probe did: never trips the limit, but leaves the grid room's join untested and a tab that would be removed unnoticed); waves with a few px between points (500 points a few px apart is over 1,000 px of path, which can't fit in 500 separate cells on a 1280 × 720 board without strokes overlapping, so presses would remove several); fewer points per stroke (NFR-1 and NFR-4 require 500 × 500); joining both tabs at once (as 002 NFR-4: about twice the main-thread time per join). |

## Free-tier check (P12, spec NFR-3 → spec 001 NFR-4)
- **Requests:** an erase message counts toward the same 20 sends a second per tab as strokes (FR-12) and the same 30 a second on the server (FR-21), so a participant's worst-case traffic is unchanged: 20 stroke-or-erase plus 20 cursor messages a second, 2 Durable Object requests a second. A room can now take more than 500 strokes over its life (spec Context), but traffic is bounded per participant per second, not per room, so the daily estimate of 002's free-tier check stands (about 13.9 hours of continuous drawing a day on the whole service). Each `measure` run: about 2,800 requests (two seeded rooms); `check-deployed`'s 003 part about 60.
- **Memory:** still at most 500 strokes on a room's board (FR-18), so 002's 3.5 MB per full room holds; erased strokes are freed. The identity counter is one number.
- **SQLite, duration, CPU per event:** unchanged; an `erase` is one parse, up to 10 map lookups and up to 9 sends, far under 10 ms.

## Testing strategy
Runner: `flutter test` and `npm test` (vitest `workers` and `node` projects). Every logic task writes its tests first.

| Test file | Covers | Spec edge cases included |
|---|---|---|
| `server/test/logic.test.ts` | `parseClientMessage` accepts `erase` with 1 and 10 identities, 0 and 9007199254740991, `1.0`; rejects 0 or 11 identities, a duplicate, −1, 1.5, `"1"`, 9007199254740992, `null`, extra or missing keys, `strokes` not an array, 1025 bytes. Spec 002's cases unchanged. FR-20, FR-29 | Malformed and oversized erase messages, identities out of range. |
| `server/test/room.test.ts` | Spec 001 and 002 scenarios unchanged in what they assert (reads of `strokes` go through the map). New: an erase removes a finished stroke and the others get `erase` with exactly the removed identities, the eraser gets nothing; a joiner after it never gets the stroke; anyone can erase anyone's stroke; remaining strokes keep their identities and join order; ignored names (never given, already erased, in progress, refused) are not forwarded, the rest are, nothing back, socket open; two participants erase the same stroke: the second's forward is empty and not sent; at 500 strokes a start is refused, one erase, then a start is accepted with identity 500 (not reused); a repeated erase message after new strokes removes nothing; each FR-20 kind discarded, socket open, not counted for FR-27; erase messages count toward FR-27 with stroke messages, the 31st within 1 s closes the socket and is not applied (the others keep the stroke); everyone leaves → identities start at 0 again. FR-14 to FR-18, FR-21, FR-22, FR-28, FR-29 | Two erasers at once; late or repeated erase; full room freed; flood with erases; erase of a stroke in progress. |
| `test/strokes_test.dart` | Spec 002 cases, with these expectations changed by FR-29/D4: a `start` with an identity above the last is taken (gaps), one at or below it is ignored; `accepted`/`refused` follow `answered`. New: `erase` from the server removes by identity and keeps the order, hides the notice only below 500; `accepted` for an own stroke already erased changes nothing on the board but advances `answered`, and the next `accepted` goes to the next own stroke; `refused` for an erased own stroke shows the notice; `admittedBoard` selects drawing and 12; `withSelection` selects drawing; `withEraser` toggles and sets the size; a press while erasing removes every finished stroke it touches (stacked ones too), never an in-progress one, never shows the notice, starts nothing; a drag joins positions with segments (a fast move between two strokes erases both); each size's reach, inclusive at exactly 4, 12, 24 (+ width/2), not at 0.1 more; an erase keeps its size when the size changes mid-erase; moving off the board ends the erase and moving back with the button held erases nothing; a stroke that finishes under an already-passed part stays; tool change mid-stroke or mid-erase continues the gesture; a second press during a gesture is ignored; own erase hides the notice below 500 and not at 500; starting a stroke hides the notice (FR-31); `touches` for a one-point stroke, parallel, crossing and degenerate segments; `strokeBounds`; `planCache` for append, removal, both, and mismatch; `erasingGesture`. **P3 order test (P9), extended:** the test Room model gives identities, applies erases (finished only, ignoring the rest) and forwards what it removed; 300 random interleavings with two drawers who also erase (each other's, their own, the same stroke at once), an observer and a late joiner: every board ends equal to the server's strokes in identity order. FR-2 to FR-10, FR-14, FR-16, FR-18, FR-19, FR-24 to FR-26, FR-28, FR-29, FR-31 | Press on empty area; exactly at the hit distance; stacked strokes; fast drag; each size; erase another's stroke; same stroke erased by two; erasing while another draws; passing over a stroke in progress; size change during an erase; switching tools; full room: erase hides the notice; refused start while others erase. |
| `test/stroke_outbox_test.dart` | Spec 002 cases adapted to `queueStroke` (assertions unchanged). New: removals go out as `erase` messages of ≤ 10 in removal order, sharing the 50 ms spacing with stroke sends, each ≤ 50 ms after the later of its removal and the previous send; 25 removals → 10, 10, 5; ≤ 1024 bytes with 10 identities of 9007199254740991; an own unanswered stroke's removal is held, released by `answerStart` behind the stroke's `end`, dropped on refusal; a stroke started while a removal is held sends nothing until it is released and sent (then ≤ 50 ms later) or dropped (then at once if the spacing allows); later removals pass a held stroke; two held strokes go out in start order; expiry at exactly 5000 ms after the held stroke's start was sent (4999 not), none while its start is unsent, a wake at the deadline; random interleavings: every message out once, in order per stroke, ≥ 50 ms apart, no stroke message ahead of a removal that was pending when it started. FR-12, FR-13, FR-30, FR-32 | Erase own stroke just after finishing it; full room erase then draw at once; a click while sends are held; a drag erasing many strokes (500 → last message ≥ 2.45 s after the first); no answer within 5 s. |
| `test/room_client_test.dart` | Spec 001/002 cases unchanged. New, with `fake_async`: drawing selected and size 12 on admission; eraser calls ignored unless Connected; an erase press removes the stroke from `board` at once and the wire gets `{"strokes":[n],"type":"erase"}`; nothing sent for a press that removes nothing; own stroke erased before `accepted`: the wire shows `start`, …, `end`, then `erase` only after `accepted`, and a stroke started meanwhile goes after it; `refused` for it: no `erase`, the notice shows; no answer 5 s after the start → Disconnected at once, cursors hidden, the held stroke never sent; a server `erase` removes the stroke; loss mid-erase ends it and keeps every removal on the board, sending nothing more. FR-2 to FR-4, FR-7 to FR-9, FR-11 to FR-14, FR-22, FR-24, FR-30, FR-32 | Reload/loss with removals waiting or held; Disconnected tab: pressing erases nothing. |
| `test/board_screen_test.dart` | Spec 001/002 cases unchanged except the notice is now announced each time it appears. New: the eraser control after Thick (position, glyph, semantics "Eraser", selected = erasing, Tab order 14th, Enter/Space toggle); the size controls only while erasing and Connected, after it, 64 px, dots of 8/24/48 px, ring on Medium at first, names, exclusive group, Tab order, Enter/Space select; colors and widths keep their ring while erasing; pressing a control never erases; while erasing, a press on the notice calls `onStrokeDown`, while drawing it doesn't; moving onto a control during an erase calls `onStrokeMove(null)`; the notice announced again after hiding and reappearing; **cache:** after an erase the cache image has no pixels of the erased stroke, keeps the pixels of an overlapping stroke under and over it in the right order, and keeps strokes outside the area unchanged; no full rebuild on a removal (`planCache` not null). FR-1, FR-3 to FR-5, FR-7 to FR-9, FR-14, FR-19, FR-23, FR-25, FR-27, NFR-2, NFR-4 | Pressing controls while erasing; stroke under the notice; touch erase; Connecting/Disconnected tab: no eraser controls. |
| `server/test/repo.test.ts` | Unchanged: drift test over the new schema; `statusForeground` on `boardBackground` ≥ 3:1 already covers the glyph, dots, rings and outline (D8). NFR-2 | — |
| `tools/measure.test.mjs` | `parseLine` for `erase` and `erased-shown`; `gridStrokeMessages` (500 points in ≤ 10-point messages ≤ 1024 bytes, inside its 32×16 box, one decimal, no two consecutive points equal and no turn sharper than 45°: no reversals, D11); `gridCenter`; the clearance from each target's centre to every other stroke's points > 16 px, and its own stroke within 12 + width / 2 of it; each stroke's bounds inside its cell; `matchByStroke`. NFR-1, NFR-4 | — |

Not automated (checked by hand in the last task): erasing in real browsers on the public address in Chrome, Edge and Firefox (completion criteria), the full-room scenario on the public address, touch (best effort). The server FRs on the deployed system by `check-deployed.mjs`; NFR-1 and NFR-4 by `measure.mjs` from the runner (001-D20); spec 001 and 002 measurements and checks re-run in the same tools (NFR-3).

## Principles check
- **P1** OK: no account; the app loads as before.
- **P2** OK with the widened temporary exception (erasing only while Connected, FR-11, recorded at spec approval). While Connected, own erases are applied to the board before anything is sent (Gestures), and NFR-4 measures it.
- **P3** OK: the server decides what is erased (finished strokes only), forwards only that, identities are unique, and the extended order test covers erases arriving in any order.
- **P4** OK with the recorded exceptions (spec 002's, plus exception 2 widened to FR-32). Erases name identities that are never reused (FR-29), and a tab's own erase never costs it a stroke (FR-30, D5).
- **P5** OK: NFR-1 and NFR-4 have numbers and are measured by `measure.mjs` on the reference computer (D9).
- **P6** OK: no new file, no dependency. Added complexity, each required by the spec: the outbox's holds (FR-13, FR-30, FR-32) and the area redraw of the cache (D7, NFR-1/NFR-4 on a GPU-less runner). No spatial index (D6).
- **P7** OK with spec 002's small flag: messages come from the one schema; the limits both sides need (10 identities per erase) are constants in Dart and TypeScript, each checked by its tests.
- **P8** OK: all rules in `strokes.dart`, `stroke_outbox.dart` and `logic.ts` with time as a parameter; `RoomClient`, `BoardScreen` and `index.ts` stay thin.
- **P9** OK: tests first in every logic task; the P3 order test extended with erases.
- **P10** OK: every erase message checked for size, shape, count, duplicates, identity range and rate (FR-20, FR-21); names the room never gave are ignored.
- **P11** OK: no secrets, workflows unchanged.
- **P12** OK: see the free-tier check.
- **P13** OK: nothing platform-specific; the new `?measure` lines are in `main.dart`, the only web file.
- **P14** OK: NFR-2's controls tested; the board is exempt.
- **CLAUDE.md** OK: common check after every task; `MEMORY.md` and `CLAUDE.md` in the last task; nothing for later in the code.

## FR coverage
| FR | Implemented in | Tested in |
|---|---|---|
| FR-1 | `board_screen.dart` (eraser control) | `board_screen_test`; T10 |
| FR-2 | `strokes.dart` (`admittedBoard`), `room_client.dart` | `strokes_test`, `room_client_test` |
| FR-3 | `strokes.dart` (`withEraser`), `room_client.dart` (`toggleEraser`), `board_screen.dart` | `strokes_test`, `room_client_test`, `board_screen_test`; T10 |
| FR-4 | `strokes.dart` (`withSelection`, `withEraser`), `board_screen.dart` | `strokes_test`, `board_screen_test`; T10 |
| FR-5 | `strokes.dart` (`pressBoard`), `board_screen.dart` (selection still shown) | `strokes_test`, `board_screen_test` |
| FR-6 | `strokes.dart` (dispatch on what is in progress) | `strokes_test` |
| FR-7 | `strokes.dart` (`pressBoard`, `touches`), `room_client.dart`, `board_screen.dart` | `strokes_test`, `room_client_test`, `board_screen_test`; NFR-4 run; T10 |
| FR-8 | `strokes.dart` (`moveBoard`) | `strokes_test`, `board_screen_test`; T10 |
| FR-9 | `strokes.dart` (`moveBoard(null)`, `releaseBoard`, `endErase`), `room_client.dart` | `strokes_test`, `room_client_test`, `board_screen_test` |
| FR-10 | `strokes.dart` (finished strokes only) | `strokes_test` |
| FR-11 | `room_client.dart` (Connected only) | `room_client_test` |
| FR-12 | `stroke_outbox.dart` | `stroke_outbox_test`, `room_client_test` |
| FR-13 | `stroke_outbox.dart` (`held`, `answerStart`), `room_client.dart` | `stroke_outbox_test`, `room_client_test` |
| FR-14 | `index.ts` (erase), `strokes.dart` (`erase` message), `board_screen.dart` (cache) | `room.test.ts`, `strokes_test`, `room_client_test`, `board_screen_test`; `check-deployed`; NFR-1 run; T10 |
| FR-15 | `index.ts` (deleted from the map) | `room.test.ts`; `check-deployed`; T10 |
| FR-16 | `index.ts` (map order), `strokes.dart` (list order kept) | `room.test.ts`, `strokes_test` (P3 order test) |
| FR-17 | `index.ts` (finished and present only; nothing back) | `room.test.ts`; `check-deployed` |
| FR-18 | `index.ts` (`strokes.size`), `strokes.dart` (`strokeCount`) | `room.test.ts`, `strokes_test`; `check-deployed`; T10 |
| FR-19 | `strokes.dart` (notice rules), `board_screen.dart` (announced each time) | `strokes_test`, `board_screen_test`; T10 |
| FR-20 | `logic.ts` (`parseClientMessage`) | `logic.test.ts`, `room.test.ts`; `check-deployed` |
| FR-21 | `index.ts` (stroke window, `remove`) | `room.test.ts`; `check-deployed` |
| FR-22 | `index.ts` (not applied when rejected), `room_client.dart` (outbox dropped, board kept) | `room.test.ts`, `room_client_test` |
| FR-23 | `board_screen.dart` (size controls) | `board_screen_test`; T10 |
| FR-24 | `strokes.dart` (`admittedBoard`) | `strokes_test`, `room_client_test`; T10 |
| FR-25 | `strokes.dart` (`erase.hit`, `withEraser`) | `strokes_test`, `board_screen_test`; T10 |
| FR-26 | `strokes.dart` (`touches`) | `strokes_test` |
| FR-27 | `board_screen.dart` (dots, ring) | `board_screen_test`; T10 |
| FR-28 | `index.ts` (`accepted`, unchanged), `strokes.dart` (`answered`) | `room.test.ts`, `strokes_test`; `check-deployed` (002 FR-15 line) |
| FR-29 | `index.ts` (`nextStroke`), schema range, `strokes.dart` (gaps) | `room.test.ts`, `logic.test.ts`, `strokes_test`; `check-deployed` |
| FR-30 | `stroke_outbox.dart` (seq blocking) | `stroke_outbox_test`, `room_client_test` |
| FR-31 | `strokes.dart` (`pressStroke`) | `strokes_test` |
| FR-32 | `stroke_outbox.dart` (`expired`), `room_client.dart` (lost) | `stroke_outbox_test`, `room_client_test` |
| NFR-1 | `board_screen.dart` (D7), `main.dart` (`erase`, `erased-shown`), `measure.mjs` (D9) | `measure.test.mjs`; `measure.yml` run (T10) |
| NFR-2 | `board_screen.dart` (controls) | `board_screen_test`, `repo.test.ts` (common check) |
| NFR-3 | unchanged paths; spec 001/002 tools | `check-deployed` 001/002 lines, `measure.mjs` 001/002 results, spec 001/002 tests (T10) |
| NFR-4 | `strokes.dart` (D6), `board_screen.dart` (D7), `measure.mjs` | `board_screen_test`; local probe (T7); `measure.yml` run (T10) |

## Order of work
Each step leaves the common check green.
1. Protocol and server parsing (T1); the Room with identities and erase (T2).
2. Client board: identities and server erase (T3); tools and erase gestures (T4).
3. Outbox (T5); RoomClient (T6).
4. Board screen: the cache's area redraw with a local timing probe (T7); the eraser controls and wiring, first local run (T8).
5. Measurement and deployed-check tools, local runs (T9).
6. Deploy and measure from the runner, manual acceptance, docs (T10).

## Open questions
- **Q1. Erasing large strokes on a crowded board.** D7 redraws every cached stroke that overlaps the erased strokes' bounds. For the measured case (one stroke of a grid, D9) that is almost nothing, so NFR-1 and NFR-4 look meetable (to be confirmed by T7's probe and T10's run). But a stroke that spans the whole board, or a drag that erases strokes all over it, has bounds covering most of the board: on a full 500×500 board where strokes cross each other (like spec 002's seeded room), its redraw is close to a full one, about 4.7 s on the GPU-less runner (roughly 1 s on a laptop with a GPU, from spec 002's T10 figures), and the screen stays on the previous frame meanwhile. The spec sets no target for that case (NFR-4 covers one-stroke presses only). Options: **(a, suggested)** accept it as a known ceiling, recorded in `MEMORY.md`'s known challenges (a later spec can add a target and a finer redraw, for example per removed segment or tiles); (b) add a target for it now (a spec change; the design would need finer-grained redraws and might still not meet it without a GPU). Q1 (answered 2026-12-06): (a) accepted as a known limit, recorded in MEMORY.md's known challenges.
- Risks the implementer checks early (no spec impact): that clearing an area of the cached image with `BlendMode.clear` under a non-anti-aliased clip and redrawing it leaves no visible seam on a dpr-1.25 screen (T7); the area redraw's time for one removal on a 500×500 board with Chrome `--disable-gpu` (SwiftShader, as the runner): if a removal takes more than about 50 ms locally, stop and report before T8 (T7); that the measure tool's click on the eraser control lands (it checks that each press logs exactly one `erase` and fails with a clear message otherwise, T9); that the grid room joins as fast as spec 002's (D11): in T9's local run with Chrome `--disable-gpu` (`MEASURE_CHROME_ARGS`), `003 join A` and `003 join B` are each at most twice the median of `002 NFR-2`'s joins in the same run, else stop and report before T10.
- **Q2. If the grid room's join is still slow.** D11 expects the spiral's join to cost about what spec 002's room does, but that is an estimate until T9's local run. If T9's check fails (a join over twice 002's), options: **(a, suggested)** the measuring tabs join before seeding, as T7's probe did (the run then never depends on join time; the slow join stays covered by the MEMORY.md backlog item); (b) change the shape again (another plan change); (c) stop and take the backlog fix (spreading the cache work over frames) into this spec (a spec change). Q2 (answered 2026-12-06): (a) if T9's join check fails, the measuring tabs join before seeding, as T7's probe did.
