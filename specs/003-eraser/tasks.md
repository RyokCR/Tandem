# Tasks 003 — Eraser
From spec.md (approved 2026-12-05) and plan.md (approved 2026-12-06, with tasks.md; Q1 answered (a) by the user 2026-12-06: large erases on a crowded board accepted as a known limit, see `MEMORY.md`). Status: in progress (T1 done)
Common check after every task: `flutter analyze`, `flutter test` and `npm test` must all pass, run from the repo root (on this Windows machine: `npm.cmd test`; set `$env:NODE_OPTIONS = "--network-family-autoselection-attempt-timeout=2000"` before any npm/npx command that uses the network, see `MEMORY.md`).

Steps marked **[USER]** need the user (commits, pushes, workflow runs, manual browser checks). The implementer prepares everything else, then stops and asks. Never commit or push without the user's explicit yes for that action. No new file and no new dependency in any task (plan: Files).

- [x] **T1. Protocol and server erase parsing.** FR-20, FR-29 (P7; plan D1, D2)
  - Files: `protocol/messages.schema.json` (type `erase`; field `strokes`, integers 0–9007199254740991; `stroke`'s range 0–9007199254740991, described as the stroke's identity), `lib/protocol.g.dart` and `server/src/protocol.ts` (regenerated with `npm run gen`), `server/src/logic.ts` (`parseClientMessage` for `erase`; `MAX_ERASE_STROKES = 10`, `MAX_STROKE_ID = Number.MAX_SAFE_INTEGER`), `server/test/logic.test.ts`.
  - Done when: the new `logic.test.ts` cases listed in the plan were red, then green (1 and 10 identities, 0 and 9007199254740991, `1.0` accepted; 0 or 11 identities, a duplicate, −1, 1.5, `"1"`, 9007199254740992, `null`, extra/missing keys, a non-array, 1025 bytes rejected); spec 001/002 cases still pass; `npm run gen` leaves no diff and the drift test passes; `room_client_test.dart`'s wire-format cases still pass (the regenerated Dart writes an absent `strokes` as `[]`, which `_send` already drops); the common check passes.
  - Done 2026-12-06: schema: type `erase`, field `strokes` (integers 0–9007199254740991), `stroke` 0–9007199254740991 described as the stroke's identity; `npm run gen` regenerated `lib/protocol.g.dart` (`strokes` as `List<int>?`, written as `[]` when absent, which `_send` already drops) and `server/src/protocol.ts`. `logic.ts`: `MAX_ERASE_STROKES = 10`, `MAX_STROKE_ID = Number.MAX_SAFE_INTEGER`, `parseClientMessage` returns `{type: "erase", strokes}` for keys exactly `strokes,type` and 1–10 distinct integers in 0..`MAX_STROKE_ID`. 26 new `logic.test.ts` cases (limits; 1 and 10 identities, 0, 9007199254740991, `1.0`, key order, exactly 1024 bytes accepted; 0 and 11 identities, duplicate, −1, 1.5, `"1"`, 9007199254740992, `null` identity, `strokes` null, `1e999`, nested array, extra keys `stroke`/`points`, missing `strokes`, non-array number/object, 1025 bytes, `strokes` on `end` rejected). Red run: 8 failed (limits undefined, the 6 accepts and the 1024-byte accept return null), 154 passed (the rejects passed trivially since `erase` was an unknown type). Mutations of `logic.ts`, each caught, file restored with the same MD5: no duplicate check (1 failed), no max count (1), no min count (1), no upper bound (1), no integer check (4), no keys check (2). Deviation (one line, outside T1's files): `server/src/index.ts` discards a parsed `erase` until T2, since otherwise it reached `strokeDecision` (a type error, and while drawing an `erase` would have ended the stroke like an `end`). `npm run gen` no further diff, drift test passes; `room_client_test.dart` wire-format cases pass. Common check: `flutter analyze` no issues; `flutter test` 132 passed; `npm test` 205 passed (4 files); `npx tsc -p tsconfig.json` exit 0.

- [ ] **T2. Room: stroke identities and erase.** FR-14, FR-15, FR-16, FR-17, FR-18, FR-21, FR-22, FR-28, FR-29 (plan D2, D3)
  - Files: `server/src/index.ts` (`strokes` as a `Map<identity, Stroke>` plus `nextStroke`, reset when the room empties; `strokes.size` for the 500 count; `erase`: stroke window first, then remove finished present strokes, forward only those, nothing back), `server/test/room.test.ts`.
  - Done when: the new `room.test.ts` scenarios listed in the plan were red, then green (forward of exactly the removed identities and nothing to the eraser; joiner never sees an erased stroke; ignored names; two erasers of one stroke; full room → erase → start accepted with identity 500; repeated erase removes nothing; FR-20 kinds discarded and not counted; erases count toward FR-27 and the 31st closes the socket unapplied; everyone leaves → identities restart at 0); spec 001/002 scenarios still pass (internal reads through the map, assertions unchanged); each new rule shown able to fail by a mutation (file restored, same MD5); `npm run dev` + `node tools/check-deployed.mjs http://localhost:8787` still 18/18 PASS; the common check passes.

- [ ] **T3. Client board: identities with gaps, server erase, answers.** FR-14, FR-16, FR-18, FR-19, FR-28, FR-29 (P3, P9; plan D4)
  - Files: `lib/strokes.dart` (`Board.answered`; `applyStrokeMessage`: `start` above the last identity, `points`/`end`/`erase` by identity, `accepted`/`refused` by `answered`, notice hidden by a server erase below 500), `test/strokes_test.dart` (spec 002 expectations changed as the plan lists; the test Room model gains identities and erases).
  - Done when: the plan's `strokes_test.dart` cases for these rules were red, then green, including `accepted`/`refused` for an own stroke already removed from the board, and the **extended P3 order test** (300 random interleavings with erases by two drawers, an observer and a late joiner: every board equals the server's strokes in identity order); each rule shown able to fail by a mutation; the common check passes.

- [ ] **T4. Client board: tools and erase gestures.** FR-2, FR-3, FR-4, FR-5, FR-6, FR-7, FR-8, FR-9, FR-10, FR-19, FR-24, FR-25, FR-26, FR-31 (plan D6, D8)
  - Files: `lib/strokes.dart` (`Board.erasing`, `eraser`, `erase`; `admittedBoard`, `withSelection`, `withEraser`; `BoardStep`, `pressBoard`/`moveBoard`/`releaseBoard`, `endErase`, `erasingGesture`, `touches`, `strokeBounds`, `planCache`; FR-31 in `pressStroke`), `test/strokes_test.dart`.
  - Done when: the plan's `strokes_test.dart` cases for these rules were red, then green: stacked strokes all removed, in-progress ones kept, no notice and no stroke on a press while erasing, a fast move erasing both strokes it passes, each size inclusive at exactly 4/12/24 + width/2 and not 0.1 beyond, size kept for the erase in progress, off the board ends it and coming back erases nothing, tool change mid-gesture continues it, a second press ignored, the notice hidden by an own erase below 500 only and by starting a stroke, `touches` (one-point, parallel, crossing, degenerate), `strokeBounds`, `planCache` (append, removal, both, mismatch); each rule shown able to fail by a mutation; `RoomClient` still compiles against the old calls (wired in T6); the common check passes.

- [ ] **T5. Outbox: erase sends, held removals, held strokes, answer timeout.** FR-12, FR-13, FR-30, FR-32 (plan D5)
  - Files: `lib/stroke_outbox.dart` (`OutboxItem`, the new `StrokeOutbox` fields, `queueStroke`, `queueRemovals`, `answerStart`, `nextStrokeSend` with erase merging, seq blocking, `expired` and the deadline wake; `maxErasePerSend`, `answerTimeoutMs`), `test/stroke_outbox_test.dart` (spec 002 cases built through `queueStroke`, assertions unchanged; a test helper that loops on wakes fails with a clear message instead of hanging); `lib/room_client.dart` only as far as needed to compile (queue through `queueStroke`; behaviour unchanged until T6).
  - Done when: the plan's `stroke_outbox_test.dart` cases were red, then green: erase messages of ≤ 10 in removal order sharing the 50 ms spacing, each ≤ 50 ms after the later of its removal and the previous send, 25 removals → 10, 10, 5, ≤ 1024 bytes at the largest identities; a held removal released behind its stroke's `end` and dropped on refusal; a stroke started behind a held removal sends nothing until it is released and sent or dropped, then within 50 ms; later removals pass it; held strokes in start order; `expired` at exactly 5000 ms after the start was sent (not 4999), never while that start is unsent; the random interleaving test; each rule shown able to fail by a mutation; the common check passes.

- [ ] **T6. RoomClient erasing.** FR-2, FR-3, FR-4, FR-7, FR-8, FR-9, FR-11, FR-12, FR-13, FR-14, FR-22, FR-24, FR-30, FR-32
  - Files: `lib/room_client.dart` (`strokeDown`/`strokeMove`/`strokeUp` through `pressBoard`/`moveBoard`/`releaseBoard`; removals to `queueRemovals`; `accepted`/`refused` to `answerStart` with `board.answered`; `erase` from the server; `toggleEraser`, `selectEraserSize`; `expired` → lost; shutdown ends the erase), `test/room_client_test.dart`.
  - Done when: the plan's new `room_client_test.dart` cases were red, then green under `fake_async` (admission selects drawing and 12; nothing unless Connected; an erase press empties the board's stroke at once and puts `{"strokes":[n],"type":"erase"}` on the wire; nothing for an empty press; own stroke erased before `accepted`: `erase` only after `accepted` and after its `end`, a stroke started meanwhile after it; `refused`: no `erase`, notice shown; no answer 5 s after the start → Disconnected at once, cursors hidden, the held stroke never sent; server `erase` applied; loss mid-erase keeps the removals on the board and sends nothing more); spec 001/002 cases still pass; each wiring shown able to fail by a mutation; the common check passes.

- [ ] **T7. Strokes layer: dropping erased strokes from the image cache.** FR-14, FR-15, NFR-1, NFR-4 (plan D7)
  - Files: `lib/board_screen.dart` (`_StrokeCache` keeps identities with their bounds; `_Strokes.paint` uses `planCache` and redraws only the removed area), `test/board_screen_test.dart`.
  - Done when: the plan's cache cases were red, then green (no pixel of the erased stroke left in the cache image; an overlapping stroke under and over it keeps its pixels in order; strokes outside the area unchanged; no full rebuild on a removal); spec 002's painting cases still pass; each rule shown able to fail by a mutation; a temporary local probe (not committed, file restored with the same MD5): with `npm run dev`, Chrome started with `--disable-gpu` and a 500×500 room seeded by a scratch script in the plan's grid layout, the time from an erase press to the end of the frame that no longer shows the stroke, over at least 20 single-stroke presses, is reported (if above about 50 ms, stop and report before T8), plus a look at a dpr-1.25 window for seams; the common check passes.

- [ ] **T8. Eraser controls, erasing pointer rules, notice announcements; first local run.** FR-1, FR-3, FR-4, FR-5, FR-7, FR-8, FR-9, FR-19, FR-23, FR-25, FR-27, NFR-2 (plan D8, Interface)
  - Files: `lib/board_screen.dart` (eraser control after Thick; the size row while erasing, 64 px, dots 8/24/48, rings; `onToggleEraser`, `onSelectEraserSize`; excluded rectangles per `erasingGesture`; the notice announced on each hidden → shown), `lib/main.dart` (`client.toggleEraser`, `client.selectEraserSize`; no-ops on the invalid-link screen), `test/board_screen_test.dart` (the helper gains the two callbacks; new cases).
  - Done when: the plan's new `board_screen_test.dart` control and pointer cases were red, then green (positions; Tab order over 14 controls while drawing and 17 while erasing; names, `selected`, groups; Enter/Space; the dot diameters and rings; colors and widths keep their ring while erasing; pressing a control never erases; a press on the notice erases only while erasing; moving onto a control ends an erase; the notice announced again after it reappears); spec 001/002 cases still pass; each rule shown able to fail by a mutation; with `npm run dev`, the implementer (built-in browser) or **[USER]** checks two tabs on one link: A selects the eraser, sees the three dots with Medium ringed, erases one of B's strokes by a press and two of its own with one Large drag, and the strokes disappear on A at once and then on B; A picks a color, draws, and selecting the eraser again shows Large still selected; a third tab doesn't see the erased strokes; the common check passes.

- [ ] **T9. Measurement and deployed-check tools.** NFR-1, NFR-4; FR-14, FR-15, FR-17, FR-18, FR-20, FR-21, FR-29 (plan D9, D10)
  - Files: `lib/main.dart` (`?measure` only: `tandem:erase <t> <identity>` for each stroke an own press or move removes, logged in the pointer handler; `tandem:erased-shown <t> <identity>` after the first frame without a stroke that the previous frame showed; `point-shown` keyed by identity), `tools/measure.mjs` (`gridStrokeMessages`, `gridCenter`, `matchByStroke`; `seed` takes the message generator; the erase run after spec 002's results: a grid room seeded, two tabs in their own windows, seeders leave, the board offset read from a `sent` line, a click on the eraser control, 120 presses on targets in grid rows 3–7 at least 150 ms apart; FAIL with a clear message unless each press logs exactly one `erase`; `003 NFR-1` p95 ≤ 250 ms and `003 NFR-4` p95 ≤ 100 ms over ≥ 100 strokes; exit 1 on any FAIL), `tools/measure.test.mjs`, `tools/check-deployed.mjs` (`003 FR-14`, `FR-15`, `FR-17`, `FR-18`, `FR-20`, `FR-21`, `FR-29` in fresh rooms).
  - Done when: `measure.test.mjs`'s new cases were red, then green (incl. every target's clearance > 16 px); each new `check-deployed` line shown to fail against a temporary server mutation under `npm run dev` (files restored, same MD5); with `npm run dev` and the installed Chrome, `node tools/measure.mjs http://localhost:8787` prints every result (spec 001, 002 and 003; local numbers are a tool check only) and `node tools/check-deployed.mjs http://localhost:8787` prints every line PASS (9 + 9 + 7); `measure.yml` and `deploy.yml` need no change (if they do, stop and report); the common check passes.

- [ ] **T10. Deploy, measure, manual acceptance and docs.** FR-1 to FR-32 (all), NFR-1 to NFR-4
  - Steps (plan "Needs approval" 6: workflows run on the branch):
    1. **[USER]** Approve the commit (the implementer shows the file list first), then separately the push of `spec/003-eraser`; report that `ci.yml` is green.
    2. **[USER]** Actions → "deploy" → Run workflow from `spec/003-eraser`; report green and paste the `check-deployed` lines (all PASS: 001, 002, 003) and the `Current Version ID`. The implementer confirms read-only with `npx.cmd wrangler deployments list --json` that it is at 100%.
    3. **[USER]** "measure" on the same branch; report green and paste the network figures and every result: spec 001 NFR-1, NFR-2; spec 002 NFR-1, NFR-2, NFR-4; spec 003 NFR-1 (p95 ≤ 250 ms) and NFR-4 (p95 ≤ 100 ms) over ≥ 100 erased strokes. If either 003 result fails, stop and report (spec Q19: the plan goes back to the user).
    4. **[USER]** On `https://tandem.ryokwr.workers.dev`, the first completion scenario with A and B in two different browsers among Chrome, Edge and Firefox, and the app opened in all three (spec 001 NFR-5).
    5. **[USER]** The full-room scenario: the implementer fills a fresh room to 500 strokes with a scratch script (not committed) and gives the link; A and B each press to draw and see the notice; A erases one stroke: A's notice hides, then B's; A draws a stroke and B sees it.
    6. **[USER]** Cloudflare dashboard: still the Workers Free plan, no paid add-ons (spec 001 NFR-4).
    7. Implementer: `MEMORY.md` (decision rows for the plan: D1/D2 protocol change, D5 outbox, D7 area redraw with Q1's answer, D9 measurement; current state) and `CLAUDE.md` (Status).
  - Done when: every step's result is recorded in this task's Done line (failures listed); the common check passes. Merging to `main` follows validation and is the user's step.

## FR coverage
| FR | Tasks |
|---|---|
| FR-1 | T8, T10 |
| FR-2 | T4, T6, T10 |
| FR-3 | T4, T6, T8, T10 |
| FR-4 | T4, T6, T8, T10 |
| FR-5 | T4, T8, T10 |
| FR-6 | T4, T10 |
| FR-7 | T4, T6, T8, T10 |
| FR-8 | T4, T6, T8, T10 |
| FR-9 | T4, T6, T8, T10 |
| FR-10 | T4, T10 |
| FR-11 | T6, T10 |
| FR-12 | T5, T6, T10 |
| FR-13 | T5, T6, T10 |
| FR-14 | T2, T3, T6, T7, T9, T10 |
| FR-15 | T2, T7, T9, T10 |
| FR-16 | T2, T3, T10 |
| FR-17 | T2, T9, T10 |
| FR-18 | T2, T3, T9, T10 |
| FR-19 | T3, T4, T8, T10 |
| FR-20 | T1, T2, T9, T10 |
| FR-21 | T2, T9, T10 |
| FR-22 | T2, T6, T10 |
| FR-23 | T8, T10 |
| FR-24 | T4, T6, T10 |
| FR-25 | T4, T8, T10 |
| FR-26 | T4, T10 |
| FR-27 | T8, T10 |
| FR-28 | T2, T3, T10 |
| FR-29 | T1, T2, T3, T9, T10 |
| FR-30 | T5, T6, T10 |
| FR-31 | T4, T10 |
| FR-32 | T5, T6, T10 |
| NFR-1 | T7, T9, T10 |
| NFR-2 | T8 (common check) |
| NFR-3 | T9, T10 |
| NFR-4 | T4, T7, T9, T10 |
