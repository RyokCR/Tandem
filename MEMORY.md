# Tandem: project memory

Lasting context for this project: what was decided and why, what's still open, and ideas for later.

## Current state

- **Spec 001, shared room with live cursors** (the walking skeleton, `specs/001-shared-room-live-cursors/`): spec approved 2026-11-25, amended and re-approved 2026-11-29 (Q19). Plan and tasks approved 2026-11-25. Implementation complete 2026-11-29: T1–T10, T1a and T10a done (T10a pinned Flutter to 3.44.2 in CI and deploy). T10 manual acceptance passed: steps 1, 2, 2b, 3 and 6 on the earlier build `8935f2de-…` (not repeated on 3.44.2, user decision), step 4 (dropped connection) on `69ff0ebc-…`, step 5 by automated tests (Q19), step 7 via T10a. Validated FR by FR 2026-11-29 (reviewer verdict APPROVED) and accepted by the user; spec status implemented. Live at `https://tandem.ryokwr.workers.dev`, version `69ff0ebc-30c3-4c51-adc4-001743a420c6` (Flutter 3.44.2). Next: the next spec, to be chosen by the user (see the backlog).
  - Live build: Flutter 3.44.2, version `69ff0ebc-30c3-4c51-adc4-001743a420c6` (deployment `2733a9ea-3084-4536-ba12-09eea5e30a57`, 2026-11-29 20:22:30 UTC) at `https://tandem.ryokwr.workers.dev`, via the manual "deploy" workflow (D21); `tools/check-deployed.mjs` 9/9 PASS from the runner. First deploy 2026-11-29 (version `8935f2de-…`, built with Flutter ≥ 3.47) replaced. The seven local deploy attempts over 4G had failed (retry log under "Deploy").
  - NFR-1 and NFR-2 measured on this build from the runner with the "measure" workflow (D20), both passing: NFR-1 p95 66.9 ms over 410 updates, NFR-2 median 841 ms. Run URLs not recorded (user decision 2026-11-29); figures in T10a's Done line (the earlier build's in T9's).
  - Cloudflare account on the Workers Free plan, `workers.dev` subdomain `ryokwr.workers.dev`, `wrangler login` done on this machine. Free limits seen in the dashboard: 100,000 Workers requests a day, 200,000 observability events a day. Durable Objects free limits (https://developers.cloudflare.com/durable-objects/platform/pricing/, page dated 2026-11-13): 100,000 requests a day (HTTP requests and RPC sessions; incoming WebSocket messages are billed at 20:1), 13,000 GB-s of duration a day, SQLite 5 million rows read and 100,000 rows written a day, 5 GB stored in total. Over a limit, further operations of that type fail with an error; daily limits reset at 00:00 UTC.
- **Spec 002, freehand strokes with colors** (`specs/002-freehand-strokes/`, branch `spec/002-freehand-strokes`): spec approved 2026-11-30 after two QA reviews. Next: plan.md and tasks.md (next session).

## How to run and test

From the repo root (spec 001 plan, D1, D11, D17):
- Run locally: `npm run dev` (builds the Flutter web app, then `wrangler dev` serves it and the Worker at `http://localhost:8787`).
- Test: `flutter analyze`, `flutter test` (Dart, `flutter_test`) and `npm test` (vitest: a `workers` project inside workerd and a `node` project).
- Deploy: the manual "deploy" workflow on GitHub Actions (`.github/workflows/deploy.yml`, D21; procedure below). Local fallback: `npm run deploy` after a one-time `npx wrangler login`.
- Measure NFR-1/NFR-2 on the public address: the manual "measure" workflow (`.github/workflows/measure.yml`, D20), after a green deploy run.

### Windows and slow-network notes (2026-11-28)

- PowerShell's execution policy blocks `npm.ps1`/`npx.ps1`: use `npm.cmd` / `npx.cmd` (or the user may choose to run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`).
- On the slow 4G link, Node 24's network family auto-selection gives each connection attempt only 250 ms, so Node (wrangler, npm, `fetch`) fails with `ETIMEDOUT` while curl works. Fix, in each PowerShell window: `$env:NODE_OPTIONS = "--network-family-autoselection-attempt-timeout=2000"`. Verified 2026-11-28: with it, `wrangler login` succeeded.
- Large npm downloads may still fail on this link. Workaround used in T1 and T8: download the tarball with curl from `registry.npmjs.org`, check its sha512 against the registry's `dist.integrity`, `npm cache add` it, then install. T8 also needed a hand-written `package-lock.json` entry and `npm install --offline`, because npm couldn't fetch playwright-core's registry metadata.

### Deploy (spec 001 plan, D21)

One-time setup (user): a Cloudflare API token from the "Edit Cloudflare Workers" template, Account Resources = the user's account only, Zone Resources = all zones from that account, no IP filter; pasted straight into the GitHub repository secret `CLOUDFLARE_API_TOKEN` (never into a file, a terminal or a chat), plus `CLOUDFLARE_ACCOUNT_ID` (Settings → Secrets and variables → Actions). Workflows must be on `main` to be triggered.

Each deploy:
1. GitHub → Actions → "deploy" → Run workflow on `main`. It builds the web app (checks `"useLocalCanvasKit":true`), runs `wrangler deploy` (URL and version ID in the job summary), checks `wrangler deployments list` isn't empty, waits for `https://tandem.ryokwr.workers.dev/` to answer, then runs `tools/check-deployed.mjs` on it (every line must be PASS). On a Cloudflare authentication or permission error, stop and report; don't widen the token.
2. After a green deploy: Actions → "measure" → Run workflow (input `address`, default the public address). It records the runner's round trip and download figures (upload not measured) and runs `tools/measure.mjs`; it fails only if NFR-1 or NFR-2 prints FAIL (or on a setup error).

Local fallback (only on a good connection), in one PowerShell window from `C:\repos\Tandem`:
1. `$env:NODE_OPTIONS = "--network-family-autoselection-attempt-timeout=2000"`
2. `npx.cmd wrangler whoami` (run `npx.cmd wrangler login` again if not logged in).
3. `npm.cmd run deploy` (needs the user's explicit approval), then `npx.cmd wrangler deployments list` must not print `[]`. Wrangler's debug logs are in `%APPDATA%\xdg.config\.wrangler\logs`.
4. `node tools/check-deployed.mjs https://tandem.ryokwr.workers.dev`: every line must be PASS (FR-17 and FR-25 are timing-sensitive over a slow link).

Retry log of the local attempts over the 4G link (why D21 exists; seven failed attempts in all, per plan D21). Logged ones: 2026-11-28 00:49, 01:02, 01:16 UTC (`npm run deploy`) and 2026-11-29 03:58 (`npm.cmd run deploy`) and 04:04 UTC (`npx.cmd wrangler deploy`), the last two with `NODE_OPTIONS`. Each time the build and the short API calls (service, deployments, `assets-upload-session`) worked, and the parallel multi-MB `POST /workers/assets/upload` calls failed (`UND_ERR_CONNECT_TIMEOUT`, `write ECONNRESET`, `UND_ERR_HEADERS_TIMEOUT`); wrangler has no setting for those timeouts. Logs of the last two: `wrangler-2026-11-29_03-58-57_185.log`, `wrangler-2026-11-29_04-04-03_158.log` in `%APPDATA%\xdg.config\.wrangler\logs`.

## Decision log

| Date | Decision | Why |
|---|---|---|
| 2026-11-22 | Build a collaborative whiteboard as the second portfolio project. A social network "Red-Social v2" comes later. | Anyone can try it in two browser tabs. It shows real-time sync skills that complement Red-Social's distributed-storage focus. Cheap to host, and its specs are easy to test. |
| 2026-11-22 | Name: **Tandem** | Hints at people working together at the same time. |
| 2026-11-22 | Client in Flutter | Portfolio goal. One codebase for web and mobile. |
| 2026-11-22 | Plan and build with Spec Driven Development | User's chosen workflow. The tools will be added later. |
| 2026-11-24 | Hosting budget is **$0 a month**: free tiers only. P12 changed from "about $10 a month". | It's a portfolio project, so it has to stay online indefinitely without costing anything. |
| 2026-11-24 | Hosting: **Cloudflare Workers + Durable Objects**, one Durable Object per room with its own SQLite storage. The same Worker serves the Flutter web build. Android APK on GitHub Releases, CI on GitHub Actions. | The only $0 option that's always on, needs no server upkeep, and stops at its free limits instead of billing. The alternatives are in `docs/hosting-alternatives.md` (local only, not in git). |
| 2026-11-24 | Backend language: **TypeScript** (Durable Objects require it). P7 holds because the messages are defined in one schema and the Dart and TypeScript code is generated from it. | Workers don't run Dart. Generating code from a schema keeps a single definition of the protocol. |
| 2026-11-24 | Spec 001 (Q1, Q7): a well-formed room ID with no participants starts a new empty room; when the last participant leaves, the room ends and nothing carries over. No "board not found". | Nothing is saved in this spec, so there is nothing to find. Keeps rooms stateless. |
| 2026-11-24 | Spec 001 (Q2): desktop web only (Chrome, Edge, Firefox) for acceptance; mobile browsers best effort; Android app in a later spec. | Smallest slice that proves the end-to-end path. |
| 2026-11-24 | Spec 001 (Q3): cursors are identified by a system-assigned color only, no labels or names. | No accounts or names exist yet (anonymous rooms). |
| 2026-11-24 | Spec 001 (Q4): 10 participants per room, 250 ms p95 cursor latency over 200+ updates on the deployed system, cursor removal 2 s after a clean leave / 30 s after a drop, 20 updates/s sent, 30/s accepted. | Numbers confirmed by the user as testable targets (P5). |
| 2026-11-24 | Spec 001 (Q5): acceptance needs a real deploy to the public address; a manual deploy is enough; CI only runs the common checks. | Proves the real path without building deploy automation yet. |
| 2026-11-24 | Spec 001 (Q6): every participant counts toward the 10 until removed (up to 2 s after a clean leave, 30 s after a drop), so a reload in a full room may occasionally be refused. | Simple and honest counting; the rare refusal is acceptable. |
| 2026-11-24 | Spec 001 (Q8): when a tab loses its own connection, it hides all other participants' cursors. | Stale cursors would mislead the user. |
| 2026-11-24 | Spec 001 (Q9, Q15): the room-full message offers "Start a new board" (same as opening the app's address: new room ID, Connecting) plus a hint to reload later; Back returns to the link that showed the message. | Gives the user a way forward, consistent with the invalid-link message. |
| 2026-11-24 | Spec 001 (Q10): show a specific message when free-tier limits are reached. | Tell participants why the service stopped. |
| 2026-11-24 | **Reversed** Q10: no specific capacity message; participants see the ordinary statuses or the page does not load. Moved to the backlog. Q13, which qualified that message, no longer applies. | Simplifies the walking skeleton. |
| 2026-11-24 | Spec 001 (Q11): the new board link replaces the current history entry, so Back goes to the page before the app. | Back shouldn't land on the address without a room ID, which would just create another board. |
| 2026-11-24 | Spec 001 (Q12): no per-client limits on connections or new rooms, beyond the 10 per room and the cursor rate limit. Moved to the backlog. | Keeps the skeleton small; free tiers stop instead of billing (P12). |
| 2026-11-24 | Spec 001 (Q14): a join that clearly fails before 10 seconds (for example the server is unreachable) shows Disconnected at once, with no retry. | Automatic reconnecting is out of scope; the user reloads. |
| 2026-11-24 | Spec 001 (Q16): the 30 s disconnect limit is checked only for a foreground tab on an awake computer; background tabs and sleeping computers are best effort. | Browsers throttle background tabs and sleeping computers, so it can't be guaranteed there. |
| 2026-11-24 | Spec 001 (Q17): the latency target is measured with only the 2 measuring tabs in the room. | A repeatable measurement. |
| 2026-11-24 | Spec 001 (Q18): a new joiner sees an existing cursor only once that participant next moves; last positions are not kept or sent on join (FR-13 removed). | Simplifies the server: no per-room cursor state. |
| 2026-11-25 | Protocol schema format: **JSON Schema**, one flat `Message` type, JSON on the wire; Dart and TypeScript generated with quicktype and committed, with a test that fails if they drift (spec 001 plan, D2). | P7 with the least tooling; plain JSON is easy to debug; message size doesn't matter at 20 messages/s. Protocol Buffers rejected (more tooling). |
| 2026-11-25 | Measurements (NFR-1, NFR-2): a `?measure` console mode in the app plus `tools/measure.mjs` driving the installed Chrome with **playwright-core** (spec 001 plan, D15). | Repeatable numbers for P5; downloads no browsers. |
| 2026-11-25 | Toolchain and packages: **Flutter stable, Node 24 LTS**. Flutter: `web_socket_channel`, `web`, `flutter_web_plugins`; dev `fake_async`. npm (dev): `wrangler`, `typescript`, `vitest`, `@cloudflare/vitest-plugin`, `quicktype-core`, `culori`, `playwright-core`. Flutter app at the repo root, Worker in `server/`, one root `package.json` (spec 001 plan, D1, D11–D14). Node and the test package updated 2026-11-25 (rows below). | Each package has one listed reason; the common check and deploy all run from the root. Node's built-in `WebSocket` serves `tools/check-deployed.mjs`. |
| 2026-11-25 | Hosting: Cloudflare **Workers Free** plan, Worker `tandem` at `https://tandem.<subdomain>.workers.dev`; board links are `/<roomId>`, room connections `/ws/<roomId>`. Manual deploy (`npm run deploy`), no Cloudflare token in the repo or CI (spec 001 plan, D8, D17). | $0 and stops at its limits (P12); a path link is the shortest; no secrets needed anywhere (P11). |
| 2026-11-25 | **Node 24 LTS** locally and in CI (`ci.yml` `node-version: 24`), replacing Node 22 (spec 001 T1a). | The dev machine has Node 24 LTS, which has the built-in `WebSocket`; local and CI should run the same version. |
| 2026-11-25 | **`@cloudflare/vitest-plugin`** replaces `@cloudflare/vitest-pool-workers` for the workerd tests; same `cloudflareTest` API, only import paths changed (spec 001 T1a). | The old package was renamed to this one, is deprecated and gets no updates. |
| 2026-11-28 | The server keeps accepting JSON messages with duplicate keys; the last value wins (JavaScript `JSON.parse` behavior, pinned by a spec 001 T3 test). | Harmless: the message that results is still checked in full. The spec doesn't address it, so no spec change is needed. |
| 2026-11-28 | `stream_channel` (^2.1.4) is a direct Flutter dependency (spec 001 plan change, T6). | It provides D12's `StreamChannel`/`StreamChannelController`; it was already in the dependency tree (transitive via `flutter_test` and `web_socket_channel`), and the `depend_on_referenced_packages` lint requires importing only direct dependencies. |
| 2026-11-28 | Web builds use `--no-web-resources-cdn` (`npm run dev` and `npm run deploy`): Flutter's engine files (CanvasKit) are bundled into `build/web` and served by our Worker, not loaded from Google's CDN (spec 001 plan change, D18). | Loading them from `www.gstatic.com` took a minute or more on the user's network, so loads exceeded FR-7's 10 s and NFR-2 was at risk. |
| 2026-11-28 | Bundle one font: Roboto Regular (weight 400, Google Fonts download, OFL 1.1) as `assets/fonts/Roboto-Regular.ttf`, declared in `pubspec.yaml` and set as the theme's `fontFamily` (spec 001 plan change, D19). No `google_fonts` package. | Without it Flutter web fetched Roboto and Noto Sans Symbols from `fonts.gstatic.com` on every load, a third party on the load path that can delay the status text (FR-7, NFR-2, NFR-3). Now nothing on the load path leaves our origin. |
| 2026-11-29 | **Reversed** the "no Cloudflare token in the repo or CI" part of the 2026-11-25 Hosting row: deploys run from the manually triggered `.github/workflows/deploy.yml` on a GitHub-hosted runner, with `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` as GitHub repository secrets, passed only to the two `wrangler` steps; still no secret in the repo (P11: the host's secret store). Token: the "Edit Cloudflare Workers" template as is, limited to the user's account. `npm run deploy` stays as the local fallback (spec 001 plan change, D21). | Seven deploy attempts over the user's 4G link failed uploading the static assets; the user chose to deploy from CI. Still a manual deploy (spec Q5); automatic deployment stays out of scope. |
| 2026-11-29 | NFR-1/NFR-2 are measured from a GitHub-hosted runner by the manually triggered `.github/workflows/measure.yml`: upload not measured, the runner's network figures recorded only (never failing the job), the job fails only if NFR-1 or NFR-2 prints FAIL; same `concurrency` group `deploy` as `deploy.yml`, without cancelling (spec 001 plan change, D20, approved). | The user's 4G link doesn't meet the spec's reference connection; a runner's datacenter network does, and it already has Chrome, `curl` and `xvfb-run`. |
| 2026-11-29 | Spec 001 reading: "CI only runs the common checks" (Out of scope, Q5) means the automatic push/pull-request pipeline (`ci.yml`) only; the manual `deploy.yml` and `measure.yml` aren't covered by it. No spec change. | Agreed by the user with D20/D21: manual workflows are still manual deploys and measurements, and `ci.yml` keeps its three checks. |
| 2026-11-29 | Flutter pinned to 3.44.2 (the dev machine's version) in `ci.yml` and `deploy.yml` (`subosito/flutter-action@v2` with `flutter-version: 3.44.2`, `channel: stable`), each followed by `flutter pub get --enforce-lockfile` (spec 001 plan change, D17, D21; task T10a). | The unpinned `channel: stable` runner got Flutter ≥ 3.47, whose `package:flutter/material.dart` deprecation made `flutter analyze` fail (3 infos, exit 1), and the live build `8935f2de-…` was built with a Flutter different from the one every local test used. Pinning makes analyze, test and build reproducible. |
| 2026-11-29 | Spec 001 (Q19): NFR-3 verified by automated tests instead of a manual NVDA check; requirement unchanged. | User decision. P14 doesn't prescribe how it's checked and is still met. Avoids installing and running a screen reader for the walking skeleton. |
| 2026-11-29 | Spec 001 validated FR by FR (reviewer verdict APPROVED) and accepted by the user; status implemented. | All requirements met; the reviewer's optional findings moved to the backlog by user decision. |
| 2026-11-30 | Spec 002 (Q1–Q3, Q5): stroke colors are spec 001's 10 cursor colors, starting with the participant's own cursor color; 3 stroke widths, Thin (2), Medium (4, selected on admission) and Thick (8) logical pixels, with keyboard-accessible controls; a tab that joins or reloads sees every stroke on the board while the room exists; others see a stroke point by point, each point within 250 ms p95. | Colors already meet the contrast and distinctness rules from spec 001; a few fixed widths are enough to tell parts of a drawing apart and are easy to make accessible (P14); seeing what is drawn is the point of a shared board (P3); same latency target as cursors (P5). |
| 2026-11-30 | Spec 002 (Q6, Q7): limits of 500 points per stroke (the stroke ends there), 500 strokes per room (then the stroke-limit notice), a full room shown to a joining tab within 5 s. Drawing defaults: only the primary mouse button draws; a stroke ends when the pointer leaves the board and re-entering with the button held starts nothing; strokes stay visible when Disconnected; changing color or width mid-stroke affects only the next stroke; the same stacking order on every board (the drawer's own new stroke may be re-stacked when a simultaneous one arrives); a drawer's cursor keeps showing while drawing; notice text "No more strokes can be added to this board." | Bounded rooms keep storage and join time within the free tier (P12, checked in the plan) and make the targets testable (P5); the defaults are the simplest predictable behavior, confirmed by the user. |
| 2026-11-30 | Spec 002 (Q8): the stroke-limit notice stays until the tab reloads or moves to another address, has no dismiss control, and is announced once. | Nothing removes strokes in this spec, so the room stays full until it ends; one announcement avoids repeating it to screen-reader users. |
| 2026-11-30 | Spec 002 (Q6, Q10, Q13): stroke sends at most 20 per second, at most 10 points and 1024 bytes each; the server accepts 30 stroke messages per second per participant (sliding window) and going over **ends the connection** (the participant is removed as for a clean leave, their stroke ends at its last accepted point). Different from spec 001's cursor rule (FR-17), which still discards excess cursor updates and keeps the connection open. Malformed/invalid messages (FR-25) and refused starts (FR-26) take precedence over FR-27 and never end the connection. | Silently discarding stroke points would leave a stroke different on the drawer's board and everyone else's (P3); ending the connection makes the loss visible and keeps the server simple. Cursor updates can be dropped without harm. |
| 2026-11-30 | Spec 002 (Q3, Q13): spec 001's Out of scope "Saving anything" is partly replaced: the server keeps a room's strokes while the room exists and shows them to every admitted tab, including after a reload; nothing is kept after the room ends. | Joiners and reloaded tabs must see the board (US-4); saved boards are a later spec. |
| 2026-11-30 | Spec 002 (Q13): the color and width controls and the stroke-limit notice are not "over the board" for drawing (pressing them starts no stroke, moving onto them ends one), but the live cursor keeps showing to others while the pointer is over them (spec 001 cursor rules use the whole board area). | Controls must be usable without drawing on the board; spec 001's cursor behavior stays unchanged. |
| 2026-11-30 | **Exception to P4** (temporary, spec 002 Q4): when a room ends (everyone has left, including a lone participant who reloads and is removed before the rejoin arrives), all its strokes are lost. Closed by the saved-boards spec. | Rooms keep nothing after they end (spec 001 FR-22); saving boards is a later v1 spec. Accepted by the user. |
| 2026-11-30 | **Exception to P4** (temporary, spec 002 Q4, Q10, Q13): when a participant's connection ends (lost, or ended by the server under spec 002 FR-27), every point and stroke end of theirs the server never accepted is lost, whether drawn before or after the end, until their tab notices (up to 30 s); only accepted points are kept. Closed by the reconnecting spec. | Reconnecting and resending are a later v1 spec. Accepted by the user. |
| 2026-11-30 | **Exception to P4** (permanent, spec 002 Q9): in a race for the 500th stroke, each drawer whose start the server refuses loses that one stroke (even if already finished on their board) and sees the stroke-limit notice; nobody else ever sees it. Scope: only the refused stroke, only on its drawer's board. | The room limit keeps a room's strokes bounded; waiting for the server before showing a stroke would break P2. Accepted by the user. |
| 2026-11-30 | **Exception to P2** (temporary, spec 002 Q11): a participant can draw only while their tab shows Connected; while Connecting or Disconnected, pressing on the board draws nothing. Closed by the reconnecting spec (v1). | Drawing while disconnected needs sending it later, which belongs to the reconnecting spec. Accepted by the user. |
| 2026-11-30 | "Offline drawing that merges later" moved from the after-v1 backlog into v1: the reconnecting spec includes drawing while disconnected and sending it later (spec 002 Q12). | Closes spec 002's P2 exception within v1. User decision 2026-11-30. |

## Open questions

Suggested answers in brackets. Not decided until they're moved to the decision log.

- **How changes sync:** the server decides the final state, or clients merge with a CRDT. [A small custom CRDT: strokes can only be added or deleted, plus "latest edit wins" fields]
- **Platforms for v1:** [Web and Android. iOS later, through cloud CI] Settled for spec 001 only: desktop web, Android in a later spec (decision log, Q2). Still open for v1 as a whole.
- **Login:** [Anonymous rooms opened by link in v1. Accounts later] Settled for spec 001 only: anonymous, no accounts or names (spec 001 Out of scope; decision log, Q3). Still open for v1 as a whole.

## Proposed v1 scope

Rooms shared by link, freehand strokes with colors, an eraser that removes whole strokes, live cursors, saved boards, reconnecting (including drawing while disconnected and sending it later, spec 002 Q12).

## Backlog (after v1)

Undo where each user undoes only their own actions, shapes, time-lapse replay of a board's history, export to PNG/SVG/PDF, layers, stylus pressure, read-only links.

From spec 001: a specific message when free-tier limits are reached, limits on connections and new rooms per client, automatic deployment from CI, names or labels on cursors. (Android and reconnecting are already planned for v1, in later specs.)

Upgrade to the current Flutter stable and migrate `package:flutter/material.dart` to `package:material_ui` (deprecated since Flutter 3.47; affects `lib/board_screen.dart`, `lib/main.dart`, `test/board_screen_test.dart`), on a good connection (the SDK download is > 1 GB), as its own change; then move the CI and deploy pin to the new version.

Manual screen-reader check of spec 001's statuses with NVDA in desktop Chrome on Windows (spec 001 Q19).

From spec 001 validation: reserved paths: opening `/ws/<anything>` (and static asset paths like `/flutter.js`) in a browser shows the Worker's plain text ("Invalid room ID" 400 / "Expected a WebSocket upgrade" 426) instead of the invalid-link message; decide whether these count as board links (spec question).

From spec 001 validation: the NFR-3 contrast test checks the color constants (`statusForeground`/`statusBackground`) but no widget test asserts that `board_screen.dart` draws the status text and button in those colors; also verify the "Start a new board" button's focus highlight is clearly visible.

From spec 001 validation: remove the unused `cupertino_icons` dependency (a `flutter create` leftover, not in the plan's approved list; its font is still bundled and loaded) (P6).

From spec 001 validation: FR-7 edge: when the 10 s deadline has already passed at startup, `main.dart` still opens a WebSocket before `RoomClient` closes it, so the server may briefly admit and remove the tab; skip opening the socket in that case.

From spec 001 validation: stale doc details: `plan.md` line 2 says the spec was approved 2026-11-25 (re-approved 2026-11-29); plan.md's FR coverage says NFR-1/NFR-2 "run in T9" (re-run in T10a); `CLAUDE.md` says the "Flutter 3.44.2, pinned" toolchain was settled 2026-11-25 (the pin dates from 2026-11-29).

## Known challenges

- Conflicts when users erase or move the same strokes, and undo per user.
- Showing strokes while they're being drawn, without lag. Batch points every ~30–50 ms and smooth them on the receiving side.
- Rendering speed with thousands of strokes: cache finished strokes as a picture, use a spatial index to find what the eraser hits, pan and zoom.
- The change log grows forever, so it needs snapshots and compaction.
- The merge logic used for compaction exists twice: in Dart on the client and in TypeScript on the server. A shared file of test cases that both test suites run keeps them in step (P3, P9).
- Free-plan limits for Workers and Durable Objects (requests a day, storage) cap usage. Check the current numbers before the plan sets capacity targets.
- Reconnecting, and merging changes made while offline.

## Related

- `C:\repos\Red-Social`: the earlier distributed-systems project, a Python Chord DHT over gRPC with SQLite shards.
