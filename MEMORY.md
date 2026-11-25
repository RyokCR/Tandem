# Tandem: project memory

Lasting context for this project: what was decided and why, what's still open, and ideas for later.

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

## Open questions

Suggested answers in brackets. Not decided until they're moved to the decision log.

- **How changes sync:** the server decides the final state, or clients merge with a CRDT. [A small custom CRDT: strokes can only be added or deleted, plus "latest edit wins" fields]
- **Protocol schema:** the format the Dart and TypeScript code is generated from. [JSON Schema: plain JSON on the wire, easy to debug. Protocol Buffers if message size matters]
- **Platforms for v1:** [Web and Android. iOS later, through cloud CI]
- **Login:** [Anonymous rooms opened by link in v1. Accounts later]

## Proposed v1 scope

Rooms shared by link, freehand strokes with colors, an eraser that removes whole strokes, live cursors, saved boards, reconnecting.

## Backlog (after v1)

Undo where each user undoes only their own actions, shapes, offline drawing that merges later, time-lapse replay of a board's history, export to PNG/SVG/PDF, layers, stylus pressure, read-only links.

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
