# Tandem: project memory

Lasting context for this project: what was decided and why, what's still open, and ideas for later.

## Current state

- **Spec 001, shared room with live cursors** (the walking skeleton, `specs/001-shared-room-live-cursors/`): spec approved 2026-11-25. Plan and tasks in progress. No code yet.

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

## Open questions

Suggested answers in brackets. Not decided until they're moved to the decision log.

- **How changes sync:** the server decides the final state, or clients merge with a CRDT. [A small custom CRDT: strokes can only be added or deleted, plus "latest edit wins" fields]
- **Protocol schema:** the format the Dart and TypeScript code is generated from. [JSON Schema: plain JSON on the wire, easy to debug. Protocol Buffers if message size matters]
- **Platforms for v1:** [Web and Android. iOS later, through cloud CI] Settled for spec 001 only: desktop web, Android in a later spec (decision log, Q2). Still open for v1 as a whole.
- **Login:** [Anonymous rooms opened by link in v1. Accounts later] Settled for spec 001 only: anonymous, no accounts or names (spec 001 Out of scope; decision log, Q3). Still open for v1 as a whole.

## Proposed v1 scope

Rooms shared by link, freehand strokes with colors, an eraser that removes whole strokes, live cursors, saved boards, reconnecting.

## Backlog (after v1)

Undo where each user undoes only their own actions, shapes, offline drawing that merges later, time-lapse replay of a board's history, export to PNG/SVG/PDF, layers, stylus pressure, read-only links.

From spec 001: a specific message when free-tier limits are reached, limits on connections and new rooms per client, automatic deployment from CI, names or labels on cursors. (Android and reconnecting are already planned for v1, in later specs.)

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
