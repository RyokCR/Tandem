# Pending MEMORY.md update for spec 006, second round

Ready-to-paste text for `MEMORY.md` (edits 1 to 4) and `AGENTS.md` (edit 5), written 2026-12-22 when the user approved spec change 1 ("Approve the change").
**Nothing here has been applied to either file.** The first round (`memory-update.md`) is already applied; these edits assume that text.
The reasons in edit 1 are only those plan.md states for the options the user was given; where none was given, the row says so.
Delete this file once every edit has been applied.

## Edit 1. Decision log

Where: at the end of the table under `## Decision log`, straight after the current last row (2026-12-22, "Spec 006 (saved boards) approved by the user…"). 9 rows.

```markdown
| 2026-12-22 | Spec 006 **change 1** approved by the user ("Approve the change"); spec status approved again (`approved (2026-12-22, amended per Q28 to Q31; previously approved 2026-12-22)`). It records as spec Q28 to Q31 the user's answers, each option (a), to the plan's Q6, Q7, Q2 and Q1, and changes the Context, FR-11, FR-12, FR-18, FR-30, NFR-2, one edge case and the completion criteria. The plan's Q3, Q4, Q5 and Q8, answered (a) the same day, change nothing in the spec. The rows below give the key decisions; the full record is in `specs/006-saved-boards/spec-change-1.md` and the spec's Open questions. | — |
| 2026-12-22 | Spec 006 (Q28, plan Q6): **what the provider's documentation doesn't say is observed** on its free plan on a separate account that is not Tandem's, recording what was observed and when (NFR-2). A throwaway probe outside the repository (`specs/006-saved-boards/probe.md`); the user creates the account, and nothing is deployed there without the user's separate explicit yes. Its results go to `provider-probe-results.md` and choose the plan's route: A as written, B (a storage object per room; 11 tasks, so the spec would be split), or back to the user. Tandem's live service and account are not touched. | The documentation doesn't say what fails at a daily limit (`provider-facts.md` §2, §3), so the design can't show from it that FR-15 holds; the local runtime is not evidence of the hosted limits. Rejected: probing on Tandem's own account (Q6 (c)); no reason for rejecting it is recorded. |
| 2026-12-22 | Spec 006 (Q29, plan Q7): **accepted risk** (permanent, narrow): if, for a room nobody is in, writes fail when the server arranges its next step (the deletion after 30 days, counting them from a restart, or a retry) and keep failing through the hosting provider's own retries, the step is arranged again only when a tab is next admitted. Until then the board is kept longer than 30 days, with no bound if nobody opens its link again, and is never deleted sooner. **Qualifies the 2026-12-22 row on Q25** ("a deletion that fails is tried again"): the retries may stop until then. | Accepted by the user. The spec notes that it keeps storage and loses nothing. Plan D14: the provider doesn't run an alarm again after 6 failed retries until it is set again (`provider-facts.md` §8); with alarms at each room's daily slot just after 00:00 UTC, the case needs the day's writes used up again within minutes of the reset, and nobody opening the link. Rejected (Q7 (b)): a registry of saved rooms woken by a daily scheduled job: a second class, writes for every board, a request per saved board a day, and Free-plan terms for scheduled triggers not in the provider facts. |
| 2026-12-22 | Spec 006 (Q30, plan Q2): **the states the server's order rules out are checked, not staged**: a tab without the not-saved notice that knows a change was applied although its save failed (S5 and R4 without the notice, and Q27's contrast case). A test shows that the server tells every tab that saving fails before any message from which it could learn that such a change was applied, and the random-order test checks it at every step. The tab derives the reasons of FR-31 itself. Rests on the provider holding outgoing messages until the writes before them are durable, which its documentation implies without naming these messages (`provider-facts.md` §7); the probe checks it, and if it is contradicted the plan goes back to the user. | User decision. The reason put to the user (plan D9): no flag, no clock, less to go wrong (P6). Rejected (Q2 (b)): a flag kept in storage, a field in `welcome` and a 30-day clock in the tab, tested on the pure functions only: about 30 lines whose result differs only in states the server can't produce. |
| 2026-12-22 | Spec 006 (Q31, plan Q1): **the 10-second heartbeat moves to a timer in memory**. The timer that notices lost connections no longer uses storage: no room needs storage to keep going, a visit to a room that keeps nothing writes nothing, and a measurement room writes nothing at all (changes the precision recorded with spec Q4). Storage alarms are set only at each room's daily slot (plan D14). Relies on timers firing while standard WebSockets are open, which the probe and a new deployed check show. | User decision. The reasons put to the user (plan D4): each run of the 10-second alarm costs one row written and one request (`provider-facts.md` §1), about 7,200 of each on an ordinary day (7.2% of each daily limit); a join waits for the alarm to be set, so if that fails at a limit (not documented), joins fail. Rejected: keeping the 10-second alarm (Q1 (b)). |
| 2026-12-22 | Plan 006 (Q3; no spec change): **the measurement secret** `MEASURE_SECRET` is set by the "deploy" workflow from GitHub's repository secrets with `wrangler deploy --secrets-file` (written to a file in the runner's temporary folder, passed, then removed); later deploys keep it. The user creates it; it is never in the repository (P11). | User decision. The reason put to the user (plan D12): the workflow sets it in the same deploy, and later deploys keep it (`provider-facts.md` §13). Rejected (Q3 (b)): setting it by hand with wrangler or the dashboard, a change outside the workflow. |
| 2026-12-22 | Plan 006 (Q4; no spec change): **the ordinary day's assumptions** behind spec 006 NFR-2's estimates: 4 participants per room, strokes of 100 points, and 5 more minutes of pointer movement per participant (the full list in plan 006, "Estimates"). | Accepted by the user; no reason of the user's is recorded. The plan notes that requests depend on what people do, not on saving: with strokes of 500 points, drawing alone would take about 83% of the daily requests. |
| 2026-12-22 | Plan 006 (Q5; no spec change): **spec 006 NFR-1 (b)** (a full board after a deploy) is measured inside the deploy run, through an optional input of the "deploy" workflow: five full rooms drawn before the upload and joined first after it. | User decision. The reason put to the user (plan D13): its joins must be the first after the upload, from the same runner. Rejected: a separate run after the deploy, since anything that opened the rooms first would spoil it. |
| 2026-12-22 | Plan 006 (Q8; no spec change): **one saved format**: after a failure, a retry writes everything missed in one transaction, in the same format as every save. | User decision. The reason put to the user (plan D15): whether rolled-back rows count toward the daily writes is not documented (`provider-facts.md` §9), and it matters only while the total storage is full. Rejected (Q8 (b)): a catch-up journal of a few large values, folded into rows later: a second place where a stroke can be, a fold step, more tests and more CPU at reading, and its benefit rests on a large value being one row (not documented). |
```

## Edit 2. Current state

Where: under `## Current state`, replace the bullet that starts "**Spec 006, saved boards**" (today line 15) with:

```markdown
- **Spec 006, saved boards** (`specs/006-saved-boards/`): spec approved 2026-12-22 ("I approve the spec we will start with planing on the next session"), Q1–Q27 answered; amended the same day by change 1 (Q28 to Q31, raised by the plan; `spec-change-1.md`) and approved again 2026-12-22 ("Approve the change"). Plan in draft (`plan.md`, third draft, the plan's Q1–Q8 answered), waiting for a probe on a separate Cloudflare account (`probe.md`; results to go in `provider-probe-results.md`), which chooses the route; the plan's Q9 is still open. No tasks or code yet. The live build is still spec 005's, `50577049748-1`, which saves nothing.
```

## Edit 3. Known challenges

Where: under `## Known challenges`, as a new bullet straight after the one that starts "Free-plan limits for Workers and Durable Objects".

```markdown
- Provider facts for spec 006: `specs/006-saved-boards/provider-facts.md` holds the facts about SQLite-backed Durable Objects on the Workers Free plan, checked against Cloudflare's documentation on 2026-12-22, each with its page and that page's date. Where it says "not documented", nothing is inferred; the probe (spec 006 Q28) observes those points.
```

## Edit 4. Next specs

Where: under `## Next specs`, replace item 2 ("2. **Saved boards** (v1): specified as spec 006…", today line 210) with:

```markdown
2. **Saved boards** (v1): specified as spec 006 (`specs/006-saved-boards/`), approved 2026-12-22 and amended the same day (change 1, Q28 to Q31, approved 2026-12-22). Plan in draft, waiting for a probe on a separate Cloudflare account; no tasks or code yet. A room's board survives everyone leaving, a server restart and a deploy, and is deleted after 30 days with nobody in the room. Once implemented and deployed, it closes the temporary P4 exception of spec 002 Q4 (also applied to restarts in spec 004 Q2, Q20).
```

## Edit 5 (separate file). AGENTS.md, Status paragraph

Also not applied. Where: in `AGENTS.md` under `## Status`, replace the sentence "Spec 006 (saved boards) approved 2026-12-22; no plan, tasks or code yet." with:

```markdown
Spec 006 (saved boards) approved 2026-12-22 and amended the same day (change 1, Q28 to Q31, approved 2026-12-22); plan in draft, waiting for a probe on a separate Cloudflare account; no tasks or code yet.
```
