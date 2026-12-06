# Tandem

A collaborative whiteboard: users share a canvas, draw on it, and see each other's changes in near real time. Built in Flutter as a portfolio project.

## Status

Spec 001 (walking skeleton: shared room with live cursors) implemented, validated and deployed at https://tandem.ryokwr.workers.dev. Spec 002 (freehand strokes with colors) implemented, validated, deployed and merged to `main`. Spec 003 (eraser) in progress on branch `spec/003-eraser`: spec, plan and tasks approved. The SDD tooling is set up in `.claude/`.

## How we work

- **Spec Driven Development.** No implementation without an approved spec. Follow the `sdd` skill (`.claude/skills/sdd/`): phases, templates, EARS requirements, approval gates. Principles are in `docs/constitution.md`; plans check against them.
  - Commands: `/spec <idea>`, `/spec-review <NNN>`, `/spec-plan <NNN>`, `/spec-tasks <NNN>`, `/spec-implement <NNN> [Tn]`, `/spec-verify <NNN>`.
  - Agents: `coordinator` runs the whole workflow through `planner` (spec, plan, tasks), `implementer` (one task, tests first) and `reviewer` (spec QA, FR-by-FR validation).
  - Normal sessions have full tools. For a session run by the coordinator, start it with `claude --agent coordinator` (it can't edit files or use git itself).
  - Specs live in `specs/NNN-<slug>/` (`spec.md`, `plan.md`, `tasks.md`) and are written in English.
  - Never move to the next phase without the user's explicit approval.
- **Record decisions in `MEMORY.md`.** When a decision is made or reversed, add it to the decision log with the date and the reason. Check `MEMORY.md` before proposing something already settled.
- **Keep scope to the current version.** Ideas for later go to the backlog in `MEMORY.md`, not into the code.

## Environment

- The dev machine is Windows with no Mac. iOS builds need cloud CI, so target web and Android first.

## Stack

Decided (see `MEMORY.md`: decision log, and "How to run and test"). Packages, toolchain (Flutter 3.44.2, pinned in CI and deploy, Node 24) and how to run and test were settled with the spec 001 plan on 2026-11-25.

- **Client:** Flutter (web and Android).
- **Server:** TypeScript on Cloudflare Workers + Durable Objects, one Durable Object per room with its SQLite storage.
- **Hosting:** the same Worker serves the Flutter web build. Android APK on GitHub Releases. $0 a month (P12).
- **CI:** GitHub Actions.

**Common check after every task:** `flutter analyze`, `flutter test` and `npm test`. Every tasks.md copies it.
