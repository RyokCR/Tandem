# Tasks 001 — Shared room with live cursors
From spec.md (approved 2026-11-25) and plan.md (approval pending). Status: not started
Common check after every task: `flutter analyze`, `flutter test` and `npm test` must all pass, run from the repo root.

Steps marked **[USER]** need the user (accounts, logins, deploys, pushes, manual browser and screen-reader checks). The implementer prepares everything else, then stops and asks. Never commit or push without the user's explicit yes for that action.

- [ ] **T1. Scaffold the Flutter web app, the Worker and CI.** NFR-6, FR-18, NFR-4
  - Files: `flutter create --platforms web --project-name tandem .` output (`pubspec.yaml`, `analysis_options.yaml`, `lib/main.dart`, `test/widget_test.dart`, `web/`, `.gitignore`); `package.json`, `package-lock.json`, `tsconfig.json`, `vitest.config.ts` (projects `workers` and `node`), `wrangler.jsonc`, `worker-configuration.d.ts`, `server/src/index.ts` (stub `fetch` returning 404 and an empty `Room` class), `server/test/room.test.ts` (one smoke test: `SELF.fetch` of `/ws/x` gets a response), `.github/workflows/ci.yml`; `.gitignore` gains `node_modules/` and `.wrangler/`.
  - No logic yet, so no red run: the smoke tests only prove the toolchains work.
  - Done when: the common check passes on a clean checkout without `build/web` (as CI will run it); `npm run dev` serves the Flutter template page at `http://localhost:8787`; `ci.yml` runs the three checks `on: [push, pull_request]` (its GitHub result is checked in T10).

- [ ] **T2. Protocol schema, generated code and the room-ID rule.** FR-1, FR-3 (P7)
  - Files: `protocol/messages.schema.json`, `protocol/gen.mjs`, `protocol/room-ids.json`, `lib/protocol.g.dart`, `server/src/protocol.ts`, `lib/room_id.dart`, `server/src/logic.ts` (`isValidRoomId` only), `test/room_id_test.dart`, `server/test/logic.test.ts`, `server/test/repo.test.ts` (drift check), `analysis_options.yaml` (exclude the generated file), `package.json` (`gen` script, `quicktype-core`).
  - Done when: `npm run gen` leaves no diff; the drift test fails after editing the schema without regenerating (red run shown) and passes after `npm run gen`; Dart and TypeScript `isValidRoomId` pass every case in `room-ids.json`; `newRoomId` tests pass (well-formed, all 64 characters reachable through a fake `Random`).

- [ ] **T3. Server pure logic.** FR-4, FR-10, FR-15, FR-16, FR-17, FR-25
  - Files: `server/src/logic.ts` (`parseClientMessage`, `pickColor`, `allowUpdate`, `isStale`, constants), `server/test/logic.test.ts`.
  - Done when: the `logic.test.ts` cases listed in the plan's testing strategy were red, then green (every malformed kind of FR-16, the range boundaries 0 and 100000, the 31st update within 1 s refused, colors 0..9 then null, the 15 s staleness boundary).

- [ ] **T4. Room Durable Object and Worker routing.** FR-2, FR-4, FR-10, FR-11, FR-14, FR-15, FR-16, FR-17, FR-22, FR-24, FR-25
  - Files: `server/src/index.ts`, `server/test/room.test.ts`.
  - Done when: the `room.test.ts` scenarios listed in the plan were red, then green: 10 admitted with distinct colors, 11th gets `full` and is closed; cursor and hide forwarded to others with the sender's fixed color, never to the sender; close → `hide(color)` to the others and the slot is free again; invalid messages and the 31st burst update not forwarded while the sender stays connected; bad room ID → 400; case-different IDs are separate rooms; everyone leaves then rejoin → color 0 and nothing received; the alarm sends `ping` and removes a socket with an old `lastSeenMs`, sending `hide` to the others.

- [ ] **T5. Client pure logic and colors.** FR-4, FR-5, FR-6, FR-8, FR-9, FR-10, FR-12, FR-14, FR-15, FR-19, FR-20, FR-21, FR-23, NFR-3
  - Files: `lib/room_state.dart`, `lib/throttle.dart`, `lib/colors.dart`, `test/room_state_test.dart`, `test/throttle_test.dart`, `server/test/repo.test.ts` (palette check), `package.json` (`culori`).
  - Choose the 10 cursor colors until the palette test passes (hint: dark, saturated hues spread around the color wheel, plus near-black and a dark gray).
  - Done when: the reducer, throttle and status-text tests were red, then green; the palette test passes (10 colors, each ≥ 3:1 against `boardBackground`, every pair ΔE00 ≥ 15, `statusForeground` on `statusBackground` ≥ 4.5:1).

- [ ] **T6. RoomClient.** FR-6, FR-7, FR-8, FR-19, FR-21
  - Files: `lib/room_client.dart`, `test/room_client_test.dart`, `pubspec.yaml` (`web_socket_channel`, dev `fake_async`).
  - Done when: the `room_client_test.dart` cases listed in the plan were red, then green under `fake_async`: Connected on welcome; room-full on `full`, channel closed, never Disconnected after; Disconnected at once on error/done while connecting, no reconnect; Disconnected at the deadline and a late welcome ignored with nothing sent; Disconnected and cursors cleared after 25 s without messages; `pong` sent for `ping`; pointer updates on the wire never < 50 ms apart and the last one always sent; nothing sent unless Connected.

- [ ] **T7. Board screen and browser glue; first local run.** FR-1, FR-2, FR-3, FR-9, FR-11, FR-12, FR-20, FR-23, FR-29, NFR-3
  - Files: `lib/board_screen.dart`, `lib/main.dart` (replace the template), `web/index.html` (`pageshow` reload), `test/board_screen_test.dart`, delete `test/widget_test.dart`, `pubspec.yaml` (`web`, `flutter_web_plugins`).
  - Done when: `board_screen_test.dart` cases listed in the plan were red, then green; with `npm run dev`, **[USER]** (or the implementer if it can drive browsers) checks at `http://localhost:8787`: opening `/` puts a 22-character link in the address bar and Back skips `/`; Chrome and Firefox on that link both show Connected and see each other's cursor in its own color, no own cursor; moving off the board hides the cursor on the other; `/abc` shows the invalid-link message and its button opens a new board, and Back returns to `/abc`. If the pointer leaving the browser window doesn't hide the cursor, apply the plan's `mouseleave` fallback.

- [ ] **T8. Measurement mode and tool.** NFR-1, NFR-2
  - Files: `lib/main.dart` and `lib/board_screen.dart` (`?measure` console lines: `tandem:sent`, `tandem:shown`, `tandem:status`), `tools/measure.mjs`, `tools/measure.test.mjs`, `package.json` (`playwright-core`).
  - Done when: `measure.test.mjs` (matching, percentile, median) was red, then green; `node tools/measure.mjs http://localhost:8787` (with `npm run dev` running, installed Chrome) prints ≥ 200 matched updates with p50/p95 and 5 load times with their median.

- [ ] **T9. Deployed-checks tool, manual deploy, checks on the public address.** FR-18, FR-4, FR-8, FR-10, FR-14, FR-16, FR-17, FR-22, FR-24, FR-25, NFR-1, NFR-2
  - Files: `tools/check-deployed.mjs`.
  - Steps:
    1. Write `tools/check-deployed.mjs`; it passes against `http://localhost:8787` (each FR printed PASS).
    2. **[USER]** Create a Cloudflare account on the Workers Free plan if needed, pick the `workers.dev` subdomain, run `npx wrangler login`. Check the current Workers and Durable Objects free limits on the pricing page and note them.
    3. **[USER]** Approve and run `npm run deploy` (or let the implementer run it once approved). Note the public address `https://tandem.<subdomain>.workers.dev`.
    4. Run `node tools/check-deployed.mjs <public address>`.
    5. **[USER]** On the reference connection, note download, upload and round trip to the public address (a speed test plus the round trip shown by the tool or `ping`), then run `node tools/measure.mjs <public address>`.
  - Done when: the app loads at the HTTPS public address and board links use it (FR-18); every `check-deployed` line is PASS; NFR-1 p95 ≤ 250 ms over ≥ 200 updates and NFR-2 median ≤ 10 s, with the network figures and results recorded in this task's Done line.

- [ ] **T10. Manual acceptance and docs.** FR-1 to FR-29 (all), NFR-3, NFR-4, NFR-5, NFR-6
  - Steps, all **[USER]** on the public address unless noted:
    1. Completion scenario in each pair of browsers (Chrome, Edge, Firefox): A opens `/`, gets a new link; B opens it; both Connected; each sees the other's cursor follow the pointer in its own color; a fast flick that stops abruptly ends with the cursor on the other tab exactly where the pointer stopped; closing B removes its cursor from A within 2 s (FR-1, FR-2, FR-6, FR-8 to FR-11, FR-14, FR-19, FR-23, NFR-5).
    2. Back behavior: after FR-1, and after "Start a new board" from the invalid-link and room-full messages (FR-1, FR-29, FR-20). Invalid links: too short, too long, a forbidden character, a trailing `/` (FR-3). Moving the pointer off the board hides it on the other tab within 1 s (FR-12).
    2b. Server unreachable: in Chrome DevTools, block the request URL pattern `*/ws/*` and reload a board link; the tab goes from Connecting to Disconnected at once and stays there (FR-5, FR-7, FR-20).
    3. Room full: 10 tabs on one link, an 11th shows Connecting then the room-full message; close one, a new tab joins within 2 s (FR-4, FR-25).
    4. Dropped connection, needs a second device on another network (for example a phone on mobile data): desktop tab and phone in one room; turn off the desktop's network; the desktop shows Disconnected and hides the phone's cursor within 30 s (FR-21); the phone loses the desktop's cursor within 30 s (FR-15, FR-25).
    5. NVDA in desktop Chrome on Windows: Connecting, Connected, Disconnected, invalid-link and room-full are read out when they appear, focus doesn't move, Tab reaches "Start a new board" and Enter activates it (NFR-3).
    6. Cloudflare dashboard: account on the Workers Free plan, no paid add-ons (NFR-4).
    7. After the user approves a push: the CI run on GitHub is green for the push (NFR-6).
    8. Implementer: update `MEMORY.md` (decision log: protocol schema, packages, how to run and test; current state) and `CLAUDE.md` (Status, and the "still open" stack items now settled).
  - Done when: every step above has its result recorded in this task's Done line (with any failures listed), and `MEMORY.md` and `CLAUDE.md` are updated.

## FR coverage
| FR | Tasks |
|---|---|
| FR-1 | T2, T7, T10 |
| FR-2 | T4, T7, T10 |
| FR-3 | T2, T7, T10 |
| FR-4 | T3, T4, T5, T9, T10 |
| FR-5 | T5, T10 |
| FR-6 | T5, T6, T10 |
| FR-7 | T6, T10 |
| FR-8 | T5, T6, T9, T10 |
| FR-9 | T5, T7, T10 |
| FR-10 | T3, T4, T5, T9, T10 |
| FR-11 | T4, T7, T10 |
| FR-12 | T5, T7, T10 |
| FR-14 | T4, T5, T9, T10 |
| FR-15 | T3, T4, T5, T10 |
| FR-16 | T3, T4, T9 |
| FR-17 | T3, T4, T9 |
| FR-18 | T1, T9, T10 |
| FR-19 | T5, T6, T10 |
| FR-20 | T5, T7, T10 |
| FR-21 | T5, T6, T10 |
| FR-22 | T4, T9 |
| FR-23 | T5, T7, T10 |
| FR-24 | T4, T9 |
| FR-25 | T3, T4, T9, T10 |
| FR-29 | T7, T10 |
| NFR-1 | T8, T9 |
| NFR-2 | T8, T9 |
| NFR-3 | T5, T7, T10 |
| NFR-4 | T1, T10 |
| NFR-5 | T10 |
| NFR-6 | T1, T10 |
