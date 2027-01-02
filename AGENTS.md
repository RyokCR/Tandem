# Tandem

A collaborative whiteboard: users share a canvas, draw on it, and see each other's changes in near real time. Built in Flutter as a portfolio project.

## Status

Spec 001 (walking skeleton: shared room with live cursors) implemented, validated and deployed at https://tandem.ryokwr.workers.dev. Spec 002 (freehand strokes with colors) implemented, validated, deployed and merged to `main`. Spec 003 (eraser) implemented, validated, deployed (build `4cfcc2ce-…`) and merged to `main`; the OpenCode SDD tooling (commit 74e686c) came into `main` with it. Spec 004 (reconnecting) implemented, validated, deployed (build `19396aa8-…`) and merged to `main`. Spec 005 (partial erasing) implemented, validated, deployed (build `50577049748-1`) and merged to `main`. Spec 006 (saved boards) approved 2026-12-22, amended by change 1 (Q28 to Q31, approved 2026-12-22), change 2 (Q32, approved 2026-12-24), change 3 (Q33 and Q34, approved 2026-12-29), change 4 (Q35, approved 2026-12-29) and change 5 (Q36, approved 2026-12-30); plan approved 2026-12-30, the probe on a separate Cloudflare account ran 2026-12-26 to 2026-12-29 and chose route A (`provider-probe-results.md`), and the plan is updated to it, to changes 3 to 5 and to the answers to plan Q11 to Q14; `tasks.md` written 2026-12-30 with 14 tasks (the user's exception to the ten-task limit, for spec 006 only); tasks approved 2026-12-30 and implementation started with T1; T1 to T13 done 2027-01-01; T14's two deploys, measurements and checks by hand done by 2027-01-02, and boards are saved on the live site (live build `53318572751-1`). Still to come for spec 006: the user's acceptance of T14, the validation and the merge to `main`. The SDD tooling is shared by Claude Code and OpenCode: the procedure lives in `.claude/skills/`, Claude Code's entry points stay in `.claude/`, and OpenCode's agents and commands live in `.opencode/`.

## How we work

- **Spec Driven Development.** No implementation without an approved spec. Follow the `sdd` skill (`.claude/skills/sdd/`), which both tools read: phases, templates, EARS requirements, approval gates. Principles are in `docs/constitution.md`; plans check against them.
  - **Direct commands** (a normal session with full tools): `/spec <idea>`, `/spec-review <NNN>`, `/spec-plan <NNN>`, `/spec-tasks <NNN>`, `/spec-implement <NNN> [Tn]`, `/spec-verify <NNN>`. In OpenCode these live in `.opencode/commands/` and load the matching `.claude/skills/<command>/SKILL.md`; in Claude Code they are the skills themselves. Keep the procedure in the skill file so both stay in sync.
  - **Orchestrated workflow:** the `coordinator` agent runs the whole workflow through the `planner` (spec, plan, tasks), `implementer` (one task, tests first) and `reviewer` (spec QA, FR-by-FR validation) subagents. In OpenCode, select `coordinator` as the primary agent; in Claude Code, start with `claude --agent coordinator`. The coordinator has no edit, shell or web tools, so it cannot bypass the workflow.
  - Specs live in `specs/NNN-<slug>/` (`spec.md`, `plan.md`, `tasks.md`) and are written in English.
  - Never move to the next phase without the user's explicit approval.
- **Record decisions in `MEMORY.md`.** When a decision is made or reversed, add it to the decision log with the date and the reason. Check `MEMORY.md` before proposing something already settled.
- **Keep scope to the current version.** Ideas for later go to the backlog in `MEMORY.md`, not into the code.

## Environment

- The dev machine is Windows with no Mac. iOS builds need cloud CI, so target web and Android first.

## Stack

Decided (see `MEMORY.md`: decision log, and "How to run and test"). Packages, toolchain (Flutter 3.44.2, pinned in CI and deploy, Node 24) and how to run and test were settled with the spec 001 plan on 2026-11-25.

- **Client:** Flutter (web and Android).
- **Server:** TypeScript on Cloudflare Workers + Durable Objects, one Durable Object per room; a room's board lives in its memory while anyone is in it. The class is SQLite-backed (the Free plan requires it): finished strokes and removals are written to it and read back when someone opens the room again, so a board is kept after everyone leaves, until nobody has been in its room for 30 days (spec 006). The live site does this since 2027-01-01 (first build `53231624200-1`). Until spec 006 is merged, `main` still has the code that saves nothing: deploy from `spec/006-saved-boards` only.
- **Hosting:** the same Worker serves the Flutter web build. Android APK on GitHub Releases. $0 a month (P12).
- **CI:** GitHub Actions.

**Common check after every task:** `flutter analyze`, `flutter test` and `npm test`. Every tasks.md copies it.

## Tooling map

- `.claude/skills/sdd/`: the SDD methodology both tools load. Edit it here; do not duplicate it.
- `.claude/skills/<command>/`: the direct-phase procedures. OpenCode's `.opencode/commands/<command>.md` are thin adapters that read these files, so the two tools cannot drift.
- `.claude/agents/`: Claude Code's coordinator, planner, implementer and reviewer (Claude `tools`/`disallowedTools` frontmatter).
- `.opencode/agents/`: OpenCode's coordinator (primary) and planner/implementer/reviewer (subagents), using V2 `mode` and `permissions`.
- `.claude/settings.local.json`: Claude Code's local settings. OpenCode configuration would go in `opencode.jsonc` or `.opencode/opencode.jsonc`; this repo has none, so OpenCode uses the built-in `build` agent by default.
