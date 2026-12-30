# Pending MEMORY.md and AGENTS.md update for spec 006, fourth round

**All five edits were applied on 2026-12-30; this file can be deleted.** Five edits: 1 to 3 in `MEMORY.md`, 4 and 5 in `AGENTS.md`. Written 2026-12-30 for the user's two decisions of that day: one spec with 14 tasks, and the approval of plan 006.

How to apply:
- Copy each text exactly as it is inside its code block, without the block's own fences. Each text is one line in its file.
- In edits 2 to 5, only the text under "Replace" changes; the rest of that line stays.
- Checked on 2026-12-30: each text under "Replace" is in its file exactly once, and the decision log's last row is the one named in edit 1. If one is missing or there twice, stop and report instead of adapting it.
- The third round (`memory-update-3.md`) is already applied; these edits assume that text.
- Delete this file once every edit has been applied.

## Edit 1. MEMORY.md, decision log: two new rows

Where: at the end of the table under `## Decision log`, straight after its last row, which starts `| 2026-12-29 | Spec 006 **change 4** (Q35) approved by the user`. Add these two rows in this order, with no blank line before or between them.

Row 1:

```markdown
| 2026-12-30 | Plan 006 (no spec change): **one spec with 14 tasks**, an exception to the `sdd` skill's limit of ten tasks, for spec 006 only; the limit stands for every other spec, and the skill is not changed. The plan's task list goes from 10 to 14 tasks, with no design change. In it the client (tasks 3 to 6) comes before the room (7 to 11), then the measurement rooms and tools (12, 13), then the deploys and acceptance (14); nothing is deployed before task 14. **Not covered:** the approval of plan 006, given later the same day (next row). Full list: `specs/006-saved-boards/tasks.md`. | User decision ("One spec, 14 tasks"); no reason of the user's is recorded. Why it needed a decision: the planner's sizing check found several of the ten tasks too big for one session. The plan's reasoning for the order: once rooms bring boards back, a tab with the old readmission logic would lose a half-drawn stroke after a provider restart, or show a false stroke-limit notice. Rejected: ten tasks, rebalanced (four stay too big and a fifth becomes too big); splitting the spec (the first half still has 10 to 11 tasks, failed saves lose work with no notice until the second half ships, and it needs a spec change and a second acceptance). |
```

Row 2:

```markdown
| 2026-12-30 | **Plan 006 approved by the user** ("Approve the plan" / "Accepts late deletion; writes tasks.md, updates MEMORY.md and AGENTS.md; no code or commit"), with 14 tasks and no spec change. **Accepted with it, a possible late deletion:** after a day when the writes ran out, a board can be deleted up to about two hours past spec 006 FR-12's 24 hours, never earlier. The figure comes from what the probe saw and is not a guaranteed maximum, and the spec doesn't name the case (plan 006, "Server: alarm" and "What the spec may not get", 3). What the approval includes is under "Needs approval" in the plan. **Not covered:** the approval of `tasks.md`, any code, and any commit, push, deploy or measurement run. | User decision; no reason of the user's is recorded. Why the late deletion needed one: in the probe the provider ran alarms 53 to 109 minutes late, and FR-30's exceptions are about writes that fail, not about an alarm that runs late. Not taken: a small spec change that names the case; a second daily check per room. |
```

## Edit 2. MEMORY.md, `## Current state`, the bullet "**Spec 006, saved boards**" (line 15): two replacements

(a) Replace:

```markdown
Plan in draft (`plan.md`, sixth draft, the plan's Q1–Q12 answered), the probe on
```

with:

```markdown
Plan approved 2026-12-30 (`plan.md`, the plan's Q1–Q12 answered; 14 tasks in one spec, the user's exception to the ten-task limit; a possible late deletion accepted, decision log), the probe on
```

(b) Replace:

```markdown
next, the user's approval of the plan; no plan question is open. No tasks or code yet.
```

with:

```markdown
`tasks.md` written 2026-12-30 with 14 tasks; next, the user's approval of the tasks. No code yet.
```

## Edit 3. MEMORY.md, `## Next specs`, item 2 "**Saved boards**" (line 240 before edit 1 adds its rows, 242 after): two replacements

(a) Replace:

```markdown
Plan in draft, the probe on
```

with:

```markdown
Plan approved 2026-12-30, the probe on
```

(b) Replace:

```markdown
next, the user's approval of the plan; no tasks or code yet.
```

with:

```markdown
`tasks.md` written 2026-12-30 with 14 tasks; next, the user's approval of the tasks; no code yet.
```

## Edit 4. AGENTS.md, `## Status` (line 7): two replacements

(a) Replace:

```markdown
plan in draft, the probe on
```

with:

```markdown
plan approved 2026-12-30, the probe on
```

(b) Replace:

```markdown
next, the user's approval of the plan; no tasks or code yet.
```

with:

```markdown
`tasks.md` written 2026-12-30 with 14 tasks (the user's exception to the ten-task limit, for spec 006 only); next, the user's approval of the tasks; no code yet.
```

## Edit 5. AGENTS.md, `## Stack`, the "**Server:**" line (line 28)

Why: saved boards are no longer a later spec. That nothing is written to storage yet is still true and stays.

Replace:

```markdown
saved boards are a later spec.
```

with:

```markdown
saved boards are spec 006, not implemented yet.
```
