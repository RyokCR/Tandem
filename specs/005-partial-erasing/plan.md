# Plan 005 — Partial erasing
Implements: `specs/005-partial-erasing/spec.md` (approved 2026-12-16).
Status: approved (2026-12-17, with tasks.md, user's words: "i approve, start T1"; Q1 answered (a) by the user 2026-12-17; the approval includes the planner's extension that the warm-browser step (D9) also deploys anyway and FAILs FR-34's warm-profile line when the live site is down)

Builds on the code and plans of specs 001 to 004 (decisions cited as 001-Dx … 004-Dx). Their behaviour stays as their specs say, except where spec 005's Context changes it. Toolchain unchanged (Flutter 3.44.2 pinned in CI and deploy, Node 24). No new dependency.

## Needs approval
Approving this plan approves the following. Each has a suggested default; say so at approval to change any.

1. **Protocol change** (data format, P7; D1, D7):
   - `erase` (both directions) gains a required field `parts`, a list of strings parallel to `strokes`: `""` removes the whole stroke; `"<s>:<d>"` describes erased parts as a window of stretches (Protocol). `strokes` may name the same stroke more than once (FR-22).
   - `welcome` gains `version` (string). New message type `outdated` (server → refused tab, with `version`).
   - The join address gains a required `v=<version>`: `/ws/<roomId>?v=<v>` (keyless, kept for the tools) or `/ws/<roomId>?tab=<key>&conn=<n>&seen=<n>&v=<v>`. Any join without `v` gets HTTP 400 at the entry, as a malformed join does today.
   - Schema: field `parts` (array of strings), field `version` (string), type `outdated`; the join query in the description. Regenerated `lib/protocol.g.dart` and `server/src/protocol.ts` (`npm run gen`, 001-D2), drift test unchanged.
2. **Representation of erased parts** (D1, D2): a stroke keeps its identity and gains its erased parts as runs of cut marks (MEMORY.md option B); rounding to cut marks is done only by the erasing tab.
3. **New files**: `lib/stretches.dart` (geometry, cut marks, the parts codec) and `test/stretches_test.dart`; `protocol/cases.json` (test cases both suites run, D3); `test/spec004/` (verbatim copies of spec 004's six client files from `330d559`) and `test/spec004_join_test.dart` (D10). `analysis_options.yaml` excludes `test/spec004/protocol.g.dart`, as it excludes `lib/protocol.g.dart`.
4. **Versions and the deploy workflow** (D7 to D9): the version is `<run_id>-<run_attempt>` of the deploy run, compiled into the web build (`--dart-define=TANDEM_VERSION=…`) and set on the Worker (`wrangler deploy --var VERSION:…`); `"dev"` locally (`wrangler.jsonc` `vars`, Dart default). `deploy.yml` gains a version step, a probe of the previous deploy, a browser profile warmed on the live page before the deploy, and passes all three to the deployed checks. The `deploy` script is removed from `package.json` (no local deploys, spec Q35); `dev` passes `TANDEM_VERSION=dev`. `worker-configuration.d.ts` regenerated with `wrangler types`. `web/_headers` only if T9 finds the host's default caching does not force revalidation (D9). When the live site can't be read before the upload (Q1, answered 2026-12-17: (a)), the run still deploys and ends red: FR-35's line FAILs when the previous deploy is unknown (D8), and FR-34's warm-profile line FAILs when the live page could not be loaded before the upload (D9, the same condition).
5. **Client structure** (D5, D6, D13, D16): `Board.erasing` becomes `Board.tool` (draw, erase, stroke erase); `Stroke` gains `parts`, `exact` and `lengthBefore`; `Board` gains `unsure` (strokes the server may have cut); `BoardStep` gains `cut`; held removals and queued `erase` items carry parts; `Status.updated`. Spec 002–004 tests change only where these names appear in literals, or where the spec changes an expectation (listed in Testing).
6. **Tools** (D11, D14): every join of `check-deployed.mjs` and `measure.mjs` states the version; `check-deployed.mjs` gains `005 FR-x` lines, the previous-deploy probe and a browser check (D9); `measure.mjs` gains the Eraser run (005 NFR-1, NFR-2), the 003 run with the Stroke eraser (NFR-5), 5 more 004 trials with the Eraser (NFR-6) and the worst-case cut board (record only). `measure.yml` unchanged. `deploy.yml` needs Chrome under `xvfb-run` (already on the runner).
7. **Deployed acceptance from the branch** (as specs 002 to 004): "deploy" and "measure" run on `spec/005-partial-erasing`; two deploys of the same code (spec Q33); the user merges to `main` after validation. Each deploy restarts every room and refreshes every open tab (FR-35).
8. **Sync model note** (D17): plan 004 D13's "nothing to merge" no longer holds; erased parts merge by union of cut-mark runs on the server and every board. The server still decides the order of every stroke.

## Protocol (P7)
`protocol/messages.schema.json` keeps one flat `Message`. `type` gains `outdated`. New optional fields: `parts` (array of strings) and `version` (string). Its description gains the parts format and the join query: `v` = 1 to 64 characters of `A-Z a-z 0-9 - _`, required in every join.

**Parts** (D1). Each entry of `parts` describes one removal of the stroke at the same index of `strokes`:
- `""`: the whole stroke.
- `"<s>:<d>"`: `s` a decimal 0–999 with no leading zero; `d` 1 to 167 characters of the base64url alphabet (A–Z = 0–25, a–z = 26–51, 0–9 = 52–61, `-` = 62, `_` = 63). Character k's 6 bits, most significant first, stand for stretches `s + 6k` … `s + 6k + 5`; a set bit means that stretch is erased. Stretch i is the line between cut marks i and i + 1 (spec Definitions: cut marks).
- Well-formed = matches `^(|(0|[1-9][0-9]{0,2}):[A-Za-z0-9_-]{1,167})$`. Anything else makes the whole message malformed (FR-22).
- A well-formed non-empty entry that **cannot be a part of its stroke** is ignored (FR-12): no bit set (a part of zero length), a bit beyond stretch 999 (beyond the stroke's end, or more than it has), or a stroke whose line length is 0.
- What tabs send is canonical: `s` is the first erased stretch and the last character holds the last one. The longest entry is `"0:"` + 167 characters.

Erased parts as **runs**: a sorted list `[i0, j0, i1, j1, …]` of cut-mark indices, 0 ≤ i < j ≤ 1000, each run the erased part from mark i to mark j, no two runs overlapping or meeting (meeting runs are one part). The set bits and the runs describe the same thing; the code keeps runs, the wire carries bits.

| Message | Direction | Fields | Meaning | FR |
|---|---|---|---|---|
| join `/ws/<roomId>?[tab&conn&seen&]v` | client → server | `v` (+ spec 004's) | Join stating the tab's version. No `v` → 400 at the entry. `v` ≠ the server's → `outdated`. | FR-32 to FR-36 |
| `outdated` | server (entry) → refused tab | `version` | Refused for its version; then closed. Never reaches the room. | FR-32, FR-33 |
| `welcome` | server → joiner | `color`, `life`?, `version` | Admitted; states the server's version. | FR-36 |
| `erase` | client → server | `strokes` (1–10), `parts` (same length) | Removals, several of one stroke allowed. | FR-8, FR-12, FR-13, FR-22 |
| `erase` | server → others | `strokes`, `parts` | The removals it applied, as received; never an ignored one. | FR-8, FR-12 |
| board (`start`, `end`, `erase`) | server → joiner | as spec 002, plus one `erase` | After a finished stroke's `end`, if it has erased parts: one `erase` naming it with all its parts. | FR-10 |

Sizes: an entry is at most 169 characters, so one removal takes at most 191 bytes in a message (a 16-digit identity and its comma, the quoted entry and its comma) and 5 of the largest fit in 1024 bytes with the message's 41 bytes of framing; 10 typical removals (one cut each, a few to a few dozen characters) fit in one message. `welcome` and `outdated` stay under 120 bytes.

## Files and responsibilities
New files in bold.

| File | Responsibility | FR |
|---|---|---|
| `protocol/messages.schema.json`, `lib/protocol.g.dart`, `server/src/protocol.ts` | `parts`, `version`, `outdated`, the join query and parts format in the description; regenerated. | P7, FR-8, FR-22, FR-32, FR-36 |
| **`protocol/cases.json`** | Shared test cases: line lengths, parts entries (well-formed, malformed, ignored), runs ↔ entries, unions and differences (D3). | P7, P9, FR-9, FR-12, FR-22, FR-23, FR-31 |
| `server/src/logic.ts` | `parseJoin` with `v`; `addLength`, `MAX_LINE_LENGTH`; `parseParts`, `partsFit`, `unionRuns`, `encodeRuns`, `MAX_MARKS`; `parseClientMessage` for the new `erase`; `strokeDecision` with the line length. | FR-9, FR-12, FR-22, FR-23, FR-31, FR-32 |
| `server/src/index.ts` | Entry: 400 without `v`, `outdated` for another version (D7). Room: `welcome.version`; per stroke its running line length and runs; partial and whole removals applied and forwarded; a stroke with no piece left deleted; board with each stroke's `erase`. | FR-3, FR-8 to FR-12, FR-19, FR-22, FR-28, FR-31, FR-32, FR-36 |
| `wrangler.jsonc`, `worker-configuration.d.ts` | `vars: { VERSION: "dev" }`; `Env.VERSION`. | FR-35 |
| `server/test/logic.test.ts`, `server/test/room.test.ts`, `server/test/repo.test.ts` | New cases (Testing); the vendored files' hashes (D10). | as above |
| **`lib/stretches.dart`** | Line length, cumulative lengths, spans within cutting distance, rounding outward, runs (union, difference, encode, decode, fit), remaining spans, piece polylines, splitting a cut stroke's erasures. | FR-1, FR-2, FR-4, FR-7, FR-9, FR-18, FR-23, FR-30 |
| `lib/strokes.dart` | `Tool`; `Stroke.parts`, `exact`, `lengthBefore`; `Board.tool`, `unsure`; `selectTool`; erase steps for both erasers; `BoardStep.cut`; `applyStrokeMessage` for `erase` with parts; FR-30 in `_record`; `samePicture` with parts; `cutBounds`. | FR-1 to FR-5, FR-8 to FR-12, FR-19, FR-20, FR-26 to FR-30 |
| `lib/stroke_outbox.dart` | Removals with parts, one unsent per stroke; held parts; FR-15's partly erased own stroke kept; packing within 1024 bytes; merging at a loss; `unsureStrokes`; `readmit` (reduction by the room's board, FR-14, FR-17, FR-18); `unsentWhole`. | FR-13 to FR-18, FR-21, FR-33 |
| `lib/room_state.dart` | `Status.updated` and its text; `admits(welcome, version)`. | FR-33, FR-36, NFR-3 |
| `lib/room_client.dart` | Version: `outdated`, the welcome check, stopping; `hasUnsent` while updated; `toggleStrokeEraser`; `unsure` marked at a loss. | FR-16, FR-18, FR-27, FR-32 to FR-36 |
| `lib/board_screen.dart` | Stroke eraser control and glyph; size row for either eraser; remaining pieces painted; a cut redraws only its area; the updated status; `onToggleStrokeEraser`. | FR-2, FR-5 to FR-7, FR-25, FR-29, FR-33, NFR-3 |
| `lib/main.dart` | `TANDEM_VERSION`; `v` in the join; `?measure` lines `cut` and `cut-shown`. | FR-34, NFR-1, NFR-2, NFR-6 |
| **`test/spec004/`** (6 files), **`test/spec004_join_test.dart`** | Spec 004's join handling against this server's refusal (D10). | FR-32 |
| `test/room_state_test.dart`, `test/strokes_test.dart`, `test/stroke_outbox_test.dart`, `test/room_client_test.dart`, `test/board_screen_test.dart`, **`test/stretches_test.dart`** | New and changed cases (Testing). | see Testing |
| `analysis_options.yaml` | Excludes `test/spec004/protocol.g.dart`. | — |
| `tools/check-deployed.mjs` | Version on every join (`--version`, or learned from `outdated`); `--previous-of` probe (prints `unknown (<reason>)` and exits 0 when it can't tell, Q1); `--browser-before` / `--profile` (a failed load before the upload exits 0 and is reported after it); `005 FR-x` lines, FR-35 FAIL when the previous deploy is unknown (Q1). | FR-8, FR-12, FR-19, FR-22, FR-28, FR-31, FR-32, FR-34, FR-35 |
| `tools/measure.mjs`, `tools/measure.test.mjs` | Version learned from `outdated`; serpentine grid; 005 run; 003 run with the Stroke eraser; 004 trials with the Stroke eraser plus 5 with the Eraser; worst-case cut board. | NFR-1, NFR-2, NFR-4 to NFR-6 |
| `.github/workflows/deploy.yml` | Version, previous-deploy probe, browser warmed before the deploy, build define, `--var`, checks with `xvfb-run`. | FR-34, FR-35 |
| `package.json` | `deploy` removed; `dev` with `--dart-define=TANDEM_VERSION=dev`. | FR-35 |
| `web/_headers` (only if needed, D9) | `Cache-Control: no-cache` for every asset. | FR-34 |
| `MEMORY.md`, `AGENTS.md` | Decision rows (below), current state, status. | — |

Unchanged: `ci.yml`, `measure.yml`, `lib/throttle.dart`, `lib/colors.dart`, `lib/room_id.dart`, `pubspec.yaml`.

## Pure functions
Time is a parameter where it matters (`nowMs`, P8). Lengths are logical pixels. A **span** is `({double from, double to})`, a stretch of a line by length along it from its start.

TypeScript, `server/src/logic.ts`:
- `MAX_LINE_LENGTH = 10_000`, `MAX_MARKS = 1000` (also written in Dart, P7 flag as 002's constants).
- `addLength(total: number, lastX: number, lastY: number, points: number[]): number` — `total` plus each segment's `Math.sqrt(dx * dx + dy * dy)`, in order, from (`lastX`, `lastY`) through `points`. Never `Math.hypot` (D3). FR-31.
- `strokeDecision(s: { drawingPoints, drawingLength, strokes }, m)` — as today, plus `discard` when a `points` message would take `drawingLength` past `MAX_LINE_LENGTH` (equal is accepted). FR-31.
- `parseParts(entry: string): { whole: true } | { runs: number[] } | null` — null if not well-formed; runs may reach past mark 1000 or be empty (decided by `partsFit`). FR-22.
- `partsFit(runs: number[], length: number): boolean` — non-empty, last mark ≤ 1000, `length` > 0. FR-12.
- `unionRuns(a: number[], b: number[]): number[]` — merged, meeting runs joined. FR-9, FR-23.
- `encodeRuns(runs: number[]): string` — canonical entry (for the board sent to a joiner). FR-10.
- `parseClientMessage` — `erase`: exactly `type`, `strokes`, `parts`; 1–10 identities (repeats allowed), each well-formed; `parts` the same length, each well-formed; ≤ 1024 bytes. FR-22.
- `type Join = { tab: string; conn: number; seen: number; v: string } | { tab: null; v: string }`; `parseJoin(search)` — exactly `v` (keyless) or exactly `tab`, `conn`, `seen`, `v`, each once; `v` matching `^[A-Za-z0-9_-]{1,64}$`; anything else, an empty query included, null. FR-32.

Dart, `lib/stretches.dart` (D1 to D4):
- `const maxMarks = 1000; const maxLineLength = 10000.0;`
- `double lineLength(List<double> points)` and `List<double> cumulative(List<double> points)` — the same sum as `addLength`, from 0, in order. FR-30, FR-31.
- `List<Span> withinReach(Offset a, Offset b, double c, List<double> points)` — the spans of the line within `c` of the segment a–b (a point when equal), inclusive, merged, each longer than `isolatedPx` (1e-9 px; shorter ones are isolated points, FR-4). Algorithm below. FR-1, FR-4.
- `List<int> roundOut(List<Span> spans, double length)` — each span to the run `[floor(1000·from/length), ceil(1000·to/length)]`, then their union. FR-23.
- `List<Span> spansOf(List<int> runs, double length)`; `List<Span> clip(List<Span> spans, List<Span> within)` (positive-length overlaps only); `List<Span> remaining(List<int> runs, List<Span> exact, double length)` — the line not erased, as closed spans of positive length. FR-2, FR-4.
- `List<int> unionRuns(a, b)`, `List<int> minusRuns(a, b)`, `String encodeRuns(runs)`, `({bool whole, List<int> runs})? decodeParts(String)`, `bool partsFit(runs, length)` — as the TypeScript ones, checked against `protocol/cases.json`. FR-9, FR-12, FR-22.
- `List<double> polyline(List<double> points, List<double> cum, Span s)` — the line from `s.from` to `s.to`: the interpolated start, the vertices strictly between, the interpolated end. FR-2.
- `({List<int> first, List<int> second, bool firstWhole, bool secondWhole}) splitErased(List<int> runs, List<Span> exact, List<double> points, int a)` — what a stroke shows erased (runs in its own marks, and exact spans) re-expressed for the two parts of a cut at point a (part 1: points 1…a, part 2: points a…k): the spans, clipped at the cut place, shifted, rounded outward to each part's own marks; a part of line length 0 is erased whole if an erased span covers its point. FR-18, FR-23 (Q23, Q26).

Dart, `lib/strokes.dart`:
- `enum Tool { draw, erase, strokeErase }`. `Board.tool` replaces `erasing`; `Board.erase` gains its `tool`; `Board.unsure: Set<int>` (locals of strokes the server may have cut, D5).
- `Stroke` gains `List<int> parts` (runs, `const []` when none), `List<Span>? exact` (unrounded erasures on the drawer's board, D5) and `double lengthBefore` (FR-30, like `before`).
- `Board selectTool(Board b, Tool control)` — the eraser control (`erase`) or the Stroke eraser control (`strokeErase`): the selected one again → draw; otherwise that tool. `withSelection` → draw (FR-27). The eraser size stays one selection (FR-29).
- `typedef Cut = ({Stroke stroke, List<int> runs, List<Span> exact})`; `BoardStep` gains `List<Cut> cut` (strokes that lost parts but stay on the board: the stroke before the step, the newly erased runs, the newly erased exact spans).
- `pressBoard`, `moveBoard`: the erase step below. FR-1, FR-3, FR-4, FR-26, FR-28.
- `applyStrokeMessage` — `erase`: for each (identity, entry): the numbered finished stroke on the board; whole → removed; runs that fit → `unionRuns`; full ([0, 1000]) → removed; anything else ignored. Removing hides the notice as spec 003 FR-19 says; a cut never does. FR-3, FR-8, FR-9, FR-12, FR-20, FR-28.
- `_record` — ends the stroke at its previous point when `lengthBefore + lineLength(points + next)` would pass `maxLineLength` (the point is not added), before the 500-point rule. FR-30.
- `samePicture(a, b)` — also equal `parts` and `exact`. `Rect? cutBounds(Stroke was, Stroke now)` — when only `parts`/`exact` grew: the bounds of the newly erased line (its polylines' boxes, inflated by half the width + 1 px); else null (D12).
- `bool pieceTouches(Offset a, Offset b, double hit, Stroke s)` — spec 003's `touches` on each remaining piece's polyline; on a stroke with no erased part, `touches` itself. FR-28.

Dart, `lib/stroke_outbox.dart` (D6):
- Held removals become `({int local, int seq, List<int>? runs})` (null runs: whole). A queued `erase` item names one stroke and carries one entry in `parts`.
- `StrokeOutbox queueRemovals(StrokeOutbox o, List<Stroke> removed, List<Cut> cut)` — whole removals as today (an own stroke none of whose changes were sent is dropped, spec 004 FR-24). A cut joins that stroke's unsent removal (queued item or held entry) by `unionRuns`, in its place; if it has none, a new one with the next seq; an own unanswered stroke's is held, also when none of its changes were sent (FR-15). A cut with only exact spans makes or keeps an entry with no runs (its place in the order, D5). A whole removal replaces the stroke's unsent removal in its place. FR-13 to FR-15.
- `lostConnection` — as today, then each in-flight `erase` item put back absorbs the later queued item of the same stroke (union, at the earlier place). FR-13.
- `nextStrokeSend` — merges sendable `erase` items while at most 10 and the encoded message at most 1024 bytes; at most one item per stroke is ever queued, so at most one removal of a stroke per message. Items with no runs (D5) are never sendable. FR-13.
- `Set<int> unsureStrokes(Board b, StrokeOutbox o)` — own strokes whose start may have been applied (numbered, or local in `awaiting`) and whose end is not known applied (in progress, or its `end` still in `queue` or `inFlight`). Called at a loss, before `lostConnection`. Definitions: stroke the server may have cut.
- `readmit(...)` — Algorithm below. FR-8, FR-12 to FR-19, FR-23, FR-24 (004).
- `List<Stroke> unsentWhole(Board visible, StrokeOutbox o)` — the own strokes `readmit` would send whole into a new room life (today's `whole` list, factored out). FR-33's leave confirmation.

Dart, `lib/room_state.dart`:
- `Status.updated`; `statusText(Status.updated) == 'Tandem has been updated. Reload the page to keep working.'`.
- `bool admits(Message welcome, String version)` — `welcome.version == version`. FR-36.

Tools: `serpentineStrokeMessages(i)`, `worstCaseRemovals(ids)`, `lineLengthOf(points)` (D14) in `measure.mjs`; `classifyPrevious(answer)` in `check-deployed.mjs` (D8).

## Algorithm
**withinReach** (D4), for each line segment P→Q of length > 0 (zero-length segments add nothing):

    capsule = the points within c of segment A–B (convex), so {t in [0,1] : P + t(Q-P) in capsule} is one interval
    t-interval = [min lo, max hi] over the non-empty ones of: line ∩ disc(A, c), line ∩ disc(B, c),
                 line ∩ rectangle(A–B, half-width c) (Liang–Barsky in A–B's frame; skipped when A = B)
    span = [cum[i-1] + lo·len, cum[i-1] + hi·len]
    merge spans that overlap or meet; drop spans of length <= isolatedPx           FR-4: isolated points erase nothing

**Erase step** (`_along` and the press, `strokes.dart`), for each finished stroke s (spec 003 FR-8, FR-10; FR-26 unchanged):

    Stroke eraser: pieceTouches(at, p, hit, s) -> removed whole                                   FR-28, Q11
    Eraser: L = lineLength(s.points)
      L == 0: touches(at, p, hit, s) -> removed whole                                                Definitions: cut marks
      spans = clip(withinReach(at, p, hit + s.width/2, s.points), remaining(s.parts, s.exact ?? [], L))
      none -> nothing (FR-4)
      s.local in unsure: s.exact += spans; nothing remains -> removed whole (spec 004 FR-14 first bullet)
                         else cut (runs [], exact spans)                                           FR-18, Q23
      else: runs = roundOut(spans, L); parts = unionRuns(s.parts, runs)
            parts == [0, 1000] -> removed whole (FR-3) else cut (runs, [])                       FR-1, FR-23

**Server, an accepted `erase`** (after the rate check, 003 FR-21):

    applied = []
    for each (id, entry): s = strokes.get(id); skip unless s finished                           FR-12
      whole -> delete id; applied += (id, entry)                                                FR-28
      runs: skip unless partsFit(runs, s.length)                                                FR-12, Q20
            s.runs = unionRuns(s.runs, runs); full -> delete id; applied += (id, entry)         FR-3, FR-8, FR-9, FR-19
    applied non-empty -> broadcast erase {strokes, parts} of `applied`; nothing back             FR-8, FR-12
    a stroke's running length: start 0; each accepted `points` adds addLength(...)               FR-31
    board for a joiner: as today, plus after a finished stroke's end: erase {[id], [encodeRuns(runs)]} if runs   FR-10

**Outbox order and packing** (D6). An `erase` item or held entry stands for "everything this tab erased of that stroke and has not sent"; a cut always joins it (union) where it already is in the order. `lostConnection` puts the in-flight items back first; an in-flight `erase` of stroke n then absorbs the later queued `erase` of n, so the tab still holds at most one unsent removal of n. `nextStrokeSend` takes the first sendable item; for an `erase` it adds the following sendable `erase` items while the count stays at most 10 and the JSON stays at most 1024 bytes. Held entries are released at `takeAnswer` as today, with their runs.

**Strokes the server may have cut** (D5). At a loss RoomClient sets `board.unsure = unsureStrokes(board, outbox)` (computed before `lostConnection`). While a stroke is unsure, the Eraser keeps what it erases of it exact (above). `readmit` resolves every unsure stroke and clears the set; a new loss before readmission adds nothing (no sends while Reconnecting).

**readmit** (changes to 004-D7's algorithm; `parts` is "what the board shows erased"):

    new life (FR-17):
      whole = unsentWhole(visible, o)                                       as today (004 FR-17, FR-24)
      for s in whole: its parts := unionRuns(s.parts, roundOut(s.exact, L(s))); exact := null   rounded to its own marks
      queue: each stroke whole (start, points, end), seq = nextSeq                                  as today
      held: for s in whole with parts: (s.local, seq >= every queued seq, runs = s.parts)           new removals (Q19),
            in the order of each stroke's first erasure (its old entries' seqs), then the others     waited for by nothing
      every old removal dropped; unsure := {}                                                        004 FR-18
    same life:
      unknown = o.awaiting (starts never applied)
      held of a stroke in unknown: dropped with its items only if the stroke is no longer on visible  FR-14 (Q18)
      for each unsure stroke s (or its parts):
        s.local in unknown, or not cut (cutStroke != s.number or cutCount = all its points):
          parts := unionRuns(s.parts, roundOut(s.exact, L)); exact := null                           FR-18
          its removal entry (queued by number or held by local) := parts minus what incoming shows of it
        cut at point a:
          (p1, p2) = splitErased(s.parts, s.exact, s.points, a)                                       FR-18, Q26
          part 1 (number n): p1 whole -> removal of n whole, part 1 off the board                    FR-18
                             else parts := unionRuns(incoming n's parts, p1); entry for n := p1 minus incoming's
          part 2 (new local, as today): p2 whole -> part 2 and all its items dropped (004 FR-24)    FR-18
                             else parts := p2; held entry for it (runs p2), seq of the stroke's first erasure
      every other `erase` item of stroke n: n not on incoming -> dropped (applied or gone, as today);
          else runs := runs minus incoming n's parts; empty -> dropped (already applied)               FR-9, FR-13
      board = incoming with each remaining unsent removal's runs applied (FR-10: own removals keep showing),
              plus the own strokes not fully applied, in visible's order                              as today
      unsure := {}

The extended P3 order test (P9) checks this against the model server: random partial and whole erasures by two tabs, random losses, readmissions and restarts, cut strokes; every board's remaining pieces equal the server's at the end.

**RoomClient, versions** (D7, D16):

    attempt: connect(conn, seen) -- main.dart adds v=<TANDEM_VERSION>
    on the current attempt, while Connecting or Reconnecting:
      outdated -> stop(): close the attempt, cancel the stroke and cursor wakes, status updated,
                  cursors hidden; no further attempt (one attempt at a time, nothing scheduled)       FR-33
      welcome and !admits(welcome, version) -> close the attempt at once (nothing sent, nothing applied,
                  neither admission nor readmission: board, tool, color unchanged), then stop()      FR-36
      welcome and admits -> as today
    a failed attempt's late `outdated` or `welcome`: its subscription is cancelled, so ignored          FR-33 (004 Q33)
    a 400 at upgrade (a spec 004 server refusing `v`): stream error/done -> fail(), keep trying        FR-36, Q34
    while updated: every input ignored (`_working` false); nothing sent
    hasUnsent = updated ? unsentWhole(board, outbox).isNotEmpty : hasUnsent(outbox)                   FR-33, Definitions
    at a loss: board.unsure = unsureStrokes(board, outbox), then lostConnection as today               FR-18

**Painting** (`_Strokes`, D12). A stroke with no erased part is drawn as today. Otherwise one `Path` holds one subpath per remaining piece (`polyline` of each span of `remaining`), stroked with the stroke's width, round caps and joins (FR-2). In the cache, a stroke whose picture changed only because parts or exact spans grew (`cutBounds` not null) dirties only that rectangle; any other change dirties its old and new bounds as 004-D14 says.

**Deploy run** (`deploy.yml`, D7 to D9):

    VERSION = <github.run_id>-<github.run_attempt>
    PREVIOUS = node tools/check-deployed.mjs --previous-of $ADDR         prints <version>, none or unknown (<reason>) (D8);
                                                                        always exits 0: an unknown never stops the deploy (Q1 (a))
    xvfb-run node tools/check-deployed.mjs --browser-before $RUNNER_TEMP/profile $ADDR
                                                                        the live page loaded once in a kept Chrome profile;
                                                                        a failed load writes its reason in the profile folder
                                                                        and exits 0 (Q1 (a), D9)
    flutter build web --release --no-web-resources-cdn --dart-define=TANDEM_VERSION=$VERSION
      (fails unless main.dart.js contains $VERSION, and useLocalCanvasKit as today)
    npx wrangler deploy --var VERSION:$VERSION
    deployments list, wait for the address (as today)
    xvfb-run node tools/check-deployed.mjs $ADDR --version $VERSION --previous "$PREVIOUS" --profile $RUNNER_TEMP/profile
      (the first lines wait up to 60 s for a welcome stating $VERSION: the rollout)
      FR-35: <version> -> checked; none -> skipped, says why (spec 004's build before it);
             unknown -> FAIL 005 FR-35: previous deploy unknown (<reason>)                       Q1 (a)
      FR-34 warm profile: a load before the upload failed -> FAIL with its reason; fresh profile and headers still checked
      every other line still runs; any FAIL -> exit 1, the run ends red after the upload

**measure 005** (D14): two tabs join an empty room, 8 seeders send 500 serpentine strokes (500 points, widths 2/4/8 in turn), seeders leave; A selects the Eraser (Medium) and presses the centre of 120 strokes in grid rows 3–7, at least 150 ms apart; each press must log exactly one `cut`. NFR-1 = A's `cut <id>` → B's first `cut-shown <id>`; NFR-2 = → A's own `cut-shown <id>`; p95 ≤ 250 ms and ≤ 100 ms over ≥ 100 matched presses.

**Worst case** (record only): a 002-shape room of 500 strokes of 500 points; the seeders send, for each stroke, a removal of every odd stretch (500 pieces each, 100 erase messages of 5); then a keyed raw join counts the bytes from `welcome` to `ready`, and a browser tab's join time is measured as 002 NFR-2's. Printed, never failing the run.

## Interface
- Toolbar: 10 color controls, 3 width controls, the eraser control (glyph unchanged), then the **Stroke eraser** control: a 40 px control whose glyph is a 2 px wavy line (a stroke) crossed by a 2 px diagonal slash, with no text, in `statusForeground`; selected ring and focus outline as every control (FR-25, NFR-3). Its screen-reader name is "Stroke eraser"; it is a toggle like the eraser control (not in the exclusive group).
- The eraser size row (Small, Medium, Large dots of 8, 24, 48 px) shows beside the toolbar while either eraser is selected (FR-6, FR-7).
- Strokes with erased parts show as their remaining pieces with round ends (FR-2).
- Status bar: "Tandem has been updated. Reload the page to keep working." in the status bar's colors, with no button; the toolbar and size row are hidden (FR-33, NFR-3).

## Decisions
| # | Decision | Why | Rejected |
|---|---|---|---|
| D1 | **Representation: erased parts as runs of cut marks on the stroke (MEMORY.md option B).** The stroke keeps its identity, color, width, place and count; its erased parts are runs `[i, j]` of the 1001 cut marks. On the wire one removal is a window of stretch bits (Protocol): at most 169 characters, a few characters for a typical cut. | Runs are exactly the spec's erased parts, so FR-5, FR-9, FR-19, FR-23's 500-piece bound and P3 hold by construction (union is commutative, associative, idempotent). The window keeps the worst case (500 parts) within about 191 bytes, so 500 such removals take 100 erase messages (FR-13: at most 200), and a typical removal small, so 10 still fit in one message (FR-21's usual 2.5 s). | **A (split into new strokes):** concurrent removals name a vanished identity, the pieces change place and count (FR-5, FR-9, FR-19). **C (eraser paths as paint):** erasing grows the room instead of freeing it, no bound on what is kept (FR-19, FR-23). **Mark pairs on the wire:** 500 parts take about 4.5 KB, over 1024 bytes, so the worst case needs about 2,500 messages, against FR-13. **A full 1000-bit map in every removal:** 5 removals a message even for small cuts, so the usual case doubles to 5 s. |
| D2 | **Only the erasing tab rounds.** It turns what came within cutting distance into runs and sends integers; the server and every board only take unions of runs. | No floating point crosses the wire or decides a board's state, so every board and the server end the same (FR-9, FR-23, P3), and the server needs no geometry (P6, P10). | The server rounding (geometry on the server, and Dart and TypeScript would have to agree on every float); every board rounding (the same, on every board). |
| D3 | **One line-length formula on both sides**: from 0, segment by segment in point order, `sqrt(dx*dx + dy*dy)` (never `hypot`); the server keeps a running total per stroke. A shared `protocol/cases.json`, run by both suites, fixes the lengths (10,000 exactly; 10,000.1), the parts codec, unions and differences. | IEEE doubles with correctly rounded `sqrt`, the same operands (points are rounded to 0.1 px and travel as shortest round-trip JSON) and the same order give bit-identical sums, so a stroke the tab ends at 10,000 is never discarded by the server (FR-30, FR-31). A cut stroke's second part is measured alone by the server and is never longer than the whole the tab measured. The shared file is MEMORY.md's known-challenge answer (P7, P9). | `hypot` (not specified to be the same in V8 and Dart); a tolerance on the server (a crafted stroke could pass it, P10); a generated codec (no tool for it; the hand-written pair is pinned by the shared cases, as the room ID rule is). |
| D4 | **Geometry**: the line within cutting distance of each new eraser segment, per line segment, as one interval (the capsule is convex); spans clipped to the remaining pieces before rounding; spans of 1e-9 px or less are isolated points. | One interval per line segment makes the code short and exact for the spec's cases (a press at exactly cutting distance, d = c, gives a zero-length span: FR-4); clipping before rounding stops a span that only meets a piece's end mark from erasing a stretch (FR-4) and keeps "nothing removed from a piece not cut into" (FR-23). The 1e-9 px threshold only absorbs float noise in tangent cases: points move in 0.1 px steps. | Sampling the line (inexact, misses FR-7's bounds); rounding before clipping (a touch at a piece's end mark would erase a stretch). |
| D5 | **Strokes the server may have cut** are tracked as `Board.unsure`, computed from the outbox when the loss is noticed (an end still queued or in flight, or the stroke still in progress, with a start that may have been applied). The Eraser keeps what it erases of them as exact spans on the stroke, with a placeholder removal entry (no runs, never sent) that holds its place; `readmit` rounds them, or splits them for a cut (`splitErased`), when the tab learns. | The outbox already knows exactly which ends are known applied (004-D6: `takeAnswer` trims in-flight items up to an answered start), which is the spec's definition. Keeping exact spans on the stroke lets the drawer's board show them unrounded (FR-18, Q23) and resolve both cases from one value, including erasures rounded to the whole stroke's marks before the loss (`splitErased` clips those spans at the cut place, which gives FR-23's "rounded twice" bounds, Q26). | Rounding at erase time and re-rounding later (shows ink again, against FR-10); a reply from the server for stroke ends (Q26 (c), rejected by the spec). |
| D6 | **One unsent removal per stroke in the outbox**: a cut joins the stroke's queued `erase` item or held entry by union, in place; `lostConnection` folds a returned in-flight removal and a later one of the same stroke together at the earlier place; at a readmission in the same life a removal of a stroke still on the room's board keeps only what the room's board lacks, and goes if nothing. Packing: up to 10 removals and 1024 bytes per message. | FR-13 word for word: one unsent removal per stroke, at the place of the first part erased, so spec 004's backlog bound and spec 003 FR-30's ordering hold; the reduction makes "applied" exact for partial removals (a part already on the room's board was applied) and saves resending. A canonical entry is never over 169 characters, so no removal is ever split. | A removal per eraser movement (Q17 (b), (c)); separate lists for queued and held parts (two places to merge); resending everything at readmission (traffic, P12). |
| D7 | **Versions.** The identity is `<run_id>-<run_attempt>` of the deploy workflow run: GitHub makes `run_id` unique per run in the repository and raises `run_attempt` at every rerun, and every deploy is one such run (spec Q35), so no two deploys share one, the same or earlier code included (FR-35). It is compiled into the web build and set on the Worker in the same run. The tab states it as `v` in every join; the Worker's entry answers a join without `v` with HTTP 400 (as any malformed join) and one with another `v` by accepting the socket, sending `outdated` with its own version and closing, without reaching the room; `welcome` states the version and the tab compares (`admits`). | Refusing at the entry meets FR-32 at once: never counted, never a color, nothing of the room, whether or not it is full. A spec 004 tab's join has no `v`, so it gets the 400 its code already treats as a failed attempt (D10). A tab of this version reaching a spec 004 server sends four keys, which spec 004's `parseJoin` (`q.size !== 3`) refuses with the same 400 before the room: the refusal-and-retry outcome (spec Q34), from the live code. `outdated` must be a message because a browser gives a page no HTTP status for a refused WebSocket. Its `version` lets the tools learn the live version (D8, D11); the version check is not a P10 check (FR-32). | Cloudflare's version ID (the web build can't know it before the upload); a random value (unique only with high probability, and not traceable to its run); a content hash (the same code would share a version, against FR-35); a first message on the socket (a spec 004 server would admit the tab first); a WebSocket subprotocol header (a spec 004 server ignores it and admits the tab, so FR-36 would leave at every attempt, an admission and a removal each time). |
| D8 | **How a deploy run knows its previous deploy**: before uploading, `check-deployed.mjs --previous-of` joins a fresh room stating a version no deploy uses. `outdated` → the previous deploy has the version check, and its version is the one stated; HTTP 400 → it has none (spec 004's build, at this spec's first deploy); anything else (no answer, another status, a closed socket, a timeout) → unknown, with the reason. FR-35's check runs for a known version and is skipped, saying why, for none. **Unknown (Q1, answered 2026-12-17: (a))**: the run deploys anyway and FR-35's line prints `FAIL 005 FR-35: previous deploy unknown (<reason>)`, so the run ends red; the next deploy probes this one and is checked normally. | Every deploy goes through the workflow (Q35) and the workflow runs one at a time (`concurrency: deploy`), so the live server just before the upload is the previous deploy. It reuses the protocol, needs no stored state and no new endpoint, and costs one request. Q1 (a): a broken live site can always be fixed through the workflow (there are no local deploys, Q35), and an unchecked FR-35 never looks green. | Storing the version (a repository variable needs a write token, P11); reading Cloudflare's deployment list (its message fields are not ours to rely on, and spec 004's deploys carry none). For an unknown previous deploy (Q1): **(b) stop before uploading** (a broken live site could not be fixed through the workflow); **(c) deploy and print SKIP** (the run stays green with FR-35 unchecked). |
| D9 | **FR-34 caching.** T8 checks the build for a service worker (`flutter_bootstrap.js` `serviceWorkerSettings`, `flutter_service_worker.js`) and builds without one if Flutter 3.44.2 registers one (`--pwa-strategy=none`, or a `web/flutter_bootstrap.js` template without `serviceWorkerSettings`); T9 checks the asset headers under `wrangler dev` and adds `web/_headers` (`Cache-Control: no-cache`) only if they do not force revalidation. Proof on the host at every deploy: a Chrome profile loads the live page before the upload and the same profile loads it again after, and must be admitted (`--browser-before`/`--profile`); a fresh profile must be admitted too, and the headers of `/`, a board link, `flutter_bootstrap.js` and `main.dart.js` must force revalidation. If the live page can't be loaded before the upload, the run deploys anyway and the warm-profile line FAILs with the reason, as Q1 (a) does for FR-35 (the same condition: the live site not answering). | Only a reload with warm caches across a real deploy shows that a reload never gets the earlier version; at this spec's first deploy the warm page is spec 004's own, so it also covers whatever spec 004's build cached. | Trusting the host's defaults unchecked; a version query string on assets (Flutter loads its own files). |
| D10 | **Spec 004's join handling** is tested by running its code: the six client files of `330d559` (`room_client.dart`, `room_state.dart`, `stroke_outbox.dart`, `strokes.dart`, `throttle.dart`, `protocol.g.dart`) are copied verbatim into `test/spec004/` (they import each other relatively), `repo.test.ts` checks their git blob hashes against `330d559`'s, and `spec004_join_test.dart` drives that `RoomClient` with a fake `connect` whose attempts end as `web_socket_channel` reports a refused upgrade (an error, then done, before any message), while Connecting and while Reconnecting, with the room full and not. `room.test.ts` shows the server gives a spec 004 join exactly that 400. T7 records `git diff` showing that the earlier spec 004 builds (`e8ce4d7b` = `d620593`, `16f80c88` = `e0755e9`, `19396aa8` = `11f289e`) differ from `330d559` in these files only in `_lost()`'s cursor line (004 T12) and comments (004 T11): `_attempt`, `_ended`, `_fail` and `_onMessage`'s join branches are the same. A scratch probe in T8 also loads a real spec 004 build against this server. | The completion criteria ask for spec 004's code or a stand-in shown to be faithful; a verbatim copy with checked hashes is that code, and CI's shallow checkout has no `330d559` to read at test time. | Fetching `330d559` in CI (needs full history and a generated test); a hand-written stand-in (faithfulness only argued). |
| D11 | **Tools join with the deployed version**: `check-deployed.mjs` takes `--version` from the workflow, else learns it from an `outdated` answer (local runs); `measure.mjs` learns it the same way. The keyless join stays, now `?v=<v>`. | Every deployed check and measurement keeps joining correctly at every deploy with nothing to paste (spec "For the plan"), and the workflow's `--version` detects a Worker or build carrying the wrong one. | A workflow input for the version (pasted by hand, error-prone). |
| D12 | **A cut redraws only its own area** of the strokes image: `cutBounds` (the newly erased line's boxes, inflated by half the width + 1 px); other picture changes as 004-D14. | With partial erasing, small cuts on long strokes are the common case; redrawing a long stroke's whole bounds would cost up to the whole image (about 4.7 s without a GPU, 003 Q1's known limit) for every cut. The new pieces' ink lies inside the old stroke's, so clearing and redrawing around the erased line is exact. | The whole stroke's bounds (as 004-D14 for any change): correct but slow on long strokes. |
| D13 | **Tools on the board**: `Tool` replaces the `erasing` flag; the erase in progress keeps the tool and hit it started with. | Three tools, one selected (FR-27); an erase never changes eraser mid-way (FR-27's last bullet). | Two booleans (four states for three tools). |
| D14 | **Measurement rooms.** NFR-1 and NFR-2 use a new grid of **serpentine** strokes: in each 48 × 32 px cell, 5 horizontal passes from x − 22 to x + 22 at y − 8, − 4, 0, 4, 8, joined by half-circles of radius 2 px (about 245 px of line, 500 points). A Medium press at the centre cuts every pass (cutting distance at most 16 px, Thick) and leaves 6 pieces; the nearest other stroke is 24 px away. NFR-5 keeps spec 003's spiral grid, pressed with the Stroke eraser control. Spec 004's NFR-2 trials press B's stroke with the Stroke eraser control; NFR-6 adds 5 trials in which A presses the middle of B's 190 px stroke with the Eraser. The worst case uses spec 002's room shape. | Spec 003's spirals lie within 16 px of their centre, so a Medium press removes a Thick spiral whole (spec "For the plan"); the serpentine meets NFR-1's conditions for all three widths, and `measure.test.mjs` proves it with distances. Every seeded stroke is far under 10,000 px (002 shape at most about 5,500 px, spiral about 300 px, serpentine 245 px), checked by `lineLengthOf` in `measure.test.mjs`. | Larger spirals (would cross cells); one stroke width only (NFR-1 asks for the three in turn). |
| D15 | **The Stroke eraser glyph** is a wavy 2 px line crossed by a 2 px slash, painted by a function the test can call (`paintToolGlyph(Canvas, Offset, Tool)`). | NFR-3's test paints both glyphs in one color and needs at least 25% of inked pixels in only one: the eraser's rectangle and a line with a slash share very little. | Text or a color difference (NFR-3 forbids both). |
| D16 | **Updated status**: `outdated`, or a `welcome` not stating the tab's version, on the current attempt stops the client for good; inputs are ignored from then on (the board, a stroke or erase in progress and the notice stay as they were); the controls hide because they show only while Connected or Reconnecting; the leave confirmation asks exactly when `unsentWhole` is not empty. | One state with the behaviour FR-33 and FR-36 list; `unsentWhole` is by construction what spec 004 FR-17 and FR-17 would send into a new room life (Definitions: unsent changes of a tab showing the updated message). | A separate "refused" flag next to the status (two sources of truth). |
| D17 | **Sync model** (amends 004-D13): the server still decides the order of every stroke; erased parts are merged by union of runs on the server and on every board. Still no CRDT. | Union of integer runs is the whole merge (D1, D2); FR-9 needs nothing more. | A CRDT (no requirement for it). |
| D18 | **FR-30**: `Stroke.lengthBefore` carries a cut stroke's first part's length into its second part, as `before` carries its points. | FR-30 counts the line drawn since the press across both parts. | Ending a second part at 10,000 of its own (against FR-30). |

## Estimates (spec "For the plan"; Q9, Q16)
- **Board size, worst case** (500 strokes of 500 points, each cut into 500 pieces): today's full board is about 3.5 MB (002-D4); each stroke adds one `erase` of about 200 bytes, so about 0.1 MB more, about 3.6 MB in all. The spec expected roughly 2 MB more because it assumed pieces described by positions; runs of cut marks are far smaller.
- **Join time, worst case** (reference computer, the GPU-less runner): today 3.2 to 3.5 s (002 NFR-2 medians on `16f80c88` and `19396aa8`), most of it drawing. Each stroke becomes one path of 500 short subpaths with 1000 round caps instead of one line with 498 round joins; estimate 1.5 to 3 times the drawing, so **about 5 to 9 s**, under the server's 15 s answer limit but with little margin at the top of the range. Spec 002 NFR-2 (10 s) applies only to rooms without erased parts and is unchanged. Checked locally without a GPU in T8 and recorded on the runner in T10 (Risk R1).
- **NFR-1 / NFR-2 (Eraser, one press, full serpentine room)**: the press scans every line segment as spec 003's did (003 NFR-4 p95 20.7 ms on `19396aa8`), plus one interval computation per touched segment of one stroke; the receiving tab decodes one entry and redraws one cell (D12). Expected close to spec 003's: p95 under 100 ms on the other tab (target 250 ms) and under 40 ms on the own screen (target 100 ms).
- **FR-13 / FR-21 ceiling**: 500 removals of 500 parts each go out 5 to a message, 100 messages, 5 s of pacing (spec: at most 200 messages, 10 s); 10 typical removals per message, 2.5 s for 500, as before.
- **NFR-6**: one removal after readmission; spec 004 NFR-2's figures (714 to 825 ms on `19396aa8`) apply.

## Free-tier check (P12, NFR-4 → spec 001 NFR-4)
- **Requests**: each deploy adds one probe join, two browser page loads (before and after) and about 30 joins for the 005 checks; `measure` adds about 1,400 Durable Object requests for the serpentine room and about 1,400 for the worst case, plus 5 trials; well under 100,000 a day. A spec 004 tab stuck after this spec's deploy costs what spec 004 FR-2 bounds (refused at the Worker entry: one Workers request, no Durable Object request). A tab of this version refused for its version makes one request and stops.
- **Memory per room**: runs of at most 1000 integers per stroke, at most 500 strokes: about 4 MB as JavaScript numbers in the worst case, next to 3.5 MB of points; Durable Objects have 128 MB.
- **CPU per erase message**: at most 10 entries of at most 167 characters decoded and unioned.

## Testing strategy
Runner: `flutter test` and `npm test` (vitest `workers` and `node` projects). Every logic task writes its tests first; timings use `fake_async` or explicit clocks. Both suites read `protocol/cases.json`.

| Test file | Covers | Spec edge cases included |
|---|---|---|
| `server/test/logic.test.ts` | Shared cases: `addLength` (exact values; 10,000 exactly; 10,000.1), `parseParts` (well-formed, malformed: leading zero, `1000:`, 168 characters, bad character, missing colon; ignored: no bit, beyond 999), `partsFit`, `unionRuns` (overlap, meeting, inside, any order and repeated give the same, P3), `encodeRuns` canonical. `parseClientMessage` `erase`: 1–10 identities with repeats, `parts` required and of equal length, one bad entry discards the message, > 1024 bytes. `strokeDecision` with length: exactly 10,000 accepted, past it discarded. `parseJoin`: `?v=dev` keyless; keyed with `v`; null for no query, a spec 004 query (no `v`), `v` empty, 65 characters, bad character, repeated. FR-9, FR-12, FR-22, FR-23, FR-31, FR-32 | Malformed and oversized erase messages; tiny parts of every stroke (union never exceeds 500 pieces). |
| `server/test/room.test.ts` | Spec 001–004 scenarios with `v` added to every join (assertions unchanged). New: a join with no `v` (keyless, and spec 004's keyed query) → 400 from the entry, the room untouched; another `v` → `outdated` with the server's version then closed, whether or not the room is full, not counted (an 11th tab of the right version still gets `full` with 10 in, a 10th is admitted), no earlier connection removed, nothing of the room, its later messages never applied; `welcome.version` (keyed and keyless). Partial removal forwarded to the others and on a joiner's board; the same removals in two orders and repeated give the same board (P3); two halves in either order remove the stroke, its count freed (a start then accepted in a full room); a cut never frees room; whole after parts and parts after whole; several removals of one stroke in one message; removals ignored (stroke not on the board, in progress, a part of a one-point stroke, no bit, beyond 999) with the rest applied, nothing back, nothing forwarded, connection open; a `points` message past 10,000 discarded, not forwarded, connection open; exactly 10,000 accepted. FR-3, FR-8 to FR-12, FR-19, FR-22, FR-28, FR-31, FR-32, FR-36 | A client sending impossible removals; a crafted long stroke. |
| `server/test/repo.test.ts` | Drift test over the new schema; status colors' contrast (unchanged, covers the updated message: same colors); git blob hashes of `test/spec004/*` equal `330d559`'s (LF-normalized). NFR-3, FR-32 | — |
| `test/stretches_test.dart` | Shared cases (Dart side). `withinReach`: press on a straight section at d = 0, 0 < d < c, d = c (nothing), at a vertex, across a turn, a coil cut in several places, a zero-length segment. **FR-7 matrix**: each eraser size × each stroke width × d from 0 to c × strokes shorter and longer than 1000 × width: the run is from the nearest mark at or before the part within cutting distance to the nearest at or after (length r); gap r − w where r > w, at least 2√(c² − d²) − w, at most that plus 2/1000 of L; no gap (r ≤ w) only on strokes ≤ 1000 × width; a press barely reaching a longer stroke leaves at least one stretch minus w; d = c erases nothing; every remaining piece's line at least c from the press (no ink inside the dot). **FR-4**: a path exactly at cutting distance at a piece's end mark, at a mark inside a piece, between marks on a straight section (nothing), and one also closer elsewhere (only that part). **FR-23 properties** (300 random strokes and erasures, many tiny): ≤ 500 pieces, every piece and erased part ≥ one stretch, each end moved < 1/1000 of L (≤ 10 px), nothing taken from a piece not cut into, the same runs whatever order the cuts are unioned in. `splitErased` (Q26): erasures away from the cut place, ending less than 1/1000 of L short of it from each side, crossing it; bounds of FR-23's second and fourth bullets; a part of length 0. `lineLength` equals the shared cases. FR-1, FR-4, FR-7, FR-18, FR-23, FR-30 | Every geometric edge case of the spec. |
| `test/strokes_test.dart` | `selectTool` (every transition of FR-27; switching between erasers never passes through drawing; a color or width → draw; size shared, FR-29); an erase keeps its tool and size when the tool changes mid-way. Eraser step: a cut in the middle (two pieces), at an end (one), touching only erased parts or nothing (no cut), a dot removed whole, a removal that leaves nothing → whole, stacked strokes all cut (FR-5 order kept), a stroke in progress untouched and erased only by later segments once finished (FR-26). Stroke eraser: touching one piece removes every piece; through a gap touches nothing. `applyStrokeMessage` `erase`: union, full → removed and count freed, notice hidden only on a whole removal with < 500 left (FR-20), impossible entries ignored. FR-30: ends at the previous point before 500 points, a new press continues, a second part counted with `lengthBefore`. `samePicture` with parts; `cutBounds`. **P3 order test, extended**: the model server gains partial removals and the length cap; random draw/cut/whole-erase by two tabs; every board's runs equal the server's (FR-9, FR-28). Spec 002–004 cases: `erasing:` → `tool:` in literals only. FR-1 to FR-5, FR-8 to FR-12, FR-19, FR-20, FR-26 to FR-30 | Two removals that together leave nothing, in either order, the erasing tab's own included; a whole and parts in either order. |
| `test/stroke_outbox_test.dart` | A drag along one stroke: one unsent removal, one per message; cuts while held join the held entry; a returned in-flight removal combined with a later one at the earlier place; packing ≤ 10 and ≤ 1024 bytes; **ceiling**: 500 removals of 500 parts in ≤ 200 messages (expected 100), each ≤ 1024 bytes, also with FR-18's removals among them, and a stroke started behind them sent within 10 s of pacing (FR-21). FR-15: an own stroke partly erased before any send is sent as drawn then its removal; erased completely, never (004 FR-24 unchanged). `unsureStrokes`: in progress at the loss, finished with no later answered start (both unsure), finished then a later start answered before the loss (not). **`readmit`**: same life — a removal reduced by the room's board and dropped when already applied; FR-14's unknown start partly erased → resent with its removal; FR-18 not cut and cut, once from erasures made while Reconnecting (unrounded until `ready`, then gaps only widen) and once from erasures before the loss (Q26: rounded twice, within FR-23's bounds, from each side of the cut place, a short piece at the cut place going whole), each part's removal sent, a first part left with nothing removed whole, a second part left with nothing never sent; with the Stroke eraser, 004 FR-14's first bullet unchanged. New life — own strokes sent whole with new removals of every part on the drawer's board, the old removals dropped, a stroke started meanwhile not waiting for them. `unsentWhole`. FR-13 to FR-18, FR-21 | Every "own strokes, reconnecting and room lives" edge case of the spec. |
| `test/room_state_test.dart` | `Status.updated` text; no server message moves it; `admits`. FR-33, FR-36 | — |
| `test/room_client_test.dart` | `v` passed through `connect` (via `main.dart`'s builder, checked in the local run). `outdated` on the current attempt while Connecting and while Reconnecting, room full or not: no more attempts in 1 hour, status updated, board kept (notice included), cursors hidden, no controls' callbacks act, a stroke and an erase in progress go no further, nothing sent; a late `outdated` of a timed-out attempt ignored. Stand-in servers (FR-36): `welcome` without `version`, and with another one, while Connecting and while Reconnecting with unsent strokes and removals → the channel closed at once, nothing sent on it (no pong, cursor or change), nothing applied (board, color, tool), never Connected, then as `outdated`; `welcome` with the tab's version → normal admission and readmission; `full` from a server stating no version → 004 FR-4/FR-5; a stand-in that refuses the upgrade (error then done) → keeps its status and trying at 004 FR-2's pace, never updated or room-full, and its later admission stating the tab's version is a first admission or readmission. `hasUnsent` while updated: an unsent stroke drawn before and after the deploy (also partly erased) asks; only removals of others' strokes, or own strokes fully applied, or a stroke erased completely, do not. FR-35: refused after a "deploy" sends none of its unsent strokes; readmitted after a room life ends otherwise (same version) sends them (004 FR-17). Erasing parts while Reconnecting, sent after `ready` (FR-16); the Stroke eraser kept on readmission, drawing and Medium on a first admission (FR-27). Spec 002–004 cases: `welcome` messages gain `version` in the fake server. FR-16, FR-27, FR-32 to FR-36 | A deploy while drawing; a refusal for an attempt already over. |
| `test/spec004_join_test.dart` | The vendored spec 004 `RoomClient` against attempts refused as the 400 appears to a page: stays Connecting (never admitted) and retries 1 s later, still trying after 1 hour (1 s, then 60 s gaps); admitted, then lost, then refused → stays Reconnecting and retries; never room-full, with the room full or not (the 400 comes before the room). FR-32 | A spec 004 tab Connecting or Reconnecting at the deploy. |
| `test/board_screen_test.dart` | The Stroke eraser control after the eraser control on screen and in Tab order, before the size row; the size row while either eraser is selected; Enter and Space; names and selected states for screen readers (neither selected = drawing); focus outline and 3:1 contrast as the other controls; **glyph test** (both glyphs painted at 40 px in one color: ≥ 25% of inked pixels inked in only one). Remaining pieces painted with round ends (pixels: the gap blank, ink on both sides, nothing inside the dot); a cut redraws only its area (pixels outside unchanged, no full rebuild); the cache never keeps an erased part's old picture (a cut stroke compared with a freshly mounted screen). Updated message: exact text exposed as the status, announced once without moving focus, 4.5:1 (status colors), controls hidden, a focused control loses focus and nothing is reachable by Tab in the toolbar, the notice kept. FR-2, FR-5 to FR-7, FR-25, FR-29, FR-33, NFR-3 | A screen-reader user moving through the eraser controls. |
| `tools/measure.test.mjs` | `serpentineStrokeMessages`: 500 points, in its cell; for each width a Medium press at the centre is within cutting distance of it, leaves ≥ 2 pieces (≥ 6 runs of the line farther than c) and is farther than c from every neighbour; every seeded shape (002, spiral, serpentine) ≤ 10,000 px by `lineLengthOf`; `worstCaseRemovals` entries canonical with 500 pieces each, 5 per message ≤ 1024 bytes; `parseLine` for `cut`, `cut-shown`, `status updated`. NFR-1, NFR-2, NFR-6 | — |

Spec 003/004 expectations that change with this spec (listed again in the tasks' Done lines): spec 003's eraser tests that expected the Eraser to remove a whole stroke now select the Stroke eraser (FR-28; the Eraser's own behaviour is new); spec 004's `readmit` case "erased while one stroke → only the removal of n" holds for the Stroke eraser, and gains a sibling for the Eraser (FR-18); spec 004's FR-24 drop applies only to a stroke erased completely (FR-15). Any other changed expectation is listed and justified by an FR.

`check-deployed.mjs` has no unit tests (it runs on import, as today); its probe and the Q1 outcomes are checked by local runs in T9: `--previous-of` prints a version against `npm run dev`, `none` against a scratch `330d559` server and `unknown (<reason>)` against an address with nothing listening, exiting 0 each time; `--browser-before` against that address exits 0; the following checks with `--previous` set to that `unknown` value and that profile print `FAIL 005 FR-35: previous deploy unknown (…)` and the warm-profile FAIL, still run and pass every other line, and exit 1.

Not automated (checked by hand or on the host in T10): the two deploys' scenarios, the manual scenarios, Chrome/Edge/Firefox, the browser's leave dialog, the worst case on the runner.

## Principles check
- **P1** OK: no account; one reload after a deploy.
- **P2** OK with the permanent narrow exception extended to the updated message (spec; MEMORY.md 2026-12-16). Own erasing never waits for the server (the step is local; D5 keeps even unsure strokes' erasures on screen at once).
- **P3** OK: union of runs on every board and the server (D1, D2, D17); rounding by one tab only; versions keep every board on its server's code (D7, D16); P3 order tests extended in T4 and T6.
- **P4** OK with the widened temporary exception (deploys, spec; MEMORY.md 2026-12-16). Partial erasing is the deliberate action P4 names.
- **P5** OK: NFR-1, NFR-2, NFR-5, NFR-6 measured on the runner (D14); worst case recorded.
- **P6** OK, with flags: the parts codec and line length are hand-written twice (pinned by shared cases, D3); the FR-34 browser check adds a step to each deploy (D9); `test/spec004/` adds six copied files (D10). Each is required by the spec's completion criteria.
- **P7** OK with the same flag as 002's constants and 004's join query: the schema defines the messages; the parts format and `v` are described there and implemented by hand in Dart and TypeScript, both checked against `protocol/cases.json`.
- **P8** OK: geometry and runs in `stretches.dart`, board steps in `strokes.dart`, sending and merging in `stroke_outbox.dart`, parsing in `logic.ts`; `index.ts`, `RoomClient`, `main.dart` stay thin.
- **P9** OK: tests first; P3 order tests on client and server; shared cases.
- **P10** OK: every erase and stroke message checked (size, shape, counts, entries); impossible removals ignored; the length cap bounds crafted strokes; joins checked strictly. The version check is not a P10 check (FR-32).
- **P11** OK: no new secret; the version is not secret.
- **P12** OK: see the free-tier check; the backlog stays within spec 004's bound (D6).
- **P13** OK: web-only code stays in `main.dart`.
- **P14** OK: NFR-3 tested (Stroke eraser control, glyph difference, updated message).
- **AGENTS.md** OK: common check in every task; MEMORY.md at T1 and in the last task; nothing for later in the code.

## FR coverage
Spec 005 has no FR-24 of its own (a gap in its numbering); every FR-24 it mentions is spec 002's, 003's or 004's.

| FR | Implemented in | Tested in |
|---|---|---|
| FR-1 | `stretches.dart` (`withinReach`, `clip`, `roundOut`), `strokes.dart` (erase step) | `stretches_test`, `strokes_test`; T10 scenario |
| FR-2 | `stretches.dart` (`remaining`, `polyline`), `board_screen.dart` (painting) | `stretches_test`, `board_screen_test` (pixels) |
| FR-3 | `strokes.dart` (full → whole), `index.ts` (full → deleted) | `strokes_test`, `room.test.ts` |
| FR-4 | `stretches.dart` (isolated spans dropped, clip before rounding) | `stretches_test`, `strokes_test` |
| FR-5 | `strokes.dart` (the stroke keeps its place), `board_screen.dart` | `strokes_test`, `board_screen_test` |
| FR-6 | `board_screen.dart` (size row for either eraser) | `board_screen_test` |
| FR-7 | `stretches.dart`, `board_screen.dart` (dots) | `stretches_test` (FR-7 matrix), `board_screen_test`; T10 scenario |
| FR-8 | `index.ts`, `strokes.dart` (`applyStrokeMessage`) | `room.test.ts`, `strokes_test`; `check-deployed` 005 FR-8 |
| FR-9 | `logic.ts`/`stretches.dart` (`unionRuns`), `index.ts`, `strokes.dart` | `logic.test.ts`, `stretches_test`, `room.test.ts`, `strokes_test` (P3) |
| FR-10 | `index.ts` (board with parts), `stroke_outbox.dart` (`readmit` keeps own removals showing), `board_screen.dart` (D12) | `room.test.ts`, `stroke_outbox_test`, `board_screen_test`; `check-deployed` 005 FR-8 (a later joiner) |
| FR-11 | identities (unchanged), `readmit` (new life drops old removals) | `strokes_test`, `stroke_outbox_test` |
| FR-12 | `logic.ts` (`partsFit`), `index.ts`, `strokes.dart` | `logic.test.ts`, `room.test.ts`, `strokes_test`; `check-deployed` 005 FR-12 |
| FR-13 | `stroke_outbox.dart` (combine, `lostConnection`, packing) | `stroke_outbox_test` (incl. the ceiling) |
| FR-14 | `stroke_outbox.dart` (held runs, `readmit`) | `stroke_outbox_test` |
| FR-15 | `stroke_outbox.dart` (`queueRemovals`) | `stroke_outbox_test`, `room_client_test` |
| FR-16 | `room_client.dart`, `readmit` | `room_client_test`, `stroke_outbox_test`; NFR-6 run |
| FR-17 | `readmit` (new life) | `stroke_outbox_test`, `strokes_test` (P3, restarts) |
| FR-18 | `strokes.dart` (exact spans), `stroke_outbox.dart` (`unsureStrokes`, `readmit`), `stretches.dart` (`splitErased`), `room_client.dart` (at a loss) | `stretches_test`, `stroke_outbox_test`, `room_client_test` |
| FR-19 | `index.ts` (count), `strokes.dart` (`strokeCount`) | `room.test.ts`, `strokes_test`; `check-deployed` 005 FR-19 |
| FR-20 | `strokes.dart` (notice on whole removals only) | `strokes_test`; T10 full-room scenario |
| FR-21 | `stroke_outbox.dart` (seq blocking, unchanged) | `stroke_outbox_test` (ceiling with a stroke behind) |
| FR-22 | `logic.ts` (`parseClientMessage`), `index.ts` | `logic.test.ts`, `room.test.ts`; `check-deployed` 005 FR-22 |
| FR-23 | `stretches.dart` (`roundOut`, `splitErased`), runs everywhere | `stretches_test` (properties), `logic.test.ts`, `stroke_outbox_test` (Q26) |
| FR-25 | `board_screen.dart` | `board_screen_test` |
| FR-26 | `strokes.dart` (finished strokes, new segments only) | `strokes_test` |
| FR-27 | `strokes.dart` (`selectTool`), `room_client.dart` (`toggleStrokeEraser`; tool kept on readmission) | `strokes_test`, `room_client_test`, `board_screen_test` |
| FR-28 | `strokes.dart` (`pieceTouches`, whole removal), `index.ts` | `strokes_test`, `room.test.ts`; `check-deployed` 005 FR-28 |
| FR-29 | `strokes.dart` (one `eraser`), `board_screen.dart` | `strokes_test`, `board_screen_test` |
| FR-30 | `strokes.dart` (`_record`, `lengthBefore`), `stretches.dart` (`lineLength`), `readmit` (second part) | `strokes_test`, `stretches_test`, `stroke_outbox_test` |
| FR-31 | `logic.ts` (`addLength`, `strokeDecision`), `index.ts` | `logic.test.ts`, `room.test.ts`; `check-deployed` 005 FR-31 |
| FR-32 | `index.ts` (entry), `logic.ts` (`parseJoin`) | `room.test.ts`, `logic.test.ts`, `spec004_join_test`, `repo.test.ts`; `check-deployed` 005 FR-32; T10 first-deploy scenario |
| FR-33 | `room_client.dart`, `room_state.dart`, `board_screen.dart`, `stroke_outbox.dart` (`unsentWhole`) | `room_client_test`, `room_state_test`, `board_screen_test`; T10 second-deploy scenario |
| FR-34 | `main.dart` (`TANDEM_VERSION`), `deploy.yml`, build settings (D9) | `check-deployed` 005 FR-34 (warm profile across the deploy, fresh profile, headers); T10 reloads |
| FR-35 | `deploy.yml` (version per run), `check-deployed.mjs` (probe; FAIL when the previous deploy is unknown, Q1), `room_client.dart` (no readmission across versions) | `room_client_test`; `check-deployed` 005 FR-35 (from the second deploy); T9 local runs (Q1 outcomes); T10 |
| FR-36 | `index.ts` (`welcome.version`), `room_client.dart`, `room_state.dart` (`admits`) | `room.test.ts`, `room_client_test` (stand-in servers) |
| NFR-1 | `main.dart` (`cut`, `cut-shown`), `measure.mjs` (005 run) | `measure.test.mjs`; `measure.yml` run (T10) |
| NFR-2 | as NFR-1 | as NFR-1 |
| NFR-3 | `board_screen.dart`, `room_state.dart` | `board_screen_test`, `repo.test.ts` (common check); T10 glance |
| NFR-4 | every spec 001–004 path; tools join with `v` | `check-deployed` 001–004 lines, `measure.mjs` 001–004 results (T10) |
| NFR-5 | `measure.mjs` (003 run with the Stroke eraser) | `measure.yml` run (T10) |
| NFR-6 | `measure.mjs` (5 more 004 trials) | `measure.yml` run (T10) |

## The spec's "For the plan" notes
| Note | Resolved by |
|---|---|
| How removals are described and how erased parts are kept (options A, B, C); FR-13's ceiling | D1, D2, Protocol; 100 messages for the worst case (Estimates); `stroke_outbox_test` ceiling test (T5) |
| NFR-1/NFR-2, board size and join time for the worst case; who rounds | Estimates; D2 (only the erasing tab); worst case recorded in T10; R1 |
| Tab and server measure line length identically; rooms within 10,000 px | D3, `protocol/cases.json`; `measure.test.mjs` checks every seeded shape (T9); `check-deployed`'s strokes pass FR-31 in the local run (T2, T9) |
| Unrounded erasures, which strokes may be cut, splitting into each part's removal | D5, `splitErased`, `readmit` (T3, T6) |
| Resent removals combined (FR-13) | D6 (T5) |
| Measurement room shapes | D14 (T9) |
| Deployed checks and measurement runs join with the deployed version | D11 (T2, T9) |
| Versions: identity, comparison, refusal, statement on admission, previous deploy, how the tab carries its version, outcome against spec 004's server, spec 004 builds and the FR-32 test | D7, D8, D10. Outcome against the live spec 004 server: **refusal** (its `parseJoin` rejects the extra key `v` with HTTP 400 before the room), which the tab retries quietly (FR-36, Q34); spec 004 builds confirmed in T7 |
| FR-34: web build caching | D9 (T8, T9, every deploy) |
| Rollout (record only) | Cloudflare rolls a Worker version out globally within seconds and a running room restarts on the new code; the deployed checks wait up to 60 s for `welcome.version` = the new version (D7); what was seen is recorded in T10 |
| Why FR-17 matters; new removals for the new life | `readmit`, new life (T6) |

## Risks
- **R1. Worst-case join time** (estimate 5 to 9 s on the runner, limit 15 s before a busy tab is removed as stale). T8 measures it locally without a GPU (`--disable-gpu`): over 10 s → stop and report. T10 records it on the runner; if it puts the 15 s limit at risk, it goes back to the user (spec Completion criteria).
- **R2. Caching across the first deploy** (FR-34): if spec 004's build registered a service worker that serves cached files, a spec 004 tab's first reload could bring spec 004's page again. T8 checks the build and the live site (`navigator.serviceWorker.getRegistrations()` on the public address, read-only); if the live build has one, stop and report before T9. The warm-profile check (D9) shows the outcome at every deploy.
- **R3. `wrangler deploy --var`** must set `VERSION` on the uploaded version: checked with `wrangler dev --var VERSION:x` in T9, and on the host by the deployed checks' `--version` (a mismatch makes the run red).
- **R4. Float noise at exactly cutting distance**: D4's 1e-9 px threshold; tests use exactly representable cases.
- **R5. `readmit`'s complexity** (D5, D6): covered by the extended random P3 test with cuts, losses and restarts (T6).
- **R6. The one-shot first-deploy scenario** (spec Q33): attempted once in T10; its fallback evidence is `spec004_join_test`, `room.test.ts` and `check-deployed` 005 FR-32.
- **R7. Headed Chrome in `deploy.yml`** (`xvfb-run`, as `measure.yml`): a few more minutes per deploy; a flaky browser start fails the run, which is then rerun (a rerun is a new version, FR-35).
- **R8. A red run after a successful upload** (Q1 (a)): when the live site can't be read before the upload, the new version is live but the run ends red (FR-35, and FR-34's warm profile if the page didn't load). If it happens at either acceptance deploy in T10, the implementer stops and reports; the user decides whether to deploy again (spec: a red first deploy's rerun can serve as the second deploy). FR-35's evidence is a run in which its line PASSed.

## Order of work
Each step leaves the common check green.
1. MEMORY.md rows; schema, shared cases, `logic.ts` (T1). The server: entry, versions, partial removals, length cap; `v` in the app's and tools' joins (T2).
2. Geometry and runs in Dart (T3); the board: tools, both erasers, received removals, FR-30 (T4).
3. The outbox (T5); unsure strokes and the readmission merge with the extended P3 test (T6).
4. RoomClient and statuses: versions, updated message, spec 004's join handling test (T7).
5. Board screen and `main.dart`, first local run (T8).
6. Tools and the deploy workflow, local runs (T9).
7. Two deploys, measurements, manual acceptance, docs (T10).

## MEMORY.md updates
Rows the implementer adds at the start of T1 (plan approved), with the exact text given with T1: D1 (option B as runs of cut marks; the windowed bit entry), D2 and D3 (only the erasing tab rounds; one line-length formula; `protocol/cases.json`, closing the Known challenges item on the merge logic existing twice), D5 (unsure strokes), D7 and D8 (version identity `<run_id>-<run_attempt>`; refusal forms; the previous-deploy probe; Q1's answer: an unknown previous deploy is deployed over and FR-35's line FAILs, the warm-profile line likewise), D9 (FR-34 caching check), D10 (vendored spec 004 code), D12, D14, D17 (sync model amends plan 004 D13). "Notes for partial erasing" marked settled by plan 005. Current state: plan and tasks approved. T10 adds the results, the live version and the current state.

## Open questions
None open.

- **Q1 (answered 2026-12-17, option (a): "(a) Deploy, mark FAIL").** The run deploys anyway; FR-35's line prints `FAIL 005 FR-35: previous deploy unknown (<reason>)` and the run ends red; the next deploy is checked normally. Applied in Needs approval item 4, D8, D9 (a warm-profile load that fails before the upload, the same condition), Algorithm: Deploy run, Testing strategy, R8. Rejected: (b) stop before uploading; (c) deploy and print SKIP.
  - The question as put, kept for the record: D8's probe answers "unknown" when the live address gives neither `outdated` nor HTTP 400 (for example the site is down or a broken deploy errors on joins). FR-35's deployed check can then not run, and the deploy procedure says every check that runs must pass.
  - (a) Deploy anyway; FR-35's line prints `FAIL 005 FR-35: previous deploy unknown (<reason>)`, so the run ends red and the user sees it; the next deploy is checked normally. A broken live site can still be fixed by deploying.
  - (b) Stop before uploading. Nothing unknown is ever deployed, but a broken live site could not be fixed through the workflow, and there are no local deploys (Q35).
  - (c) Deploy and print `SKIP` with a warning; the run stays green with FR-35 unchecked that time.
  - Suggested: (a). It never blocks a fix, and it never lets an unchecked deploy look green.
