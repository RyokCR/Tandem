# Tasks 002 — Freehand strokes with colors
From spec.md (approved 2026-11-30) and plan.md (approved 2026-12-02; Q1 resolved (a) by the user 2026-12-02: deploy and measure on the branch, merge to `main` after validation). Status: in progress (T1–T2 done; next T3)
Common check after every task: `flutter analyze`, `flutter test` and `npm test` must all pass, run from the repo root (on this Windows machine: `npm.cmd test`; set `$env:NODE_OPTIONS = "--network-family-autoselection-attempt-timeout=2000"` before any npm/npx command that uses the network, see `MEMORY.md`).

Steps marked **[USER]** need the user (commits, pushes, workflow runs, manual browser checks). The implementer prepares everything else, then stops and asks. Never commit or push without the user's explicit yes for that action. No new dependency in any task.

- [x] **T1. Protocol and server stroke logic.** FR-15, FR-16, FR-22, FR-25, FR-26 (P7)
  - Files: `protocol/messages.schema.json` (types `start`, `points`, `end`, `accepted`, `refused`; fields `stroke`, `width`, `points`), `lib/protocol.g.dart` and `server/src/protocol.ts` (regenerated with `npm run gen`), `server/src/logic.ts` (`parseClientMessage` for `start`/`points`/`end`, `strokeDecision`, constants `MAX_STROKE_POINTS`, `MAX_STROKES`, `STROKE_WIDTHS`), `server/test/logic.test.ts`.
  - Done when: the new `logic.test.ts` cases listed in the plan's testing strategy were red, then green (each malformed kind of FR-25, colors 0..9 only, widths 2/4/8 incl. `4.0`, the 0 and 100000 boundaries, 500 points accepted and 501 discarded, refuse at 500 strokes, discard before refuse); spec 001's `logic.test.ts` cases still pass; `npm run gen` leaves no diff and the drift test passes; the common check passes.
  - Done 2026-12-04: the new `logic.test.ts` cases (each FR-25 malformed kind, colors 0..9, widths 2/4/8 incl. `4.0`, 0 and 100000 boundaries, 500 points accepted / 501 discarded, refuse at 500 strokes, discard before refuse) were red, then green; 12 mutations of `logic.ts` each failed at least one case; spec 001's cases still pass; `npm run gen` no diff, drift test passes. Regression found: quicktype's Dart output writes the optional `points` as `[]` when absent, so `pong`/`cursor`/`hide` went out with `"points":[]` and 3 `room_client_test.dart` cases failed (red run shown). User-approved deviation (2026-12-04, option (a)), ahead of T6: `lib/room_client.dart` `_send` now also drops empty lists (no valid client message has empty `points`); the 3 cases pass. Common check: `flutter analyze` no issues; `flutter test` 67 passed; `npm test` 155 passed (4 files); `npx tsc -p tsconfig.json` exit 0.

- [x] **T2. Room on the standard WebSocket API, no behaviour change.** FR-21 (enabler, plan D2); spec 001 FR-2, FR-4, FR-10, FR-11, FR-14 to FR-17, FR-22, FR-24, FR-25 unchanged
  - First: read the current Durable Objects docs (lifecycle / WebSockets) and quote, with the URL, the statement that an object with open standard (non-hibernatable) WebSockets stays in memory; if the docs say otherwise, stop and report. Also check whether this `compatibility_date` replies to a client's close frame automatically.
  - Files: `server/src/index.ts` (participants in a `Map<WebSocket, {color, lastSeenMs, cursorWindow, strokeWindow, drawing}>`, `ws.accept()` with `message`/`close`/`error` listeners, no attachments, no `windows` map), `server/test/room.test.ts` (only the two places that read `getWebSockets()`/attachments now read the `Room` instance via `runInDurableObject`; no assertion changes).
  - No new behaviour, so no red run: spec 001's 9 `room.test.ts` scenarios are the evidence, plus one mutation (e.g. not removing on `close`) shown to fail them.
  - Done when: every spec 001 `room.test.ts` scenario passes unchanged in what it asserts; `node tools/check-deployed.mjs http://localhost:8787` with `npm run dev` prints 9/9 PASS; the docs quote is in this task's Done line; the common check passes.
  - Done 2026-12-04: docs (fetched with curl): https://developers.cloudflare.com/durable-objects/concepts/durable-object-lifecycle/ (dated 2026-10-30) lists "No WebSocket standard API is used" as a condition for hibernation and says "If any of the above conditions is false, the Durable Object remains in-memory"; https://developers.cloudflare.com/durable-objects/platform/limits/ (2026-11-13): "Durable Objects remain active while a request, RPC call, response stream, WebSocket, or pending I/O is in flight."; https://developers.cloudflare.com/durable-objects/platform/pricing/ note 4: "Calling `accept()` on a WebSocket in an Object will incur duration charges for the entire time the WebSocket is connected" (as the free-tier duration estimate assumes; note 5 confirms the 128 MB shared isolate). Caveat: the lifecycle page also says a non-hibernateable object idle for "70-140 seconds of inactivity (no incoming requests or events)" is evicted; the 10 s ping alarm and pongs are events every 10 s while anyone is in the room, so that gap never occurs (D2 holds). Close frames: https://developers.cloudflare.com/workers/configuration/compatibility-flags/ `web_socket_auto_reply_to_close` is the default as of 2026-04-07, so at our `2026-06-01` the runtime replies itself; seen in a temporary probe: a clean client close fires `close` 1000 with `readyState` already CLOSED, then `error` ("Network connection lost"), so `remove()` runs twice and its Map guard sends one `hide`. `index.ts`: participants in a `Map<WebSocket, {color, lastSeenMs, cursorWindow}>` (strokeWindow/drawing come in T3), `ws.accept()` with `message`/`close`/`error` listeners, no attachments, no `windows` map; `send` skips a socket that is not OPEN (the old `participants()` filter); `start`/`points`/`end` are discarded as in spec 001 until T3 (since T1 a valid `start` was forwarded as `hide`, untested). `room.test.ts`: the four reads of `getWebSockets()`/attachments (lifetime test, heartbeat test) read `room.participants` via `runInDurableObject`, assertions unchanged; red run against the Hibernation Room: 2 failed, 7 passed (`participants` undefined). One new scenario (a leave sends one `hide`, a reused color is not hidden) failed against an unguarded `error` listener mutation. Mutations: no removal on `close` alone passes (the `error` event removes); no removal on `close` or `error` fails 2 scenarios (FR-14/FR-25 admission, FR-22 lifetime); files restored, same MD5. Green: workers 10 passed (3 runs). `npm run dev` + `node tools/check-deployed.mjs http://localhost:8787`: 9/9 PASS. Common check: `flutter analyze` no issues; `flutter test` 67 passed; `npm test` 156 passed (4 files); `npx tsc -p tsconfig.json` exit 0.

- [ ] **T3. Strokes in the Room.** FR-15 to FR-21, FR-25, FR-26, FR-27
  - First: read the Durable Objects CPU limit per event on the Workers Free plan; if a 500-stroke join (stored strings, plan D5) may exceed it, report before T9.
  - Files: `server/src/index.ts` (strokes in memory, `accepted`/`refused`, forwarding with the stroke number, the board on join, `finish` on `end` and in `remove`, cleared when the last participant goes, FR-27 window and `remove`), `server/test/room.test.ts`.
  - Done when: the new `room.test.ts` scenarios listed in the plan were red, then green: `accepted(0)` to the drawer and `start`/`points`/`end` with the number to the others, never to the drawer; numbers in acceptance order across drawers; a joiner gets each finished stroke as `start` with all points plus `end` and a stroke in progress as drawn so far, then its next points; a clean leave or an alarm removal mid-stroke sends `end(n)` then `hide`; everyone leaves → a rejoin gets only `welcome`; each FR-25 kind not forwarded, nothing back, socket open; at 500 strokes exactly `refused` to the sender only, socket open, not counted for FR-27; the 31st accepted stroke message within 1 s closes the sender and the others get 29 points, `end`, `hide`; a cursor flood still only discarded (spec 001 FR-17). Spec 001's scenarios still pass. The common check passes.

- [ ] **T4. Client board logic.** FR-1, FR-2, FR-3, FR-8, FR-9, FR-12, FR-13, FR-17, FR-18, FR-19, FR-20, FR-22, FR-23, FR-24, FR-28 (P3, P9)
  - Files: `lib/strokes.dart` (`Stroke`, `Board`, `emptyBoard`, `admittedBoard`, `applyStrokeMessage`, `pressStroke`, `moveStroke`, `releaseStroke`, `endOwnStroke`, `strokeCount`, `finishedPrefix`, `overBoard`, rounding to 0.1), `test/strokes_test.dart`.
  - Done when: the `strokes_test.dart` cases listed in the plan were red, then green, including the 16 ms boundary (15 ms dropped, 16 recorded), the release point only if different, a click as one point, the end at 500 points, FR-28 (moving back over the board draws nothing until a new press), FR-23 at 500 strokes, `refused` removing an already-ended stroke, and the **P3 order test** (drawer, observer and joiner boards end identical); each rule shown able to fail by at least one mutation; the common check passes.

- [ ] **T5. Stroke outbox.** FR-15, FR-16
  - Files: `lib/stroke_outbox.dart` (`StrokeOutbox`, `nextStrokeSend`), `test/stroke_outbox_test.dart`.
  - Done when: the `stroke_outbox_test.dart` cases listed in the plan were red, then green: first send at once, never < 50 ms apart (start and end included), ≤ 10 points per send in order with none lost (25 points → 10, 10, 5), the end out ≤ 50 ms after it is queued, no wake when empty, ≤ 1024 bytes with 10 points at 100000 (a test helper that loops on wakes fails with a clear message instead of hanging, as spec 001 T5); the common check passes.

- [ ] **T6. RoomClient drawing.** FR-1, FR-2, FR-3, FR-5, FR-6, FR-8, FR-12, FR-15, FR-16, FR-17, FR-19, FR-24, FR-27
  - Files: `lib/room_client.dart` (`board` notifier, `strokeDown`/`strokeMove`/`strokeUp`, `selectColor`/`selectWidth`, outbox pump and timer, stroke messages from the server, loss handling), `test/room_client_test.dart`.
  - Done when: the new `room_client_test.dart` cases listed in the plan were red, then green under `fake_async`: welcome selects the welcome color and width 4; nothing happens unless Connected; a drawn stroke reaches the wire as `start`, `points` (≤ 10), `end`, ≥ 50 ms apart, with own points on the board before any reply; server stroke messages update the board; `refused` removes the stroke and sets the notice at once; a loss mid-stroke ends it, keeps every stroke, sends nothing more; a server close → Disconnected at once. Spec 001's 14 cases still pass. The common check passes.
  - Note (from T1): `_send` already drops empty lists as well as nulls (quicktype writes absent `points` as `[]`); covered by spec 001's wire-format cases.

- [ ] **T7. Board screen: strokes, drawing and wiring; first local run.** FR-1 to FR-6, FR-10, FR-14, FR-17, FR-18, FR-19, FR-28, NFR-4 (plan D7)
  - Files: `lib/board_screen.dart` (strokes layer with the finished-prefix image cache under the cursors layer; one `Listener`/`MouseRegion` around the whole board area; primary button or touch; `overBoard` with no excluded rectangles yet), `lib/main.dart` (pass `client.board` and the stroke callbacks), `test/board_screen_test.dart` (helper gains the new arguments; new cases).
  - First: check that `Picture.toImageSync` works in the web build (CanvasKit); if not, stop and report.
  - Done when: the new `board_screen_test.dart` drawing and painting cases listed in the plan were red, then green (order, colors, widths, round caps and joins, the dot, clipping, cursors above, cache image for the finished prefix, strokes kept when Disconnected, primary only, off-board moves end, touch); spec 001's cases still pass; with `npm run dev`, **[USER]** (or the implementer with the built-in browser) checks at `http://localhost:8787` in two browsers on one link: A draws, B sees the stroke appear while A draws in A's color and width 4; B draws across it and both boards stack them the same; a third tab sees both; dragging off the board ends the stroke and coming back with the button held draws nothing; dragging out of the browser window ends the stroke (report what the browser does); the cursors still show. The common check passes.

- [ ] **T8. Color and width controls, stroke-limit notice.** FR-7, FR-8, FR-9, FR-11, FR-12, FR-13, FR-23, FR-24, NFR-3 (plan D8)
  - Files: `lib/board_screen.dart` (toolbar of 13 controls, notice, both as excluded rectangles for `overBoard`), `lib/colors.dart` (`strokeColorNames`), `lib/main.dart` (`selectColor`/`selectWidth` callbacks), `test/board_screen_test.dart`, `server/test/repo.test.ts` (ring/outline/width-line and check-mark contrast).
  - Done when: the new `board_screen_test.dart` control and notice cases and the `repo.test.ts` contrast checks were red, then green: controls only while Connected; Tab order over the 13; names and `selected` in semantics; Enter and Space select; the ring (and check mark for colors) on the selected one; the outline on the focused one; pressing a control selects without drawing and moving onto it ends a stroke while the cursor is still reported; the notice's exact text, exposed, announced once, focus unchanged, still shown when Disconnected; with `npm run dev`, **[USER]** (or the implementer) checks in a browser that the controls select with the mouse and the keyboard and the next stroke uses them, and that a change mid-stroke leaves that stroke as it was. The common check passes.

- [ ] **T9. Measurement and deployed-check tools.** NFR-1, NFR-2, NFR-4; FR-15 to FR-21, FR-25 to FR-27 (plan D10, D11, D12)
  - Files: `lib/main.dart` (`?measure` lines `tandem:point`, `tandem:point-shown`, `tandem:board`), `tools/measure.mjs` (`strokeMessages`, seeding with 8 sockets answering pings, spec 002 NFR-1, NFR-2 and NFR-4 after spec 001's NFR-1 and NFR-2, each labelled `001`/`002`, exit 1 on any FAIL, `bringToFront()` before moving), `tools/measure.test.mjs`, `tools/check-deployed.mjs` (spec 002 checks in a second fresh room, printed `002 FR-x`).
  - Done when: `measure.test.mjs` (new `parseLine` kinds, `strokeMessages`) was red, then green; each new `check-deployed` check was shown to fail against a temporary server mutation under `npm run dev` (file restored, same MD5, as spec 001 T9); with `npm run dev` and the installed Chrome, `node tools/measure.mjs http://localhost:8787` prints all five results (local numbers are a tool check only; report the seeding time and any `mouse.move` slowdown) and `node tools/check-deployed.mjs http://localhost:8787` prints every line PASS (9 spec 001 + the spec 002 lines); `measure.yml` and `deploy.yml` need no change (if they do, stop and report). The common check passes.

- [ ] **T10. Deploy, measure, manual acceptance and docs.** FR-1 to FR-28 (all), NFR-1 to NFR-4; spec 001 NFR-2 to NFR-6 re-checked (NFR-4)
  - Steps (Q1 resolved (a) by the user 2026-12-02: workflows run on the branch):
    1. **[USER]** Approve the commit (the implementer shows the file list first), then separately the push of `spec/002-freehand-strokes`. The push runs `ci.yml`; report that it is green on Flutter 3.44.2 (spec 001 NFR-6).
    2. **[USER]** Actions → "deploy" → Run workflow, "Use workflow from" `spec/002-freehand-strokes`; report that it is green and paste the `check-deployed` lines (all PASS, spec 001 and 002) and the `Current Version ID` line. The implementer confirms read-only with `npx.cmd wrangler deployments list --json` that the new version is at 100%.
    3. **[USER]** Then "measure" on the same branch with the default address; report green and paste the network figures and the five results: spec 001 NFR-1 and NFR-2, spec 002 NFR-1 (p95 ≤ 250 ms over ≥ 200 points), NFR-2 (median of 5 ≤ 5 s), NFR-4 (cursor p95 ≤ 250 ms over ≥ 200 updates with 500×500 strokes). If the seeding is cut short by FR-27 or the job fails, stop and report.
    4. **[USER]** On `https://tandem.ryokwr.workers.dev`, the completion scenario in each pair of Chrome, Edge and Firefox: A selects a color and a width and draws, B sees it appear while A draws in that color and width; B draws across it, both boards show the same stacking; a third tab C joins and sees both; A's and B's cursors still show to each other while drawing (spec 001 NFR-5, FR-1 to FR-19).
    5. **[USER]** In one browser pair: a click makes a dot; right and middle buttons draw nothing; pressing a control draws nothing and moving onto it ends the stroke; dragging off the board or out of the window ends it, and coming back with the button held draws nothing; changing the color with the keyboard mid-stroke leaves that stroke unchanged; B reloads and sees the strokes again; DevTools offline on A → Disconnected within 30 s, A's strokes stay, its controls disappear and pressing draws nothing; everyone leaves, the same link opens an empty board (FR-3 to FR-6, FR-9, FR-19, FR-21, FR-28).
    6. **[USER]** Cloudflare dashboard: still the Workers Free plan, no paid add-ons (spec 001 NFR-4).
    7. Implementer: `MEMORY.md` (decision rows: protocol additions, D2 reversing 001-D6 with the free-tier numbers, D4 rounding, D10 seeding; current state) and `CLAUDE.md` (Status).
  - Done when: every step's result is recorded in this task's Done line (failures listed); the common check passes. Merging to `main` (Q1 (a)) follows validation and is the user's step.

## FR coverage
| FR | Tasks |
|---|---|
| FR-1 | T4, T6, T7, T10 |
| FR-2 | T4, T6, T7, T10 |
| FR-3 | T4, T6, T7, T10 |
| FR-4 | T7, T10 |
| FR-5 | T6, T7, T10 |
| FR-6 | T6, T7, T10 |
| FR-7 | T8, T10 |
| FR-8 | T4, T6, T8, T10 |
| FR-9 | T4, T8, T10 |
| FR-10 | T7, T10 |
| FR-11 | T8, T10 |
| FR-12 | T4, T6, T8, T10 |
| FR-13 | T4, T8, T10 |
| FR-14 | T7, T10 |
| FR-15 | T1, T3, T5, T6, T9, T10 |
| FR-16 | T1, T3, T5, T6, T9, T10 |
| FR-17 | T3, T4, T6, T7, T9, T10 |
| FR-18 | T3, T4, T7, T9, T10 |
| FR-19 | T3, T4, T6, T7, T9, T10 |
| FR-20 | T3, T4, T9, T10 |
| FR-21 | T2, T3, T9, T10 |
| FR-22 | T1, T4, T10 |
| FR-23 | T4, T8, T10 |
| FR-24 | T4, T6, T8, T10 |
| FR-25 | T1, T3, T9, T10 |
| FR-26 | T1, T3, T9, T10 |
| FR-27 | T3, T6, T9, T10 |
| FR-28 | T4, T7, T10 |
| NFR-1 | T9, T10 |
| NFR-2 | T9, T10 |
| NFR-3 | T8 (common check) |
| NFR-4 | T7, T9, T10 |
