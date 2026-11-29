# Plan 001 — Shared room with live cursors
Implements: `specs/001-shared-room-live-cursors/spec.md` (approved 2026-11-25).
Status: approved (2026-11-25)

Change 2026-11-25 (after T1, decided by the user): the toolchain moves from Node 22 to Node 24 LTS, locally and in CI (the dev machine has Node 24; it also has the built-in `WebSocket`). `@cloudflare/vitest-pool-workers` is deprecated and gets no more updates, so it is replaced by its renamed successor `@cloudflare/vitest-plugin`, migrated before T2. The plan also follows T1 in calling the Worker in workers tests with `exports.default.fetch` from `cloudflare:workers` (`SELF.fetch` is deprecated). Scope, FR coverage and task order are unchanged.

Change 2026-11-28 (during T6, decided by the user): `stream_channel` added as a direct dependency: it provides D12's `StreamChannel`/`StreamChannelController`; it was already in the dependency tree (transitive via `flutter_test` and `web_socket_channel`).

Change 2026-11-28 (during T7, decided by the user): the web build no longer loads Flutter's engine resources (CanvasKit and related files) from Google's CDN (`www.gstatic.com`); they are bundled into `build/web` and served by the Worker's static assets (same origin), because on a slow network the CDN made loads exceed FR-7's 10 s (Chrome's first load showed Disconnected; Firefox re-downloaded on every load and never connected) and put NFR-2 at risk. See D18 and the `dev`/`deploy` scripts. Scope, FR coverage and task order are unchanged.

Change 2026-11-28 (during T7, decided by the user): after D18 the app still fetched Flutter's default fallback fonts (Roboto and Noto Sans Symbols `.woff2`) from `fonts.gstatic.com` on every load, a third party on the load path that can delay the status text on a slow network (FR-7, NFR-2, NFR-3). One font file (Roboto Regular) is now bundled as an app asset and set as the theme's font family, so no font is requested from Google. See D19. No new package. Scope, FR coverage and task order are unchanged.

Change 2026-11-28 (during T9, decided by the user): NFR-1 and NFR-2 are measured from a GitHub-hosted runner instead of the user's connection, which is slow 4G for a while and doesn't meet the spec's reference connection (≥ 10 Mbit/s down, ≥ 2 Mbit/s up, ≤ 100 ms round trip to the public address). A manually triggered workflow, `.github/workflows/measure.yml`, records the runner's network figures and runs `tools/measure.mjs` against the public address; the tool only gains a non-zero exit code on FAIL. See D20. `ci.yml` is unchanged. Scope, FR coverage and task order are unchanged.

Change 2026-11-29 (during T9, decided by the user): the deploy runs on a GitHub-hosted runner instead of the user's machine. Seven deploy attempts over the user's 4G link failed while uploading the static assets (the short API calls worked; wrangler's parallel multi-MB uploads were reset or timed out), so nothing is deployed yet. A manually triggered workflow, `.github/workflows/deploy.yml`, builds the web app, deploys it with a Cloudflare API token kept in the repository's GitHub Actions secrets, then checks the public address with `tools/check-deployed.mjs` from the runner. This reverses D17's "no Cloudflare token in CI" (still none in the repo, P11); `npm run deploy` stays as a local fallback. See D21. The spec is unchanged: a manually triggered deploy is still a manual deploy, and automatic deployment stays out of scope. Scope, FR coverage and task order are unchanged.

Approved 2026-11-29 by the user: D20 and D21. The user also agreed the spec reading that "CI only runs the common checks" (Out of scope) means the automatic push/pull-request pipeline (`ci.yml`) only, so the manual `deploy.yml` and `measure.yml` aren't covered by it (no spec change); chose the "Edit Cloudflare Workers" token template as is, limited to the user's account (D21); and put `measure.yml` in the same `concurrency` group `deploy` as `deploy.yml`, without cancelling (D20).

This is the first spec, so the plan also covers the scaffolding it needs (Flutter web app, TypeScript Worker, CI). Nothing is scaffolded beyond what this spec uses: no Android platform folder, no storage tables, no auto-deploy.

## Needs approval
Approving this plan approves the following. Each has a suggested default; say so at approval to change any.

1. **Protocol schema format: JSON Schema** (settles the open question "Protocol schema" in `MEMORY.md`). One flat `Message` type, JSON on the wire, Dart and TypeScript generated from it with quicktype. Alternative: Protocol Buffers (binary, more tooling; message size doesn't matter at 20 messages/s).
2. **Wire format** (D2, D3): messages listed under "Protocol" below. Board link = `https://<public address>/<roomId>`; room connection = `wss://<public address>/ws/<roomId>`.
3. **New dependencies.**
   - Flutter: `web_socket_channel` (WebSocket that also works on Android later), `stream_channel` (^2.1.4; `StreamChannel`/`StreamChannelController` for D12), `web` (browser address bar, history, `performance.now()`, console), `flutter_web_plugins` (SDK, to switch off Flutter's URL handling). Dev: `fake_async` (fake timers in tests).
   - npm (all dev dependencies): `wrangler`, `typescript`, `vitest`, `@cloudflare/vitest-plugin`, `quicktype-core`, `culori` (contrast and CIEDE2000 for the palette test), `playwright-core` (drives the installed Chrome for the NFR-1/NFR-2 measurements; downloads no browsers).
4. **Toolchain:** Flutter stable, Node 24 LTS (its built-in `WebSocket` is used by `tools/check-deployed.mjs`).
5. **Hosting account:** a Cloudflare account on the Workers Free plan with a `workers.dev` subdomain, Worker named `tandem`. Public address: `https://tandem.<subdomain>.workers.dev` (FR-18). The user creates the account and logs in (`npx wrangler login`); no token is stored in the repo (P11). (Change 2026-11-29, D21: deploys run from a manual GitHub Actions workflow with a Cloudflare API token stored as a repository secret; still none in the repo.)
6. **Measurement mode:** a board link with `?measure` makes the app write timestamped `tandem:` lines to the browser console (used only by `tools/measure.mjs`). It changes nothing on screen and sends nothing extra.
7. **New files:** all files in the table below (the repo has no code yet).

## Protocol (P7)
One JSON Schema, `protocol/messages.schema.json`, defines `Message`: `type` (required, one of `welcome`, `full`, `cursor`, `hide`, `ping`, `pong`), and optional `color` (integer 0–9), `x`, `y` (numbers).

| Message | Direction | Fields | Meaning | FR |
|---|---|---|---|---|
| `welcome` | server → client | `color` | Admitted; your color (clients ignore it; tests use it). | FR-6, FR-10 |
| `full` | server → client | — | Refused: room has 10 participants. The server then closes. | FR-4 |
| `cursor` | client → server | `x`, `y` | My pointer is at board position (x, y). | FR-8, FR-19 |
| `cursor` | server → client | `color`, `x`, `y` | Participant `color` is at (x, y). | FR-9, FR-23 |
| `hide` | client → server | — | My pointer left the board. | FR-12, FR-19 |
| `hide` | server → client | `color` | Remove participant `color`'s cursor (pointer left, or participant removed). | FR-12, FR-14, FR-15 |
| `ping` | server → client | — | Liveness check, every 10 s. | FR-15, FR-21 |
| `pong` | client → server | — | Reply to `ping`. | FR-15, FR-25 |

The participant's color index (0–9) is also their identity in the room (D3).

## Files and responsibilities
All files are new except the two docs updated in the last task. `flutter create` also adds its standard files (`web/` icons and manifest, `.metadata`, `README.md`); they are left as generated.

| File | Responsibility | FR |
|---|---|---|
| **`pubspec.yaml`**, **`analysis_options.yaml`** | Flutter web app `tandem` and its dependencies; analyzer excludes the generated `lib/protocol.g.dart`. | — |
| **`web/index.html`** | Flutter bootstrap (as generated) plus one line: on `pageshow` with `persisted`, reload, so a page restored from the back/forward cache is handled as newly opened. | FR-20, FR-29 |
| **`lib/main.dart`** | Browser glue, not unit tested: turns off Flutter's URL handling, forces the semantics tree on, reads the address, creates a room ID and replaces the history entry (FR-1), shows the invalid-link message (FR-3) or connects (FR-2), computes the time left of the 10 s (FR-7), "Start a new board" (FR-29), `?measure` console lines. The only file that imports `package:web` (P13). | FR-1, FR-2, FR-3, FR-7, FR-18, FR-29, NFR-3 |
| **`lib/room_id.dart`** | `isValidRoomId`, `newRoomId`. | FR-1, FR-3 |
| **`lib/room_state.dart`** | `Status`, `RoomState`, `statusText`, `applyServerMessage`, `applyConnectionLost`. | FR-4, FR-5, FR-6, FR-9, FR-12, FR-14, FR-15, FR-20, FR-21 |
| **`lib/throttle.dart`** | `throttle` (50 ms spacing with a trailing send). | FR-8, FR-19 |
| **`lib/room_client.dart`** | `RoomClient`: thin I/O around a `StreamChannel` (the WebSocket): applies the reducer, 10 s deadline, 25 s watchdog, replies `pong`, sends throttled pointer updates only while Connected, closes the connection when the status ends. | FR-6, FR-7, FR-8, FR-19, FR-21 |
| **`lib/board_screen.dart`** | `BoardScreen` widget: status bar (text, announcement, "Start a new board" button) and the board (pointer events, other participants' cursors). | FR-9, FR-11, FR-12, FR-20, FR-23, FR-29, NFR-3 |
| **`lib/colors.dart`** | `boardBackground`, `statusForeground`, `statusBackground`, the 10 `cursorColors`. | FR-10, FR-23, NFR-3 |
| **`lib/protocol.g.dart`** | Generated from the schema; committed. | P7 |
| **`test/room_id_test.dart`**, **`test/room_state_test.dart`**, **`test/throttle_test.dart`**, **`test/room_client_test.dart`**, **`test/board_screen_test.dart`** | Flutter tests (`flutter test`). | see Testing |
| **`protocol/messages.schema.json`** | The single protocol definition. | P7 |
| **`protocol/gen.mjs`** | `generate()` returns the Dart and TypeScript sources from the schema (quicktype-core); run as a script (`npm run gen`) it writes them. | P7 |
| **`protocol/room-ids.json`** | Shared fixture: well-formed and not well-formed room IDs, read by both test suites. | FR-1, FR-3 |
| **`package.json`**, **`package-lock.json`** | Dev dependencies; scripts `test` (`vitest run`), `gen`, `dev` (`flutter build web --no-web-resources-cdn && wrangler dev`), `deploy` (`flutter build web --release --no-web-resources-cdn && wrangler deploy`); both builds bundle the engine files (D18). `deploy` is kept as the local fallback; the deploy itself runs in `deploy.yml` (change 2026-11-29, D21). | FR-7, FR-18, NFR-2, NFR-6 |
| **`tsconfig.json`**, **`vitest.config.ts`** | TypeScript settings; two vitest projects: `workers` (runs `server/test/room.test.ts` inside workerd) and `node` (every other `*.test.*`). | — |
| **`wrangler.jsonc`** (+ generated **`worker-configuration.d.ts`** from `wrangler types`) | Worker `tandem`, `main: server/src/index.ts`, static assets from `build/web` with single-page fallback, `run_worker_first: ["/ws/*"]`, Durable Object binding `ROOMS` → class `Room`, migration `new_sqlite_classes: ["Room"]` (the Free plan only allows SQLite-backed Durable Objects). | FR-18, NFR-4 |
| **`server/src/index.ts`** | Worker `fetch` (routes `/ws/<roomId>`) and the `Room` Durable Object (admission, forwarding, removal, heartbeat). Thin around `logic.ts`. | FR-2, FR-4, FR-10, FR-11, FR-14, FR-15, FR-16, FR-17, FR-22, FR-24, FR-25 |
| **`server/src/logic.ts`** | Pure functions: `isValidRoomId`, `parseClientMessage`, `pickColor`, `allowUpdate`, `isStale`, and the constants. | FR-4, FR-10, FR-15, FR-16, FR-17, FR-25 |
| **`server/src/protocol.ts`** | Generated from the schema; committed. | P7 |
| **`server/test/logic.test.ts`** | Unit tests for `logic.ts` (node project). | FR-3, FR-4, FR-10, FR-15, FR-16, FR-17, FR-25 |
| **`server/test/room.test.ts`** | Integration tests: real Worker, Durable Object and WebSockets in workerd. | FR-2, FR-4, FR-10, FR-11, FR-14, FR-15, FR-16, FR-17, FR-22, FR-24, FR-25 |
| **`server/test/repo.test.ts`** | Node checks across the repo: generated code matches the schema (drift), palette in `lib/colors.dart` meets the color rules. | P7, FR-10, NFR-3 |
| **`tools/measure.mjs`** (+ **`tools/measure.test.mjs`**) | NFR-1 and NFR-2 measurements with playwright-core and the installed Chrome; pure helpers exported and tested. Exits with code 1 when NFR-1 or NFR-2 prints FAIL (change 2026-11-28, D20). | NFR-1, NFR-2 |
| **`tools/check-deployed.mjs`** | Protocol checks against any base URL with raw WebSockets (no dependencies); prints PASS/FAIL per FR. | FR-4, FR-8, FR-10, FR-14, FR-16, FR-17, FR-22, FR-24, FR-25 |
| **`.github/workflows/ci.yml`** | On every push and pull request: `flutter analyze`, `flutter test`, `npm test`. | NFR-6 |
| **`.github/workflows/measure.yml`** (change 2026-11-28, D20) | Manual only (`workflow_dispatch`, input `address`): on a GitHub-hosted runner, records the network figures against the reference connection and runs `tools/measure.mjs` on the public address; output to the job log and the job summary; the job fails if the tool reports FAIL. | NFR-1, NFR-2 |
| **`.github/workflows/deploy.yml`** (change 2026-11-29, D21) | Manual only (`workflow_dispatch`, no inputs): on a GitHub-hosted runner, builds the web app with the engine files bundled (D18), deploys the Worker with `wrangler` using the two repository secrets, checks that a deployment exists and the public address answers over HTTPS, then runs `tools/check-deployed.mjs` on it; deploy URL, version ID and check output to the job summary; the job fails on any FAIL. | FR-18, FR-4, FR-8, FR-10, FR-14, FR-16, FR-17, FR-22, FR-24, FR-25 |
| **`.gitignore`** | As generated by Flutter, plus `node_modules/`, `.wrangler/`. | — |
| **`assets/fonts/Roboto-Regular.ttf`**, **`assets/fonts/OFL.txt`** (change 2026-11-28, D19) | The app's only text font, declared in `pubspec.yaml` (`flutter: fonts:`, family `Roboto`) and set as the theme's `fontFamily` in `main.dart`; its license file next to it. | FR-7, FR-20, NFR-2, NFR-3 |
| `MEMORY.md`, `CLAUDE.md` (changed, last task) | Decisions, how to run and test, project status. | — |

## Pure functions
Time and randomness are parameters (P8). `nowMs` is a monotonic millisecond clock passed in by the caller.

Dart:
- `bool isValidRoomId(String s)` — true iff `s` matches `^[A-Za-z0-9_-]{22}$` (case-sensitive). FR-3.
- `String newRoomId(Random random)` — 22 characters, each `alphabet[random.nextInt(64)]` over the 64 allowed characters (uniform). FR-1.
- `ThrottleStep<T> throttle<T>(ThrottleState<T> state, T? event, int nowMs)` — `ThrottleState` holds `lastSentMs` (nullable) and `pending` (nullable); `ThrottleStep` holds the new state, `sendNow` (nullable) and `wakeAtMs` (nullable). A new event replaces `pending`. If something is pending and nothing was sent in the last 50 ms, it is sent now; otherwise `wakeAtMs = lastSentMs + 50`. Called with `event: null` on wake. FR-8, FR-19.
- `RoomState applyServerMessage(RoomState state, Message msg)` and `RoomState applyConnectionLost(RoomState state)` — see the algorithm below. `RoomState` = `status` + `cursors` (`Map<int, Offset>`, color → board position). FR-4 to FR-6, FR-9, FR-12, FR-14, FR-15, FR-20, FR-21.
- `String? statusText(Status s)` — the exact texts of the spec's Definitions. FR-20.

TypeScript:
- `isValidRoomId(s: string): boolean` — same rule as Dart; both are checked against `protocol/room-ids.json`. FR-3, P10.
- `parseClientMessage(raw: string | ArrayBuffer): ClientMessage | null` — null if binary, more than 1024 UTF-8 bytes, not JSON, not an object, `type` not `cursor`/`hide`/`pong`, keys other than exactly `{type, x, y}` for `cursor` or `{type}` for the others, or `x`/`y` not finite or outside 0..100000 inclusive. FR-16.
- `pickColor(used: number[]): number | null` — lowest of 0..9 not in `used`; null when all 10 are used (= room full). FR-4, FR-10.
- `allowUpdate(window: number[], nowMs: number): number[] | null` — drops timestamps older than `nowMs - 1000`; null if 30 remain, otherwise the window with `nowMs` added. FR-17.
- `isStale(lastSeenMs: number, nowMs: number): boolean` — `nowMs - lastSeenMs > 15000`. FR-15, FR-25.

Tools (`tools/measure.mjs`):
- `matchLatencies(sent, shown): number[]` — for each `shown` line (first display of a position), the time since the latest `sent` line with the same position before it. NFR-1.
- `percentile(values, p): number`, `median(values): number`. NFR-1, NFR-2.

## Algorithm
**Client reducer** (FR-4, FR-6, FR-9, FR-12, FR-20, FR-21):

    applyServerMessage(s, m):
      connecting + welcome          -> connected
      connecting + full             -> roomFull
      connected  + cursor(c, x, y)  -> cursors[c] = (x, y)
      connected  + hide(c)          -> remove cursors[c]          (idempotent)
      anything else                 -> s unchanged                (ping is handled by RoomClient)
    applyConnectionLost(s):
      connecting or connected       -> disconnected, cursors = {}
      otherwise                     -> s unchanged                (roomFull stays roomFull)

Initial state: `connecting` (valid link) or `invalidLink` (main.dart, never connects).

**RoomClient** (FR-6, FR-7, FR-8, FR-19, FR-21):

    start: state = connecting
           deadline = Timer(connectDeadline): if still connecting -> lost()
           watchdog = Timer(25 s) -> lost(), restarted on every message received
           stream: data -> onMessage, error/done -> lost()
    onMessage(raw): parse (ignore if unparsable); restart watchdog
                    if ping and connected: send pong
                    state = applyServerMessage(state, msg)
                    if status is roomFull: shutdown()
    lost(): state = applyConnectionLost(state); shutdown()
    shutdown(): cancel all timers, close the channel (no retry)
    pointer(pos or null): ignored unless connected
                          step = throttle(ts, pos == null ? hide : cursor(pos), now)
                          send step.sendNow; if step.wakeAtMs: one-shot timer -> throttle(ts, null, now)

Worst cases: the server pings every 10 s, so a healthy client never goes 25 s without a message; after a loss the tab shows Disconnected within 25 s (FR-21). `connectDeadline = 10 s − performance.now()` (time since the navigation started, so loading counts, FR-7); if it is ≤ 0 the tab goes to Disconnected at once.

**Room Durable Object** (one per room ID via `idFromName`, so case matters; FR-2, FR-4, FR-10, FR-11, FR-14 to FR-17, FR-22, FR-24, FR-25). Uses the WebSocket Hibernation API; each participant's socket carries an attachment `{color, lastSeenMs}`. Nothing is written to storage except the alarm, so nothing survives the room (FR-22).

    participants() = accepted sockets whose readyState is OPEN
    fetch (upgrade):
      color = pickColor(colors of participants())
      if null: accept a plain (non-hibernating) socket, send full, close   -> not a participant
      else: acceptWebSocket; attachment {color, lastSeenMs: now}; send welcome(color)
            if no alarm set: setAlarm(now + 10 s)
    webSocketMessage(ws, raw):
      m = parseClientMessage(raw); if null: discard, keep the socket open
      pong   -> attachment.lastSeenMs = now
      cursor/hide -> w = allowUpdate(window[ws], now); if null: discard
                     forward cursor(color, x, y) or hide(color) to every participant except ws
    webSocketClose / webSocketError(ws): remove(ws)
    alarm: for each participant: isStale(lastSeenMs, now) ? remove(ws) : send ping
           if participants remain: setAlarm(now + 10 s)
    remove(ws): close ws if open, forget its window, send hide(color) to the others

Removal timing: clean leave → the browser closes the socket → `webSocketClose` at once (FR-14, FR-25: ≤ 2 s). Dropped connection: the last pong arrives just after a ping; the next alarm (10 s later) sees age 10 s, the one after sees 20 s > 15 s and removes it, so removal is ≤ 20 s after the drop plus alarm delay (FR-15, FR-25: ≤ 30 s). A healthy socket is never older than about 10 s at an alarm. A refused socket is never a participant and its messages are never read; a socket can only send to the room it joined, so "a room the sender has not joined" (FR-16) cannot reach the forwarding code.

**Worker fetch:** `/ws/<id>`: 400 if `!isValidRoomId(id)`, 426 if not a WebSocket upgrade, otherwise forward to `ROOMS.get(ROOMS.idFromName(id))`. Every other path is a static asset; unknown navigations get `index.html` (single-page fallback).

**main.dart** (FR-1, FR-2, FR-3, FR-29):

    setUrlStrategy(null); ensureSemantics()
    id = address path without the leading "/"        (query and fragment ignored)
    if id is empty: id = newRoomId(Random.secure()); history.replaceState(..., "/" + id)
    if !isValidRoomId(id): show BoardScreen with invalidLink; done
    channel = WebSocketChannel.connect(wss|ws://<same host>/ws/<id>)
    show BoardScreen driven by RoomClient(channel, 10 s − performance.now(), clock)
    "Start a new board": window.location.assign("/")  (new history entry, full page load)

## Interface
One screen, full window (FR-20, NFR-3):
- **Status bar** across the top: the current status text (`statusText`), dark text on a light background (≥ 4.5:1). On the invalid-link and room-full messages, an outlined "Start a new board" button next to the text, reachable with Tab and activated with Enter or Space. Each status change is announced to screen readers with Flutter's semantics announcement API; focus does not move.
- **Board** below it, filling the rest of the window, white. Other participants' cursors are 12 logical px filled circles in their color, centered on the board position; drawing is clipped to the board, so a position beyond a small window is just not visible. No own cursor (the server never sends it, FR-11), no labels.
- Pointer: hover and move (mouse, pen, touch while pressed) report the position relative to the board's top-left; leaving the board (mouse exit) and lifting a touch report "left" (FR-12, touch edge case).

## Decisions
| # | Decision | Why | Rejected |
|---|---|---|---|
| D1 | Flutter project at the repo root; Worker code in `server/`; one root `package.json` and `wrangler.jsonc`. | The three common-check commands and `npm run deploy` all run from the root; the Worker serves `build/web` directly (P6). | `app/` and `server/` subprojects: every command needs a `cd`, CI needs more steps. |
| D2 | JSON Schema with one flat `Message` type; quicktype generates `lib/protocol.g.dart` and `server/src/protocol.ts`, both committed; a node test fails if they don't match the schema. | P7 with the least tooling; plain JSON is easy to debug; committed code lets `flutter analyze` run without Node. | Protocol Buffers (more tooling, no size need); a discriminated union per message (quicktype's union output is awkward in Dart); hand-written types on both sides (breaks P7). |
| D3 | The color index 0–9 is the participant's identity in a room. | It is already unique and fixed while they stay (FR-10, FR-24); a color is freed only after its `hide` is sent, and messages on a socket arrive in order, so a reused color can't be confused with the old cursor. | A separate random participant ID: an extra field nothing else needs. |
| D4 | Full room: accept the socket, send `full`, close. | A browser can't read the HTTP status of a refused upgrade, so the tab couldn't tell "full" (FR-4) from "unreachable" (FR-7). | Reject the upgrade with HTTP 409; a custom close code (a magic number outside the schema). |
| D5 | Server-initiated heartbeat: a Durable Object alarm every 10 s pings each participant; a participant with no `pong` for 15 s is removed; the client treats 25 s without any message as a lost connection. | Meets FR-15/FR-21/FR-25 with margin. Replying to a message is event-driven, so browsers' timer throttling of background tabs doesn't get healthy tabs removed. | Client-initiated pings with the Durable Object auto-response (background tabs' throttled timers would get them removed); relying on TCP to notice drops (no time bound). |
| D6 | WebSocket Hibernation API for participants. | An idle room leaves memory, so its duration doesn't count against the free quota (P12). | Standard `accept()` for everyone (the object stays in memory while any socket is open). |
| D7 | Throttle with a leading send and one trailing send at `lastSent + 50 ms`; "pointer left" goes through the same throttle. | First movement goes out at once (NFR-1); the final position or the leaving is never lost (FR-19); the 50 ms spacing includes the leaving (FR-8). | A fixed 50 ms tick sending the latest position (adds up to 50 ms to every update). |
| D8 | The app owns the address bar: `setUrlStrategy(null)` turns off Flutter's URL and history handling; `main.dart` calls `history.replaceState` and `location.assign` itself. Room ID = the address path after `/`; query and fragment are ignored. | Flutter's router writes its own history entries, which would break the Back behavior of FR-1 and FR-29. A path link is the shortest; the query is free for `?measure`. | Flutter Router with the path URL strategy; the hash link `/#/<id>` (Flutter's default; longer, and still Flutter-managed history). |
| D9 | "Start a new board" is a full page load of `/`, and a page restored from the back/forward cache reloads. | Every address is then "handled as newly opened" (FR-20) by the same startup code, and leaving the old page closes its socket as a clean leave. | Resetting state inside the app (would have to reproduce the history rules by hand). |
| D10 | Semantics forced on at startup (`ensureSemantics`); every status change sent through Flutter's semantics announcement API. | NVDA users get the status without first finding Flutter's hidden "Enable accessibility" button; an explicit announcement per change doesn't depend on DOM diffing (NFR-3). | Flutter's default opt-in semantics; a `liveRegion` alone. |
| D11 | Server tests with vitest and `@cloudflare/vitest-plugin` (real workerd, Durable Objects, WebSockets, alarms); a second vitest project in plain Node for repo checks and tools. | Tests the real runtime; `npm test` stays one command. Repo checks need the file system, which workerd tests don't have. | Mocking the Durable Object API by hand; Jest. |
| D12 | Client tests with `flutter_test`; `RoomClient` tested over a `StreamChannelController` with `fake_async`. | The 10 s and 25 s timers and the 50 ms throttle are tested without waiting. `StreamChannel` is the interface `WebSocketChannel` already implements, so no new abstraction (P6). | Real-time waits (slow, flaky); a hand-made socket interface. |
| D13 | `web_socket_channel` for the connection; `package:web` only in `main.dart`. | Same connection code will run on Android (P13); the address bar exists only in the browser, which is the reason for the web-only file. | Browser `WebSocket` through `package:web` (would be rewritten for Android). |
| D14 | Colors in `lib/colors.dart`, checked by a node test with `culori` (10 colors, each ≥ 3:1 against the board, every pair ΔE00 ≥ 15; `statusForeground` on `statusBackground` ≥ 4.5:1; the button uses `statusForeground`). | A known library for CIEDE2000 instead of re-implementing it; the test is the evidence for the spec's color rules. | A CIEDE2000 implementation in Dart (error-prone, needs its own tests); checking once by hand (no evidence, drifts). |
| D15 | Measurements: `?measure` console lines in the app plus `tools/measure.mjs` driving the installed Chrome with playwright-core (two tabs, 250+ scripted moves; 5 fresh-cache loads). Receiving time = first frame callback after the cursor moved (≤ one frame after it is on screen). | Repeatable numbers for P5 on the user's machine and network; the canvas can't be read from the page. | Copying console logs by hand (error-prone at 200+ samples); `@playwright/test` (downloads browsers, not needed). |
| D16 | `tools/check-deployed.mjs` with Node's built-in `WebSocket` runs the server checks against any URL. | Evidence against the deployed system for FRs that are hard to see in a browser (FR-16, FR-17, FR-4, FR-25), no new dependency. | Manual checks in DevTools. |
| D17 | CI: GitHub Actions with `subosito/flutter-action` (stable) and `actions/setup-node` (24), running only the three checks. Deploy is manual: `npm run deploy` after a one-time `npx wrangler login`. (Deploy part superseded by D21, change 2026-11-29: the deploy runs from a manually triggered GitHub Actions workflow with a Cloudflare token in the repository's secrets; `npm run deploy` stays as a local fallback; CI's three checks are unchanged.) | NFR-6; auto-deploy is out of scope, so no Cloudflare token is needed anywhere (P11). | Deploy from CI (out of scope, needs a secret). |
| D18 | (Change 2026-11-28.) Both web builds pass `--no-web-resources-cdn`, so Flutter's engine files (e.g. `canvaskit/canvaskit.wasm`) are in `build/web` and the Worker serves them from the same origin. The implementer first confirms the flag exists in the installed Flutter 3.44.2 (`flutter build web -h`) and stops and reports if it doesn't; and checks that every file in `build/web` stays within the Workers Free static-asset limits (per-file size, file count). | Loading them from `www.gstatic.com` took a minute or more on the user's network: FR-7's 10 s (which include loading the app) were exceeded in Chrome's first load and in every Firefox load, and NFR-2 was at risk. Same origin removes a third party from the load path at no cost (static assets are free, P12). | Keeping the CDN (outside our control; failed FR-7 in T7); a longer FR-7 deadline (a spec change, and NFR-2 still at risk); a service worker cache (doesn't help the first load). |
| D19 | (Change 2026-11-28.) Bundle one font: Roboto Regular (static, weight 400 only), as `assets/fonts/Roboto-Regular.ttf`, declared in `pubspec.yaml` under `flutter: fonts:` with family `Roboto`, and set as `ThemeData(fontFamily: 'Roboto')` in `main.dart`. The explicit theme family matters: on Windows, Material's default typography asks for Segoe UI, which Flutter web doesn't have, so it falls back to downloading Roboto. Source: the Google Fonts download of Roboto (fonts.google.com/specimen/Roboto, file `static/Roboto-Regular.ttf`), licensed under the SIL Open Font License 1.1; its `OFL.txt` goes next to the font. (Older Roboto 2.x releases on GitHub are Apache 2.0; if the implementer uses one of those instead, it ships that `LICENSE` and says so.) The implementer: records the download URL and the file's SHA-256, compared with a hash published by the source if there is one (otherwise reported as is); confirms the font has a glyph for every character the UI shows (the status texts in the spec's Definitions, including "…" U+2026 in "Connecting…", and "Start a new board"); lists the bytes added to `build/web`. Weight 400 only: the button label asks for 500 and renders with the 400 file; another weight is added only if the user asks. If, after the change, Flutter still requests Noto Sans Symbols or any other font, the implementer finds which glyph triggers it, then stops and reports instead of adding fonts. No new package. | Removes the last third-party host from the load path (same origin, free static asset, P12); Roboto keeps Flutter's default look, so the board doesn't visibly change; one ~150 KB file. | Keeping the Google-hosted fonts (third party on the load path, outside our control); the `google_fonts` package (still fetches from Google at runtime, and a new dependency); self-hosting Flutter's fallback fonts with `fontFallbackBaseUrl` (more files and more config for fonts the UI doesn't need). |
| D20 | (Change 2026-11-28.) NFR-1 and NFR-2 are measured on a GitHub-hosted runner by a separate workflow, `.github/workflows/measure.yml`: trigger `workflow_dispatch` only (never on push or pull request; it is not part of the common check, and `ci.yml` keeps its three checks); one input `address`, default `https://tandem.ryokwr.workers.dev`; `runs-on: ubuntu-latest`; `permissions: contents: read`; `concurrency: { group: deploy, cancel-in-progress: false }`, the same group as `deploy.yml` (user decision 2026-11-29), so a measurement waits for a running deploy and never overlaps it; no secrets (the address is public). The input reaches shell steps only through `env:` (`ADDR: ${{ inputs.address }}`, used as `"$ADDR"`), never interpolated into a script. Every `run` step uses `shell: bash` (pipefail, so a piped command keeps its failing exit code). Steps: (1) checkout; (2) `actions/setup-node` with Node 24; (3) `npm ci`; (4) `google-chrome --version`: the image's preinstalled Google Chrome, found by the tool's existing `channel: "chrome"`; no `playwright install`; if Chrome is missing the job fails there and the implementer stops and reports; (5) network figures with the preinstalled `curl`, each printed in ms or Mbit/s next to its reference figure: round trip = TCP connect time to the public address (`%{time_connect}` minus `%{time_namelookup}`), median of 5 (ICMP `ping` doesn't work on GitHub-hosted runners); download = `%{speed_download}` fetching the largest static file of the public address, `<address>/canvaskit/canvaskit.wasm` (about 7 MB), 3 runs; upload is not measured (user decision 2026-11-28): the step prints "upload: not measured (no endpoint on the public address accepts large uploads; upstream cursor traffic is ~1 KB/s, so upload barely matters for NFR-1/NFR-2)"; (6) `xvfb-run node tools/measure.mjs "$ADDR"` piped through `tee`, so its output goes to the job log and, in a code block, to `$GITHUB_STEP_SUMMARY`; step 5's figures go to the summary too. The tool keeps `headless: false` and runs on the image's virtual display (`xvfb-run`), so Chrome runs as in T8; if `xvfb-run` is missing, the implementer stops and reports. The tool's only change: `process.exitCode = 1` when NFR-1 or NFR-2 prints FAIL (it already exits non-zero when it throws, e.g. a tab never Connected), which fails the job. The network figures (round trip, download) are only recorded, in the job log and the job summary, and never fail the job; whether they meet the reference is judged in T9's Done line. Among the measurements, the job fails only if NFR-1 or NFR-2 prints FAIL (user decision 2026-11-28). Caveat: a datacenter is a best-case client (and the room's Durable Object is created near it), so the numbers will look better than from a typical home connection; acceptable because the spec defines the reference connection by its figures only. This replaces D15's "on the user's machine and network"; T8's local run is unchanged. | The user's connection (slow 4G for a while) doesn't meet the reference figures; a GitHub-hosted runner's datacenter network does, the image already has Chrome, `curl` and `xvfb-run`, and the runs fit GitHub's free minutes (P12). A separate manual workflow keeps the common check unchanged and only measures after a deploy. `xvfb-run` keeps the tool's browser mode unchanged instead of adding a switch. | Measuring on the user's 4G (doesn't meet the reference; the user declined); deferring NFR-1/NFR-2 (the user chose the runner); running it from `ci.yml` on push (not part of the common check; needs a deploy first); a `--headless` switch in the tool (more code, and headless Chrome may render and time frames differently from T8's run); `playwright install chrome` (downloads a browser the image already has); an upload endpoint in the Worker (server code outside the spec just for a measurement); measuring upload against Cloudflare's speed-test endpoint `https://speed.cloudflare.com/__up` (a third party, undocumented and may change; the user chose to skip upload, 2026-11-28); `ping` for the round trip (ICMP blocked on hosted runners). |
| D21 | (Change 2026-11-29.) Deploy from a GitHub-hosted runner with `.github/workflows/deploy.yml`: trigger `workflow_dispatch` only (never on push or pull request), no inputs; `runs-on: ubuntu-latest`; `permissions: contents: read`; `concurrency: { group: deploy, cancel-in-progress: false }` (a second run waits; a running deploy is never cancelled halfway); every `run` step uses `shell: bash` (pipefail). The public address is one workflow-level `env` value, `ADDR: https://tandem.ryokwr.workers.dev`. Steps: (1) checkout; (2) Flutter stable with `subosito/flutter-action` and (3) Node 24 with `actions/setup-node`, both as in `ci.yml` (same action versions); (4) `npm ci`; (5) `flutter build web --release --no-web-resources-cdn` (D18), then fail unless `build/web/flutter_bootstrap.js` contains `"useLocalCanvasKit":true`; (6) `npx wrangler deploy` (the version pinned in `package-lock.json`) through `tee`, so the job log keeps its output and the lines with the `workers.dev` URL and `Current Version ID` go to `$GITHUB_STEP_SUMMARY`; the job fails if no version ID is printed; (7) `npx wrangler deployments list`, its output to the summary; the job fails if it lists no deployment (empty output or `[]`); (8) wait until `"$ADDR/"` answers 200 over HTTPS (`curl --fail --retry 10 --retry-delay 3 --retry-all-errors`), so the new version has time to go live; (9) `node tools/check-deployed.mjs "$ADDR"` through `tee`, its output in a code block in the summary; the job fails on any FAIL (the tool exits 1). Build and deploy are separate steps rather than `npm run deploy`, so the build is checked before anything is uploaded. **Secrets:** `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` as repository secrets (Settings → Secrets and variables → Actions), passed through step-level `env:` to the two `wrangler` steps only (no other step and no third-party action sees them); never echoed, no `set -x`; the repo holds only their names in `deploy.yml`. The account ID isn't sensitive but is kept with the token, so nothing account-specific is committed. Repository secrets reach no `pull_request` run from a fork, and `ci.yml` doesn't reference them. **Token:** scope decided by the user on 2026-11-29: the "Edit Cloudflare Workers" template as is, limited to the user's account. The user creates it in the Cloudflare dashboard (My Profile → API Tokens → Create Token) from the "Edit Cloudflare Workers" template, with Account Resources = Include, the user's account only, and Zone Resources = All zones from that account (there are none: no custom domain); no client IP filter; and pastes it straight into the GitHub secret, never into a file, a terminal or a chat. This deploy needs only Account · Workers Scripts · Edit (the Worker script, the Durable Object class and its migration, static assets, the `workers.dev` route, the deployments list) plus the read rows wrangler uses to check the account and user (Account · Account Settings · Read, User · User Details · Read, User · Memberships · Read); the template's other rows (KV, R2, Pages, Tail, Workers Routes and the like) are unused by this Worker and stay as the template has them. The template has no billing permission, so the token can't add a paid plan (NFR-4). The implementer confirms from the first run's log that nothing beyond the template is needed, and on any authentication or permission error stops and reports instead of widening the token. **Fallback:** local `npm run deploy` (after `npx wrangler login`) stays in `package.json` for a good connection. **With D20:** `deploy.yml` and `measure.yml` stay two separate manual workflows on the same address: deploy first, then measure once the deploy run is green; `deploy.yml` doesn't measure and `measure.yml` doesn't deploy. | Seven deploy attempts over the user's 4G link (2026-11-28 and 2026-11-29) failed in the static-asset upload: wrangler's parallel multi-MB uploads hit undici's connect and header timeouts and connection resets, which wrangler has no setting for, while the short API calls worked. A runner uploads from a datacenter, and running `check-deployed` there also takes FR-17's and FR-25's timing checks off the 4G link. A manual trigger keeps it a manual deploy (spec Q5; automatic deployment stays out of scope) and leaves the common check unchanged. A scoped token in GitHub's secret store is P11's "host's secret store", handed to the process as environment variables. A few runs fit GitHub's free minutes (P12). Repository secrets are the simplest setup for one person. | Deploying from the user's 4G link (seven failures, no wrangler setting for the timeouts); shrinking the upload with `.assetsignore` (the large `.wasm` files are the engine files D18 needs, leaving any out risks a broken load, and the rest may still fail); waiting for a better network (the user chose CI, 2026-11-29); a GitHub environment for the secrets (extra setup; its protection rules are for teams, and required reviewers on a private repo need a paid plan); `cloudflare/wrangler-action` (a third-party action handed the token, and a second wrangler version beside the one in `package-lock.json`); `npm run deploy` as one step (no place to check the build before upload); deploying on push to `main` (automatic deployment is out of scope); running `check-deployed` only from the user's machine (FR-17/FR-25 timing risk over 4G). |

## Testing strategy
Runner: `flutter test` (Dart, VM) and `npm test` (vitest: `workers` and `node` projects). Every logic task writes its tests first.

| Test file | Covers | Spec edge cases included |
|---|---|---|
| `test/room_id_test.dart` | Fixture valid/invalid IDs; `newRoomId` with a seeded `Random` gives well-formed IDs; a fake `Random` returning 0..63 yields every alphabet character in order (uniform mapping). FR-1, FR-3 | Wrong length, forbidden characters, empty; case differences are different valid IDs. |
| `test/throttle_test.dart` | First event sent at once; events within 50 ms held and only the latest sent at `lastSent + 50`; no event → nothing; `hide` waits for the spacing and replaces a pending position; no two sends < 50 ms apart. FR-8, FR-19 | Fast move that stops right after a send; pointer still → nothing sent. |
| `test/room_state_test.dart` | Every transition of the reducer; cursors only while connected; loss clears cursors; roomFull and invalidLink never change; exact status texts. FR-4, FR-5, FR-6, FR-9, FR-12, FR-14, FR-15, FR-20, FR-21 | Room-full never followed by Disconnected; cursors stay where they are (no fading). |
| `test/room_client_test.dart` | With `fake_async`: welcome → Connected; `full` → room-full and the channel is closed; stream error/done while connecting → Disconnected at once, no reconnect; no welcome by the deadline → Disconnected and closed; a welcome after the deadline is ignored and nothing is sent; 25 s without messages → Disconnected and cursors cleared; `ping` → `pong`; pointer moves throttled on the wire; nothing sent unless Connected. FR-6, FR-7, FR-8, FR-19, FR-21 | Server unreachable; admission after 10 s; network down while connected. |
| `test/board_screen_test.dart` | Each status shows its exact text; button only on invalid-link and room-full, keyboard-activatable, calls `onStartNewBoard`; announcement sent on each status change; cursors drawn at their positions in their colors; a cursor outside the board is not painted; hover/move report board positions, exit and touch-up report "left". FR-9, FR-12, FR-20, FR-23, FR-29, NFR-3 | Different window sizes; touch (pointer up). |
| `server/test/logic.test.ts` | Fixture IDs; `parseClientMessage` accepts valid cursor/hide/pong and rejects each malformed kind (binary, 1025 bytes, bad JSON, unknown type, extra key, missing x, `1e999`, -0.0001, 100000.0001; accepts 0, 100000 and fractions); `pickColor`; `allowUpdate` (30th allowed, 31st within 1 s refused, allowed again after the window slides); `isStale` boundary. FR-3, FR-4, FR-10, FR-15, FR-16, FR-17, FR-25 | Malformed, oversized, out-of-range input. |
| `server/test/room.test.ts` | Through `exports.default.fetch` (from `cloudflare:workers`) with WebSockets: welcome with distinct colors for 10; 11th gets `full` and closes; cursor forwarded to others with the sender's color, never to the sender; same color on every update; `hide` forwarded; closing a socket sends `hide(color)` to the others and frees the slot for a new join; invalid messages not forwarded and the sender can still send; 31st update in a burst not forwarded; bad room ID → 400; IDs differing only in case are separate rooms; everyone leaves then rejoin → fresh room (color 0, nothing received); alarm (triggered with `runDurableObjectAlarm`) sends `ping`, and a socket whose `lastSeenMs` was set old is removed with `hide` sent to the others. FR-2, FR-4, FR-10, FR-11, FR-14, FR-15, FR-16, FR-17, FR-22, FR-24, FR-25 | Two tabs in one room; 11th tab; unused well-formed ID; everyone leaves and rejoins; case; malformed input and flood keep the connection open; closing while the network is down (removed by the sweep). |
| `server/test/repo.test.ts` | `generate()` output equals the committed `lib/protocol.g.dart` and `server/src/protocol.ts`; palette rules from `lib/colors.dart`. P7, FR-10, NFR-3 | Running out of colors is impossible (10 colors = 10 participants). |
| `tools/measure.test.mjs` | `matchLatencies`, `percentile`, `median` on small fixed inputs. NFR-1, NFR-2 | — |

Not automated (checked by hand in the last tasks, with the reason): browser address bar and Back behavior (FR-1, FR-29), NVDA announcements (NFR-3), the three browsers (NFR-5), a real dropped connection (FR-15, FR-21), the deployed address (FR-18), the hosting plan (NFR-4), CI results on GitHub (NFR-6). Background tabs and sleeping computers are best effort and not checked (FR-21). Browser zoom is checked at 100% only.

## Principles check
- **P1** OK: no account; a link opens the board; NFR-2 measured.
- **P2, P3, P4** Not applicable: no drawing or board state in this spec. Cursor updates on one socket arrive in order, so the last position wins.
- **P5** OK: NFR-1 and NFR-2 have numbers and `tools/measure.mjs` measures them.
- **P6** OK: only the files above; every dependency is listed with its reason; no interfaces of our own (`RoomClient` takes the existing `StreamChannel`). The measurement and check tools exist because the completion criteria require evidence against the deployed system.
- **P7** OK with one small flag: messages come from one schema. The room-ID rule is one regular expression written in Dart and in TypeScript (codegen doesn't emit patterns); both test suites check it against the same fixture file. The server's range and size limits are server-only policy, not duplicated.
- **P8** OK: logic is in pure functions with time and randomness as parameters; `main.dart`, `RoomClient` and `index.ts` are thin.
- **P9** OK: tests first in every logic task. The P3 order test doesn't apply (no merge logic yet).
- **P10** OK: the server checks size, shape, room and rate on every message, and the room ID on every connection. Not done: an Origin check and per-client connection limits (out of scope, backlog).
- **P11** OK: no secrets in the repo; Wrangler's login token stays in the user's profile (local fallback). The deploy token and account ID are GitHub Actions repository secrets, the CI host's secret store, passed as environment variables to the two `wrangler` steps only (change 2026-11-29, D21).
- **P12** OK: Workers Free plan (it refuses service at its limits, never bills); SQLite-backed Durable Object as the Free plan requires; hibernation; static assets are free. Rough capacity (to be checked against the current pricing page in T9): about 100,000 Durable Object requests a day, incoming WebSocket messages counted 20 to 1, so about one request a second per participant moving their pointer continuously.
- **P13** OK: web only for this spec; browser-specific code only in `lib/main.dart` and `web/index.html` (reason: the address bar and history exist only in the browser); the connection uses the cross-platform `web_socket_channel`.
- **P14** OK: statuses exposed and announced, button works with the keyboard, contrast checked by a test; the board is exempt.
- **CLAUDE.md** OK: common check after every task; decisions go to `MEMORY.md` in the last task; nothing for later in the code.

## FR coverage
| FR | Implemented in | Tested in |
|---|---|---|
| FR-1 | `room_id.dart` (`newRoomId`), `main.dart` (replaceState) | `room_id_test.dart`; Back checked by hand (T7, T10) |
| FR-2 | `main.dart`, `index.ts` (route, `Room`) | `room.test.ts`; T10 |
| FR-3 | `room_id.dart`, `logic.ts`, `main.dart` | `room_id_test.dart`, `logic.test.ts`; T10 |
| FR-4 | `logic.ts` (`pickColor`), `index.ts`, `room_state.dart` | `logic.test.ts`, `room.test.ts`, `room_state_test.dart`, `room_client_test.dart`; `check-deployed`; T10 |
| FR-5 | `room_state.dart` (initial), `board_screen.dart` | `room_state_test.dart`, `board_screen_test.dart` |
| FR-6 | `room_state.dart`, `room_client.dart` | `room_state_test.dart`, `room_client_test.dart`; T10 |
| FR-7 | `room_client.dart`, `main.dart` (deadline) | `room_client_test.dart`; T10 (blocked `/ws/`) |
| FR-8 | `throttle.dart`, `room_client.dart`, `index.ts` | `throttle_test.dart`, `room_client_test.dart`, `room.test.ts`; `check-deployed` |
| FR-9 | `room_state.dart`, `board_screen.dart` | `room_state_test.dart`, `board_screen_test.dart`; T10 |
| FR-10 | `logic.ts` (`pickColor`), `colors.dart` | `logic.test.ts`, `room.test.ts`, `repo.test.ts`; `check-deployed` |
| FR-11 | `index.ts` (never forwards to the sender) | `room.test.ts`; T10 |
| FR-12 | `board_screen.dart` (exit), `throttle.dart`, `index.ts`, `room_state.dart` | `board_screen_test.dart`, `throttle_test.dart`, `room_state_test.dart`, `room.test.ts`; T10 |
| FR-14 | `index.ts` (`webSocketClose`), `room_state.dart` | `room.test.ts`; `check-deployed`; T10 |
| FR-15 | `index.ts` (alarm), `logic.ts` (`isStale`) | `logic.test.ts`, `room.test.ts`; T10 (real drop) |
| FR-16 | `logic.ts` (`parseClientMessage`), `index.ts` | `logic.test.ts`, `room.test.ts`; `check-deployed` |
| FR-17 | `logic.ts` (`allowUpdate`), `index.ts` | `logic.test.ts`, `room.test.ts`; `check-deployed` |
| FR-18 | `wrangler.jsonc`, `main.dart` (same-host links), `deploy.yml` (D21; `npm run deploy` as the fallback) | T9 (`deploy.yml` run), T10 |
| FR-19 | `throttle.dart`, `room_client.dart` | `throttle_test.dart`, `room_client_test.dart`; T10 |
| FR-20 | `room_state.dart`, `board_screen.dart`, `main.dart`, `web/index.html` | `room_state_test.dart`, `board_screen_test.dart`; T10 |
| FR-21 | `room_client.dart` (watchdog), `room_state.dart` | `room_client_test.dart`, `room_state_test.dart`; T10 (real drop) |
| FR-22 | `index.ts` (memory only, idFromName) | `room.test.ts`; `check-deployed` |
| FR-23 | `board_screen.dart`, `colors.dart` | `board_screen_test.dart`, `repo.test.ts`; T10 |
| FR-24 | `index.ts` (attachment fixed at admission) | `room.test.ts`; `check-deployed` |
| FR-25 | `index.ts` (close, alarm), `logic.ts` | `room.test.ts`, `logic.test.ts`; `check-deployed`; T10 |
| FR-29 | `board_screen.dart` (button), `main.dart` (`location.assign`), `web/index.html` | `board_screen_test.dart`; T7, T10 |
| NFR-1 | `main.dart` (`?measure`), `tools/measure.mjs` | `measure.test.mjs`; run in T9 |
| NFR-2 | `main.dart` (`?measure`), `tools/measure.mjs` | run in T9 |
| NFR-3 | `board_screen.dart`, `main.dart` (`ensureSemantics`), `colors.dart` | `board_screen_test.dart`, `repo.test.ts`; NVDA in T10 |
| NFR-4 | `wrangler.jsonc` (Free plan, SQLite class) | account check in T10 |
| NFR-5 | — | T10 (Chrome, Edge, Firefox) |
| NFR-6 | `.github/workflows/ci.yml` | T1 locally, GitHub result in T10 |

## Order of work
Each step leaves the common check green.
1. Scaffold the Flutter app, the Worker and CI (T1).
2. Protocol schema, generated code, room-ID rule on both sides (T2).
3. Server pure logic (T3), then the `Room` Durable Object and routing (T4).
4. Client pure logic and colors (T5), `RoomClient` (T6), screen and browser glue, first local two-browser run (T7).
5. Measurement mode and tool (T8).
6. Deployed checks tool, deploy from the manually triggered `deploy.yml` (D21), checks and measurements on the public address (T9).
7. Manual acceptance in the three browsers and with NVDA, CI result, hosting plan, docs (T10).

## Open questions
None blocking. The choices under "Needs approval" carry suggested defaults and are settled by approving this plan.

Risks the implementer checks early (no spec impact): whether `@cloudflare/vitest-plugin` needs `build/web` to exist (T1 must pass on a clean checkout, as in CI); whether Flutter web reports a pointer exit when the mouse leaves the browser window (T7; if not, `main.dart` also listens for the document's `mouseleave`); whether `--no-web-resources-cdn` exists in the installed Flutter 3.44.2 (T7; if not, stop and report, D18); whether the bundled engine files keep `build/web` within the Workers Free static-asset limits on per-file size and file count (T7, sizes listed); whether, with the bundled Roboto (D19), Flutter web still requests a fallback font for some glyph (T7; if so, find the glyph, stop and report). NFR-2 now depends on the Worker serving the engine files and the font; it is measured on the public address in T9. On the GitHub-hosted runner (D20, T9): whether the preinstalled Google Chrome is found by `channel: "chrome"` and `xvfb-run` is on the image (if not, stop and report; no `playwright install`). Deploying from the runner (D21, T9): the token's scope (the "Edit Cloudflare Workers" template limited to the user's account; on a permission error stop and report, don't widen it); secrets handling (only in the two `wrangler` steps' `env`, never echoed; the token goes from Cloudflare's page straight into GitHub, never into a file, a terminal or a chat); the first successful deploy reuses the empty `tandem` service left by the first local attempt (no versions, no deployments), which should simply become its first version with the `Room` migration applied; if wrangler refuses it, stop and report (deleting the service needs the user's approval).
