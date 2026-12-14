# Tandem

**English** · [Español](README.es.md)

[![ci](https://github.com/RyokCR/Tandem/actions/workflows/ci.yml/badge.svg)](https://github.com/RyokCR/Tandem/actions/workflows/ci.yml)

Tandem is a collaborative whiteboard: people share a board by link, draw on it, and see each other's cursors and strokes in near real time. It is built in Flutter as a portfolio project.

**Live demo:** https://tandem.ryokwr.workers.dev

## About

Tandem is a shared whiteboard you can open instantly. There is no account and no sign-up: opening the app gives you a new board with its own link, and anyone you send that link to is on the same board a moment later, seeing your pointer and your strokes as you draw.

Under the hood, each room is one Cloudflare Durable Object that every participant connects to over a WebSocket. The server decides the order of every change, so every board in the room ends up the same, while your own drawing shows at once without waiting for it. Latency targets are measured on the deployed system, not on a laptop: on the current build, from a GitHub runner, other participants see a cursor move within 86.0 ms p95, each stroke point within 101.3 ms p95, and an erase on a full 500-stroke board within 89.6 ms p95 (each target: 250 ms). It all runs on free tiers, at $0 a month.

It is built spec by spec with Spec Driven Development: every feature starts as a written spec with testable requirements, then a plan and a task list, implemented test-first and validated requirement by requirement, with AI agents doing the planning, implementing and reviewing under human approval at each step (see [How it's built](#how-its-built)).

## Try the demo

1. **Open https://tandem.ryokwr.workers.dev.** You get a new, empty board, and the address bar changes to that board's own link. The status reads "Connecting…", then "Connected".
2. **Invite someone.** Copy the link from the address bar (there is no copy button) and open it in a second tab, another browser or another device. Each participant gets a cursor color; you see the other's cursor once their pointer moves over the board.
3. **Draw.** Press and drag with the mouse. Pick one of 10 colors (yours starts as your cursor color) and Thin, Medium or Thick. The toolbar controls work with the keyboard too; drawing itself needs a pointer. Strokes appear on the other board as they are drawn, and anyone who joins later sees the whole board.
4. **Erase.** Select the eraser control after the widths, then pick Small, Medium or Large. Pressing and dragging removes every whole stroke the eraser touches, anyone's. Select the eraser again, or any color or width, to go back to drawing.

What you may run into:

- **Room full.** A board holds 10 participants. The 11th sees "This board is full. Reload the page later to try again, or start a new board." with a "Start a new board" button.
- **Stroke limit.** A board holds 500 strokes. Past that you see "No more strokes can be added to this board."; erasing strokes frees room again.
- **Nothing is saved.** A board lasts only while someone is on it. Once everyone has left, its link opens a new empty board.

## Known limitations

- Supported browsers are desktop Chrome, Edge and Firefox. Phones and touch are best effort.
- A dropped connection can take up to about 30 seconds to show as "Reconnecting…". The tab then retries by itself, every 1 to 10 seconds for the first 5 minutes and then about once a minute; if 10 other people have filled the board meanwhile, it waits for a free place. A tab that has never connected stays on "Connecting…" and can't draw yet.
- Changes not sent yet exist only in the open tab: reloading or closing it loses them. The browser normally asks before you leave, but not if it crashes, nor for changes sent on a connection that dropped without the tab noticing yet.
- If the room ends while you are disconnected (nobody is left connected, or the server restarts), the strokes the server already had in full are gone. Your tab rejoins a new board and sends only your strokes that the server had not fully received.
- If the board already has 500 strokes when a stroke of yours arrives after rejoining, that stroke is refused and disappears from your board, with the stroke-limit notice.
- Erasing across a very crowded board can take about a second to repaint, and a few seconds on a machine without a GPU.

## Features

- **Shared rooms by link with live cursors** ([spec 001](specs/001-shared-room-live-cursors/spec.md)). Opening the app creates a new empty board with its own link; anyone who opens that link joins the room and sees everyone's pointer move. Up to 10 participants per room.
- **Freehand strokes with colors and widths** ([spec 002](specs/002-freehand-strokes/spec.md)). 10 colors and three widths (thin, medium, thick); everyone sees everyone's strokes as they are drawn. Up to 500 strokes per room.
- **Eraser** ([spec 003](specs/003-eraser/spec.md)). Removes whole strokes, anyone's, in one of three eraser sizes; erasing frees room for new strokes.
- **Automatic reconnecting** ([spec 004](specs/004-reconnecting/spec.md)). When the connection drops, the status shows "Reconnecting…" and you can keep drawing and erasing. Once the tab rejoins, it shows the room's current board and sends the changes the server had not received.

## Stack

- **Client:** Flutter, web build (Android planned).
- **Server:** TypeScript on Cloudflare Workers + Durable Objects, one Durable Object per room; a room's board lives in its memory while anyone is in it. The class is SQLite-backed (the Free plan requires it) but nothing is written to it yet; saved boards are a later spec.
- **Hosting:** the same Worker serves the Flutter web build. Runs on the free tier, $0 a month.
- **CI/CD:** GitHub Actions for CI, deploy and measure.

## Getting started

Prerequisites: Flutter 3.44.2 (the version pinned in CI and deploy) and Node 24.

```sh
npm install
flutter pub get
```

Run locally (builds the Flutter web app, then `wrangler dev` serves it and the Worker):

```sh
npm run dev
```

Then open http://localhost:8787.

Tests (the check run after every task and in CI):

```sh
flutter analyze
flutter test
npm test
```

`npm test` runs vitest with a `workers` project inside workerd and a `node` project.

**Windows:** if PowerShell's execution policy blocks `npm.ps1`/`npx.ps1`, use `npm.cmd` and `npx.cmd`.

## Deploy

Both workflows are run by hand from the Actions tab, on `main`:

- **deploy** (`.github/workflows/deploy.yml`) builds the web app, runs `wrangler deploy`, and checks the public address with `tools/check-deployed.mjs`.
- **measure** (`.github/workflows/measure.yml`), after a green deploy, measures latency and load time against the spec targets with `tools/measure.mjs`.

They need the repository secrets `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`. Local fallback: `npm run deploy` after a one-time `npx wrangler login`.

## Project layout

```
lib/                 Flutter client (board screen, room connection, strokes)
server/              Cloudflare Worker and room Durable Object (src/) and their tests (test/)
protocol/            Message schema shared by client and server; `npm run gen` regenerates the code
tools/               Deployed-site check and measurement scripts
test/                Flutter tests
specs/               One folder per spec: spec.md, plan.md, tasks.md
docs/                Project constitution and hosting notes
.github/workflows/   ci, deploy and measure
```

## How it's built

Tandem follows Spec Driven Development: no code without an approved spec, plan and task list, each checked against the [constitution](docs/constitution.md). Specs live in [`specs/`](specs/). The workflow runs on a coordinator agent with planner, implementer and reviewer subagents, set up for both Claude Code ([`.claude/`](.claude/)) and OpenCode ([`.opencode/`](.opencode/)); decisions are logged in [`MEMORY.md`](MEMORY.md).
