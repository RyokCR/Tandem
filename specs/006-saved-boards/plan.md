# Plan 006 — Saved boards
Implements: `specs/006-saved-boards/spec.md` (approved 2026-12-22; amended by change 1, Q28 to Q31, `spec-change-1.md`, approved by the user 2026-12-22, by change 2, Q32, `spec-change-2.md`, approved by the user 2026-12-24, by change 3, Q33 and Q34, `spec-change-3.md`, approved by the user 2026-12-29, by change 4, Q35, `spec-change-4.md`, approved by the user 2026-12-29, and by change 5, Q36, `spec-change-5.md`, approved by the user 2026-12-30).
Status: approved (2026-12-30), the seventh draft, with one reading of FR-12 accepted (a possible late deletion) and no spec change ("The user's decisions"). **14 tasks in one spec**, the user's exception to the ten-task limit; they are in `tasks.md`, approved the same day. **Route A**: the probe ran from 2026-12-26 to 2026-12-29 and conditions A1 to A7 hold (`provider-probe-results.md`). The user accepted the limit test's results on 2026-12-29 ("What the probe showed"). The plan includes spec change 3, which records the user's answers to Q9 and Q10, and the answers to Q11 (D18) and Q12 (two narrow cases accepted; spec change 4). The seventh draft changed the task list and corrected four points about it and the tests; the design stayed the same. After the approval, the user accepted four readings of the saved format and asked for three gaps to be fixed, and then for a review's nine findings to be fixed and the limit of Q13 to be added (all 2026-12-30; "The user's decisions"). The same day the user approved spec change 5, which answers Q14, task 10 in two sittings, one more rare case of a late deletion ("What the spec may not get", 4), and the corrections N1 to N6. No question is open for the user here; tasks 3 and 4 were started at the user's word and are done (2026-12-30).

Builds on the code and plans of specs 001 to 005 (decisions cited as 001-Dx … 005-Dx). Toolchain unchanged (Flutter 3.44.2, Node 24). No new dependency.

**Provider facts.** `specs/006-saved-boards/provider-facts.md` (checked against Cloudflare's documentation on 2026-12-22) answers F1 to F14. This plan cites it as **PF n** (its section n), with the page and that page's date wherever a figure or a decision relies on it. Where it says "not documented", this plan treats the point as unknown and fills nothing in from memory, unless the probe observed it (spec Q28; `provider-probe-results.md`, cited as **the probe**). What happens at the four free plan limits it leaves out stays unknown, an accepted risk (spec Q32; "The four limits the probe leaves out"). Figures are arithmetic estimates, not measurements, unless a measurement is cited.

## The user's decisions
Answers to this plan's questions, all option (a): Q1 to Q8 (second draft) on 2026-12-22, Q9 to Q12 on 2026-12-29, Q13 and Q14 on 2026-12-30. Those that change the spec are spec change 1 (spec Q28 to Q31), spec change 3 (spec Q33 and Q34), spec change 4 (spec Q35, approved 2026-12-29 with the three consequences it lists) and spec change 5 (spec Q36, approved 2026-12-30).

| Plan Q | Spec Q | Decision | Where |
|---|---|---|---|
| Q6 | Q28 | FR-15 is settled by a probe on a **separate free Cloudflare account** before this plan is approved (since 2026-12-24, for the daily writes only: spec Q32). The user creates the account and gives a separate explicit yes before anything is deployed there. | "The probe and the routes"; `probe.md` |
| Q7 | Q29 | The residual lost-alarm case is accepted: writes failing at a room's slot just after 00:00 UTC through all 6 provider retries, and nobody opening the link again. Such a board may be kept longer than 30 days, never deleted sooner. Spec change to FR-30. | D14; "Server: alarm" |
| Q2 | Q30 | For the states D3's order rules out (a tab without the notice that knows a change was applied although its save failed: S5, R4, Q27's contrast case), a server-order test and a check at every step of the random-order test replace the completion criteria that would stage them. The proof relies on the output gate holding WebSocket sends (PF7, implied), which the probe checks. FR-31's reasons are derived by the tab. Spec change to those criteria. | D3, D9; Testing |
| Q1 | Q31 | The 10-second heartbeat moves from the storage alarm to an in-memory timer. Spec change to FR-11, FR-18 and Context. | D4 |
| Q8 | — | One saved format: a retry writes everything missed in one transaction. | D15 |
| Q4 | — | The ordinary day's assumptions are accepted: 4 participants per room, strokes of 100 points, 5 more minutes of pointer movement per participant. | Estimates |
| Q3 | — | `MEASURE_SECRET` is set by the deploy workflow from GitHub's secrets with `wrangler deploy --secrets-file`. | D12; Tools |
| Q5 | — | NFR-1 (b) is measured through an optional input of the deploy workflow. | D13; Tools |
| Q9 | Q33 | No stroke end or removal can be applied while the save that catches up is running, so the criterion and the edge case on it are replaced: a stroke end and a removal handled right after a catch-up are each saved by their own save. FR-25's rule does not change. | "Server: save"; Testing |
| Q10 | Q34 | When a room can't answer a join attempt, the Worker's entry answers `unreadable` in its place, so the tab shows the can't-load message and gets in by itself later. That is what happens to a room nobody is in, or that restarted, while the day's writes are used up. Spec change to FR-20 and FR-21. | D17; "Server: entry" |
| Q11 | — | "Close the gap": when a room's own code fails partway through a join, the join takes the tab out again, and recording the visit is the join's last step. No spec change: it meets FR-20, whose two exceptions cover the two cases of Q12. | D18; "Server: join" |
| Q12 | Q35 | "Accept both": two narrow exceptions to FR-20's "change nothing that is kept" and "not a visit". (1) A join that fails after removing the tab's earlier connection: that connection's stroke stays ended and saved, and its leaving is recorded. (2) The room admits the tab and its answer is lost: the visit counts. Spec change to FR-12 and FR-20. No code or task changes. | "Server: join"; "Server: entry"; D18 |
| Q13 | — | "Add limit": a join pads a tab's record with at most the last 1000 answers. No spec change. | "Server: join"; `padAnswers` |
| Q14 | Q36 | An answer received in a readmission cut short counts for its own start only. Spec change to Definitions (last full connection). | "Client: a readmission"; D9 |

On 2026-12-24 the user also decided how the probe runs (no spec change): over three days, in GitHub Actions from a separate private repository, `tandem-probe`, instead of on the user's computer. See "The probe and the routes", "How the probe runs".

The same day the user accepted, as **spec change 2 (Q32)**, that the probe tests the daily writes only: what happens at the daily limits on requests, on time in memory and on reads, and at the total storage, stays unknown until the live site reaches one. No FR changes. See "The four limits the probe leaves out".

On 2026-12-29 the user approved **spec change 3** with the six consequences it lists (`spec-change-3.md`), and **no deploy rule was added**. A deploy restarts every room, so one made while the day's writes are used up keeps everyone out, tabs that reload included, until the limit lifts. A rule against that was offered, and the user chose not to have one.

On 2026-12-30 the user decided **one spec with 14 tasks** ("One spec, 14 tasks. Planner updates the plan with 14 tasks and four corrections; no tasks.md yet"): an explicit exception to the `sdd` skill's limit of ten tasks, for spec 006 only. No reason of the user's is recorded. Offered and rejected:
- Ten tasks, rebalanced: tasks 3, 4, 6 and 7 of the earlier list stay too big for one session, and task 5 becomes too big.
- Splitting the spec: the first half would still have 10 to 11 tasks, failed saves would lose work with no notice until the second half ships, and it needs a spec change and a second acceptance.

That decision was about the task list. The plan was approved after it, the same day (next).

On 2026-12-30 the user **approved this plan and accepted the possible late deletion** ("Approve the plan" / "Accepts late deletion; writes tasks.md, updates MEMORY.md and AGENTS.md; no code or commit"). No reason of the user's is recorded.
- What the user was told: after a day when the writes ran out, a board could be deleted up to about two hours past FR-12's 24 hours, never earlier; the figure comes from what the probe saw and is not a guaranteed maximum; the spec doesn't name the case.
- The spec is not changed. Offered and not taken: a small spec change (a sentence in FR-30), and a second daily check per room (a change to D14).
- Not covered: the approval of `tasks.md`, any code, and any commit, push, deploy or measurement run.

On 2026-12-30, after task 2, the user **accepted four readings of saved format 1** that task 2 made where this plan was silent ("Accept, hold task 3" / "Planner records them and proposes the limit; task 3 waits for your word"). No reason of the user's is recorded. No spec change.
1. A stroke's `r` is `""` when nothing of it is erased ("Storage").
2. A cut whose stroke was not saved is written as null in the tab's record, like its answer ("Storage").
3. The "highest identity kept", from which new identities start, counts the identities in the records (answers and cuts) too, not only the strokes on the board. So an erased stroke's identity is not given again even if the clock goes back (FR-24; `firstIdentity`, D6).
4. Four more things make a board unreadable ("Damage and newer formats").

The limit mentioned there is Q13, answered later the same day (below).

On 2026-12-30 the user also asked for **three gaps to be fixed** ("fix those 3 gaps, and make another scan for more possible gaps in the tasks"). The gaps were found by reading, while Q13 was worked out. The rules below are the planner's wording of the fixes. No requirement, message or saved format changes.
1. When `seen` moves at a readmission ("Client: a readmission", Start numbers). Without it, a later short loss would replay an answer the tab had already been told in `ready`, and a newer stroke could take an older one's identity (P3).
2. A start numbered beyond the record is not saved (same place).
3. What the room remembers of a tab that only watched goes when the tab leaves ("Server: a tab leaves"). With it, when the records' limits are applied, which this plan had not said.

Later on 2026-12-30 a review of the plan and the tasks found nine more problems, and the user decided: **"Fix all, add limit"** / "Planner fixes plan and tasks, reviewer rechecks; task 3 waits, no commit". No reason of the user's is recorded. The limit is Q13, option (a). The fixes below are the planner's wording; they are marked "review 1" to "review 9" where they are applied. Saved format 1, the messages and the code of `saved.ts` don't change (one comment of it does: N6, below).

| Review | Problem | Rule now | Where | Task |
|---|---|---|---|---|
| 1 | What an answer proves in a readmission cut short was not defined | It counts only for its own start (Q14; spec Q36, change 5) | "Client: a readmission", "An answer in a readmission cut short" | 3, 4, 5 |
| 2 | A stroke applied and erased while saving failed was recorded as never saved | In a record, every identity counts as saved except that of a stroke still being drawn; while saving fails, only `save()` writes records | "Storage"; "Server: save" | 7, 8, 9, 10 |
| 3 | "Left by a restart" was never written | The join that did the reading writes those marks, in its last step | "Server: join" | 10 |
| 4 | No alarm until the next timer run after a first save | `setAlarm` is called just before the first save | "Server: save"; D14 | 10 |
| 5 | Damage was still remembered after the board was deleted | A deletion that works also clears it from memory | "Damage and newer formats"; "Server: alarm" | 11 |
| 6 | `evictDurableObject` can't stage a restart here | `abortAllDurableObjects()`, and `tick(now)` called directly | "Testing strategy" | 7 to 12 |
| 7 | Three completion criteria had no named test | G8, G9 and G10 | "FR coverage" | 5, 8, 10 |
| 8 | "Known applied" also matched a stroke still being drawn | It has to be finished on the tab's board | "Client: a readmission" | 4 |
| 9 | "At most 712 rows" was too low, and what is remembered had no stated limit | At most 1,422 rows; what is remembered goes by what is in storage | "Storage"; Estimates | 7, 9 |

The reviewer then checked those fixes, and later on 2026-12-30 the user decided: **"Approve, hold task 3"** / "Planner updates the documents, decisions go in MEMORY.md; no code or commit". The question was "Do you approve spec change 5, task 10 in two sittings, the rare late-deletion case, and these corrections to the documents?". No reason of the user's is recorded. So:
- **Q14 is closed** with option (a), and spec change 5 (spec Q36) is applied in spec.md.
- **Task 10 stays one task, done in two sittings** ("Order of work and task list"). Still 14 tasks.
- **One more case of a late deletion is accepted**, beside the one accepted with this plan ("What the spec may not get", 4). The spec is not changed for it.
- **The corrections**, in the planner's wording, marked "N1" to "N6" where they are applied:

| | Problem | Rule now | Where | Task |
|---|---|---|---|---|
| N1 | After a failed first save, `visit` could be left in storage without `room`, which reads as damaged: a new board locked for 30 days | `visit` is written on its own only if something is kept for the room | "Storage"; "Server: join", "save", "timer", "last participant removed" | 9, 10 |
| N2 | The late deletion above was called already accepted | It is accepted now, as a case of its own | "What the spec may not get", 4 | 10 |
| N3 | B's own start stayed in `sent` after its `accepted` was replayed, so the browser would ask because of a change the tab knows was applied | It leaves `sent`; nothing else does | "Client: a readmission"; `takeAnswer` | 3, 4, 5 |
| N4 | "No fake timers with a restart" left tests no way to move the date | Fake only `Date`, never `setInterval` | "Testing strategy" | 7 to 12 |
| N5 | A fourth case in which the options of Q14 differ was missing | Added; it speaks for (a) | Q14; `spec-change-5.md` | — |
| N6 | A comment in `saved.ts`, and two rules on the first write after a deploy, disagreed with review 2 | The comment is corrected in task 7; `visit` alone neither deletes the old records nor updates `room` | "Storage" | 7, 10 |

## What the facts changed
- **Alarms cost** (PF1; DO pricing, 2026-12-11): each `setAlarm` is one row written and each alarm run is one request. Today's 10-second alarm therefore costs 360 rows and 360 requests an hour per room in use: 7,200 of each on an ordinary day (7.2% of each daily limit). Moving the heartbeat to memory (D4; Q1) removes both, and the storage alarm is now set only at a few moments a day (D14).
- **What fails at a free plan limit is documented only in part** (PF2, PF3; DO pricing: "may fail with an error"). Since 2026-12-23 that page also says that, once the day's rows written or read are used up, an object that is not in memory can't start until the reset; what happens to one already running, it does not say. The design can't show from the documentation that FR-15 holds. The probe observed it for the daily writes (Q6): a running object gets a catchable error and keeps running, so FR-15 holds there. For the other four limits it stays unknown (spec Q32).
- **Alarms can be lost** (PF8; Alarms, 2026-12-22): after 6 failed retries an alarm is not run again until `setAlarm` is called. The 30-day alarm is redesigned (D14); the residual case is accepted (Q7).
- **Rolled-back rows** (PF9: not documented). It matters only while the total storage is full (D15). One saved format (Q8).
- **CPU per invocation** (PF12; DO limits vs Workers limits, both 2026-12-22): 30 s or 10 ms. A worst-case bring-back is estimated at 35 to 70 ms. The probe settled it (F12): about 410 ms of CPU in one invocation succeeded, so the 10 ms limit does not apply.
- **Deletion** uses `deleteAll()` (PF11; Access storage, 2026-11-18; SQLite storage API, 2026-12-22), which also deletes the alarm at this project's compatibility date.
- **Value size** (PF6; DO limits, 2026-12-22): 8 MB per key and value. The largest value here is about 17 KB.
- **Per-object storage** (PF14; DO limits, 2026-12-22): 1 GB or 10 GB; a worst-case room is about 7.2 MB, 0.7% of the smaller figure. It does not matter.
- **The secret** (PF13; Workers secrets, 2026-12-22; Wrangler Workers commands, 2026-11-30): `wrangler deploy --secrets-file` sets it in the same deploy, and later deploys keep it (Q3).

## Needs approval
Approved by the user with this plan, 2026-12-30:

1. **Saved format 1** (new data format, P7; D1, D2): the keys and values under Storage. It is recorded in MEMORY.md with the first build that has it.
2. **Protocol change** (P7; D8): the join gains an optional `wake`; `welcome` gains `wake`, `unsaved`, `measure`; `ready` gains `first`, `saved`; new server messages `saving` and `unreadable`. Regenerated `lib/protocol.g.dart` and `server/src/protocol.ts`.
3. **The 10-second heartbeat in a timer in memory** (D4; decided, Q1).
4. **Storage alarms at each room's daily slot** between 00:05 and 01:00 UTC (D14).
5. **New files**: `server/src/saved.ts`, `server/test/saved.test.ts`, `server/test/saved-cpu.test.ts` (D16). No new file on the client.
6. **A secret, `MEASURE_SECRET`** (P11; D12; decided, Q3), in GitHub's repository secrets and Cloudflare's secret store, never in the repository. The user creates it.
7. **Workflow changes** (decided, Q3, Q5): `deploy.yml` passes the secret with `--secrets-file`, draws a room before the upload, and gains an optional input for NFR-1 (b) (D13). `measure.yml` passes the secret.
8. **Deployed acceptance from the branch**, with two deploys and one or two measurement runs, each only with the user's explicit yes for it. Each deploy refuses every open tab.
9. **The Worker's entry answers `unreadable`** when a room's object can't start, or its answer fails for any other reason (D17; decided, Q10, spec Q34).
10. **A reading of FR-12, accepted by the user**: after a day whose writes ran out, a board can be deleted up to about two hours later than FR-12's 24 hours, because the provider ran alarms that late in the probe. FR-30 does not name this case ("Server: alarm"; "What the spec may not get", 3).

Already decided before approval, not approved by it: **the probe** (Q6; how it runs, 2026-12-24), outside this repository, in a separate private GitHub repository `tandem-probe` run by GitHub Actions, on the separate account, each deploy there and its deletion only by a workflow run the user starts by hand (`probe.md`). Its results are in `provider-probe-results.md`. They point to route A, so this plan needs no second class and no migration.

## Design in short (route A)
- The room keeps working from memory exactly as today. Each finished stroke and each removal is also written to the room's own storage, in the same synchronous step in which it is applied and before it is forwarded.
- Everything the server missed while saving failed is written in one all-or-nothing write as soon as one works.
- The first join to a room that is not in memory reads everything kept for it, in one synchronous step no other join can interrupt.
- A returning tab says which reading of the room it was last in (`wake`). If that has changed, the server tells it which of its strokes are saved, and the tab applies the spec's tables.
- Pings and retries run on a timer in memory. Storage alarms are set only for each room's daily slot, just after the documented reset at 00:00 UTC. They can run late (the probe).

## Storage (D1, D2)
Each room's object already has its own SQLite-backed storage. The synchronous key-value calls (`ctx.storage.kv`) are used inside `transactionSync`: if the callback throws, the transaction is rolled back, and these calls meet the documented condition, synchronous operations (PF5; SQLite storage API, 2026-12-22). `setAlarm` returns a Promise and is not documented as part of the transaction, so it is never called inside one (D16). Every value is a JSON string.

| Key | Value | Written | FR |
|---|---|---|---|
| `visit` | `{ here: boolean, at: ms }`: someone is in the room since `at`, or the last one left at `at`. Its shape never changes in a later format, so FR-12 works for damaged and newer boards | First save; first join after a reading; last leave; when the slot alarm finds a restart nobody returned from | FR-12, FR-29, FR-30 |
| `room` | `{ format: 1, life, version }`: `life` is the room life's random number; `version` the deploy it belongs to | First save; first write after a deploy | FR-8 to FR-10, FR-29 |
| `s<identity>` | `{"l":<line length>,"r":"<erased parts>","s":<start>}`: the stroke's ready-to-send `start` with every point, embedded as JSON (not as an escaped string), its line length, and its erased parts in spec 005's compact `parts` form (`encodeRuns`, at most about 191 bytes), `""` when nothing of it is erased (user decision, 2026-12-30) | Stroke's end; partial removal. Deleted by a whole removal | FR-1 to FR-6 |
| `t<tab key>` | `{ first, answers, cut, left, restart }`: up to 1000 answers (identity, or null for refused or not saved); the last cut; `left` null while in the room, else when it left; `restart` true if it left by a restart | With the tab's finished strokes, its first applied removal, its leaving and return; when a reading finds that it left by a restart (review 3) | FR-22, FR-31 |

- **One write per change.** A stroke's end writes `s…` and its drawer's `t…` in one transaction, so the board and the record always match (FR-15, FR-22). A removal writes one row per stroke it touches, plus the tab's record the first time.
- **Points encoded once.** A stroke's points are encoded at its end, in the `json` the room keeps. Its value is put together from that `json` at each save and is not kept, so no stroke is held twice in memory. The cost: a catch-up puts together again every value it writes, 26.5 ms for the largest board in task 2's test (Node's V8 on the dev machine, not Cloudflare), without encoding the points again (D16; F12). (Corrected 2027-01-01: it said that the value is built at the stroke's end and kept in memory. Task 7 does it this way, and the user accepted it that day: "yes i accept".)
- **What is dirty.** The room keeps the set of strokes and records not yet written. `save()` always writes the whole set in one transaction. While saving works that is one change; after a failure it is everything missed, which is FR-25. A failed transaction leaves storage as it was (FR-15; PF5).
- **How much can be waiting (P10; review 9, 2026-12-30).** The room also keeps `stored`, the identities and tab keys that have a row in storage now: filled at a reading, updated after each write that works. A waiting key is written if the board, or `tabs`, still has it. If not, it is deleted if it is in `stored`, and **forgotten if it is not**. So a stroke drawn and erased while saving fails leaves nothing behind, however often that happens. The most that can wait is 500 strokes to write, 500 to delete, 210 records to write, 210 to delete, `room` and `visit`: **1,422 rows**, in one transaction (the probe committed 5,000 puts in one). The strokes in storage are never more than 500 and the records never more than 210, since those were the limits at the last save that worked.
- **Presence** (`visit`, `left`, `restart`) is a separate write with its own pending flag. If it fails, no notice shows and the timer retries it (FR-22, FR-30). A successful `save()` includes it. **While saving fails, a presence write holds `visit` only** (review 2, 2026-12-30): a record names the tab's strokes as saved, so one written alone could name a stroke whose save has not worked yet. The records' `left`, `restart` and deletions then wait for the next `save()`, which is tried at least every 60 seconds and at the last leave.
- **`visit` is never in storage without `room` (N1, 2026-12-30).** It is written on its own only **if something is kept for the room**, wherever that happens: the last leave, a join's last step, the timer, a retry. The room remembers whether something is kept: yes once a reading found it or a `save()` worked, no after a `deleteAll()` that worked. While nothing is kept there is no visit to record: the save that first keeps something writes `room` and `visit` together (FR-30), and a retry of it does too. Without this, a new board whose first save failed could be left with `visit` alone. A reading takes that as damaged ("`room` and `visit` present when anything else is", below), so the link would admit nobody for 30 days, although nothing was ever kept (FR-11).
- **What a record says is saved (review 2, 2026-12-30).** `save()` writes everything missed or nothing, so once it works every stroke end applied so far is a saved change (Definitions: saved again), also that of a stroke **drawn and erased while saving failed, which never had a row of its own**. So `saved(id)` is false only for a stroke still being drawn, and nothing has to be remembered about erased ones. An identity already lost at a restart was read back as null and stays null.
- **An unfinished or unsaved stroke** is written as null in the record: to a returning tab it was never saved (S1, S5). If the tab's last cut is of such a stroke, the cut is written as null too (user decision, 2026-12-30). A stroke that was saved and later erased still counts as saved (S3), and so does one erased before the save that caught up. If the room restarts before that save, storage has neither the stroke nor its identity, and it is S5.
- **`first`** is any whole number from 0, not only up to 2^53 − 1: a tab may join with `seen` 2^53 − 1, and `logAnswer` can then take `first` to 2^53 (settled in task 2; not one of the user's four readings).
- **Nothing kept.** No value is written before the first successful `save()`, and no alarm is set before the first one is tried (review 4), so a room that is only visited leaves no storage at all (FR-11; PF11, Access storage, 2026-11-18: "If you never write … (including setting alarms), then storage remains empty"). The first save adds `room` and `visit` in the same transaction (FR-30).
- **After a deploy** `room.version` differs from the running version: the old records are ignored at once, and the first successful write that is not `visit` alone deletes them and updates `room`, in one transaction (FR-9): a `save()`, or a presence write while saving works. While saving fails, a presence write holds `visit` only and does neither (N6, 2026-12-30). That does no harm: if the room restarts before a save works, `room` still names the old version, so the next reading ignores the old records again, and nothing of the new room life was saved. The number `life` stays, because no tab crosses a deploy (spec 005 FR-32); the room life's name is the pair (life, version).
- **Deletion** is `deleteAll()`: deleting keys one by one leaves metadata, and `deleteAll()` is the only way to remove all storage. It is atomic and, at this project's `compatibility_date` 2026-06-01, also deletes the alarm (PF11; Access storage, 2026-11-18; SQLite storage API, 2026-12-22).

**Damage and newer formats (FR-29).** At a reading every value is checked: known key, valid JSON, right fields, colors, widths, point counts and ranges as `logic.ts` accepts them (P10), the erased parts through `parseParts`, identity equal to the key, runs in canonical form, `room` and `visit` present when anything else is. Also a failure (user decision, 2026-12-30): more than 500 strokes; a stroke with no piece left, since such a stroke is not kept; a record with `restart` true and `left` null; a stroke value whose text is not laid out as `encodeStroke` writes it (`l`, `r` and `s` in that order, with no spaces before the start; the start inside is checked by its fields, not by its layout). A failure, or `format` above 1, makes the room unreadable: nobody is admitted and nothing is written. This is remembered in memory, so attempts that keep the object in memory do not read it all again, until a `deleteAll()` that works: the alarm that deletes the board then forgets it, so the next join reads an empty storage and gets an empty board (FR-29; review 5, 2026-12-30). Without that, a tab trying once a minute would keep the object in memory and be refused for ever. Limit: a stroke row that is missing altogether is not noticed. Noticing it needs a count rewritten at every change (about 10,000 more rows on an ordinary day); not proposed, since the storage is transactional.

## Protocol (P7)
| Message | Direction | Fields | Meaning | FR |
|---|---|---|---|---|
| join `?tab&conn&seen[&wake]&v` | client → server | `wake`: the number of the tab's last full connection, 0 or absent = none | Optional on purpose: a spec 005 tab joins without it and must still be answered `outdated`, not 400 (spec 005 FR-33) | FR-9, FR-31 |
| `welcome` | server → joiner | + `wake` (keyed), `unsaved`, `measure` (true only) | `wake`: random, new at each start and each reading. `unsaved`: saving fails now. `measure`: a measurement room | FR-18, FR-19, FR-26, FR-31, NFR-1 |
| `accepted`/`refused` replayed | server → joiner | as today | Only when the tab's `wake` is the current one, or it has none | FR-8 |
| `ready` | server → keyed joiner | + `first`, `saved` when the tab's `wake` is an earlier one | `saved[i]`: the identity under which the tab's start number `first + i` was saved, −1 if it was not. `first + saved.length` is the number the tab's next start will get. Both absent: no record. `stroke`, `count`: the cut, as today | FR-23, FR-31, FR-32 |
| `saving` | server → everyone in the room | `unsaved` | Saving started to fail (true) or the board is saved again (false) | FR-19 |
| `unreadable` | server → refused joiner | — | What is kept can't be read (sent by the room), or the room can't answer (sent by the Worker's entry in its place, D17); then closed. Not a participant, not a visit | FR-20, FR-21 |

`ready` is at most about 17 KB (1000 identities of 16 digits). No message is added while people draw (FR-31).

## Files and responsibilities
New files in bold. Route A; route B's differences are under "Route B".

| File | Responsibility | FR |
|---|---|---|
| `protocol/messages.schema.json`, `lib/protocol.g.dart`, `server/src/protocol.ts` | The fields and types above | P7 |
| **`server/src/saved.ts`** | Pure: encode, decode and check what is kept; order and limits of the records; daily slots and what the alarm does; first identity | FR-3 to FR-6, FR-10, FR-12, FR-13, FR-22, FR-24, FR-29, FR-30 |
| `server/src/logic.ts` | `parseJoin` with optional `wake`; `savedAnswers`; `padAnswers`; `TabLog` gains `left`, `restart` | FR-22, FR-31 |
| `server/src/index.ts` | Reading, saving, retries, presence, slot alarm, in-memory heartbeat, measurement rooms, new messages; the undo of a join that fails partway (D18); in the entry, the answer when a room can't give one (D17) | FR-1 to FR-3, FR-7 to FR-9, FR-11 to FR-13, FR-15, FR-18 to FR-20, FR-22, FR-24, FR-25, FR-29 to FR-31 |
| `worker-configuration.d.ts` | `Env.MEASURE_SECRET` (optional) | FR-18 |
| `vitest.config.ts` | A made-up `MEASURE_SECRET` for the room tests, so that they can start a measurement room; never the real one (P11) | FR-18 |
| `lib/stroke_outbox.dart` | `sent`, `starts`; `readmit` for a brought-back room and for an ended room life; `hasUnsent` | FR-7, FR-23, FR-32 to FR-34 |
| `lib/room_client.dart` | `wake`, the notice at the loss, the last full connection, both messages' state | FR-19, FR-21, FR-23, FR-26, FR-27, FR-31, FR-34 |
| `lib/board_screen.dart`, `lib/main.dart` | The two messages on screen; `wake` in the join | FR-16, FR-21, FR-28, NFR-4 |
| **`server/test/saved.test.ts`**, **`server/test/saved-cpu.test.ts`**, `server/test/logic.test.ts`, `server/test/room.test.ts`, `test/stroke_outbox_test.dart`, `test/strokes_test.dart`, `test/room_client_test.dart`, `test/board_screen_test.dart` | See Testing | — |
| `tools/check-deployed.mjs`, `tools/measure.mjs`, `tools/measure.test.mjs` | See Tools | FR-17, FR-18, NFR-1, NFR-3 |
| `.github/workflows/deploy.yml`, `.github/workflows/measure.yml` | See Tools | FR-3, FR-18, NFR-1 |
| `MEMORY.md`, `AGENTS.md` | Decision rows, current state, saved format 1 and its first build | Context (deploy procedure) |

Unchanged: `wrangler.jsonc` (the class is already SQLite-backed; route A only), `lib/stretches.dart`, `lib/throttle.dart`, `lib/colors.dart`, `lib/room_state.dart`, `test/spec004/`, `ci.yml`. The probe's code and workflows are not part of this repository: they live in the separate repository `tandem-probe` (`probe.md`); only its results file comes here.

## Pure functions
"Today" is always the parameter `nowMs`.

`server/src/saved.ts`:
- `decodeKept(entries: Iterable<[string, unknown]>): Kept | "nothing" | "unreadable"` — everything kept, checked; strokes in identity order (their stacking order). FR-1, FR-4 to FR-6, FR-10, FR-13, FR-29.
- `encodeStroke(s): string`, `encodeRecord(log, saved: (id: number) => boolean): string`, `encodeRoom(life, version): string`, `encodeVisit(here, atMs): string` — the format above. The room passes as `saved` "not still being drawn" ("Storage", review 2).
- `readVisit(value: unknown): Visit | null` — null when it can't be read. FR-29.
- `firstIdentity(kept: Kept, nowMs: number): number` — `max(highest identity kept + 1, nowMs * 1000)`. The highest identity kept is over the strokes on the board and the records' answers and cuts (user decision, 2026-12-30). FR-24.
- `atRestart(records, nowMs): records` — a record still marked in the room is marked `restart`, left at `nowMs`. FR-22.
- `toDrop(records, here: Set<string>, nowMs): string[]` — the records over the limits, longest gone first: at most 100 that left, plus at most 100 with `restart` whose 10 minutes are not over. FR-22.
- `slotMinute(objectId: string): number` — 5 to 59, from a hash of the object's ID: the room's minute after 00:00 UTC. D14.
- `nextSlot(nowMs, minute): number` — the first instant at or after `nowMs` whose UTC time of day is 00:`minute`:00. D14.
- `alarmStep(visit: Visit | null | "nothing", occupied: boolean, nowMs, minute): { do: "nothing" | "delete" | "recordLeft" | "wipe"; nextMs: number | null; onFailureMs: number | null }` — the table under "Server: alarm". FR-12, FR-29, FR-30.
- `BOARD_KEPT_MS` (30 days), `RESTART_GRACE_MS` (10 min), `RETRY_MS` (60 s), `DAY_MS`.

`server/src/logic.ts`:
- `parseJoin(search)` — as today, plus an optional `wake` (0 to 2^53 − 1) with `tab`; 0 when absent.
- `savedAnswers(log: TabLog): { first: number; saved: number[] }` — for `ready`. FR-31.
- `padAnswers(log: TabLog, seen: number): TabLog` — the log as if `logAnswer(log, null)` had been called until `first + answers.length` reaches `seen`, worked out directly: the last 1000 answers up to `seen`, the kept ones among them, and null for the rest, with `first` moved up to match. At most 1000 nulls are ever built. The same log when it already reaches `seen`. It keeps `cut`, `left` and `restart`, and does not change `log`. FR-22, FR-31; P10 (Q13, 2026-12-30).

`lib/stroke_outbox.dart`:
- `StrokeOutbox` gains `sent` (what had been sent on the last full connection and is not known applied, kept apart from `queue` until the next `ready`) and `starts` (the own strokes whose starts went out since the last full connection began, in order, with the number of the first). A refused start keeps its place in `starts`, since it has a number too. A loss leaves `starts` as it is; `readmit` empties it, and its first number becomes the `seen` that `readmit` returns.
- `lostConnection(o)` — in-flight items go to `sent`. A second loss before `ready` changes nothing in it.
- `readmit(visible, incoming, o, {required Returned returned, required bool noticeAtLoss, …})` — `Returned` is one of: stayed alive; brought back, with `first`, `saved` and the cut; brought back without a record; room life ended. The outbox it returns has `seen` as "Start numbers" says ("Client: a readmission").
- `hasUnsent(o)` — queued, held or in `sent`. FR-34.
- `unsentWhole(visible, o)` — as today, but a stroke with items in `sent` counts as one with items in `queue`. Today a loss puts in-flight items back in `queue`, the only place it looks (`lib/stroke_outbox.dart:306`). Without this change, the leave confirmation of a tab showing the updated message (`lib/room_client.dart:63`) would miss a stroke whose end was in flight at the loss. FR-34; spec 005 FR-33.
- `readmit`, for an ended room life, uses `unsentWhole` too (line 527), after dropping what FR-23 says is lost with the notice at the loss. It also looks in `sent` for the place of a stroke's first erasure (line 535), so removals keep their order (spec 005 FR-17). FR-23, FR-33.
- `takeAnswer(o, number)` — a refusal also drops the stroke's items from `sent`, as today from `queue`, so a dropped change never counts as unsent (spec 004 FR-20). FR-34. An `accepted` takes that start itself out of `sent` (N3), and nothing else, not even what went out before it (review 1; spec Q36).

## Algorithms

### Server: join
```
join(request):                                          # one synchronous step, from the reading to the answer: no await
  try:
    if nothing is loaded:
      entries = read everything kept                    # no other join can run meanwhile (FR-20)
      if the read threw, or decodeKept is "unreadable":
        send unreadable, close; not a participant; write nothing; return
      if "nothing": a new room life, identities from 0; measure = the join carries the secret (FR-18)
      else: fill strokes, records (atRestart), life; nextStroke = firstIdentity(kept, now)
      wake = a new random number; failing = false (FR-15)
    full check, as today
    remove the tab's earlier connections, as today      # each one's stroke in progress is ended, saved and forwarded;
                                                        # the tab is not marked as having left (corrected 2027-01-01)
    before = the tab's record as it is now, or none
    register; start the in-memory timer if it is not running
    welcome { …, wake, unsaved: failing, measure? }
    tab's wake is 0 or the current one: replay as today
    else: padAnswers(the tab's log, its `seen`), no replay   # at most 1000 nulls, whatever `seen` says (P10; Q13)
          the result is the tab's log from now on: its next start gets the number first + saved.length
    the board; ready { cut?, first?, saved? }
    answer = the upgrade response
  catch error: undo the join (below); throw error       # the entry answers unreadable and logs it (D17)
  # the last step (D18; Q11): nothing after it can fail
  drop the records over the limits (toDrop)             # in memory, whether or not something is kept (FR-22)
  the tab's return, if it has a record and was marked as having left: pending, whether or not something is kept (corrected 2027-01-01)
  if something is kept:
    pending: the dropped records' deletion; if this join did the reading: visit here, the records atRestart marked, and the alarm at nextSlot(now)
                                                        # D14: restart detection within 24 h; re-arms a lost alarm (FR-30, last point)
    try to write what is pending (presence, then alarm) # a failure stays pending for the timer; never a failed join
                                                        # while saving fails: `visit` and the alarm only ("Storage")
                                                        # nothing kept: neither, not even `visit` (N1)
  return answer

undo the join:                                          # same synchronous step, so nothing has come in between
  if the tab was registered: take it out of the participants, close its socket, send nothing to the others
                             its record = before (none if this join made it)
  if this join removed earlier connections of the tab: the tab has left, handled as any leaving; if nobody is in the room, "last participant removed"
                             # the removal marked no leaving, so the undo does: if the tab has a record, left = now and its key waiting;
                             # then drop the records over the limits and write presence (corrected 2027-01-01)
  else if nobody is in the room: clear the memory and stop the timer; write nothing
```
A join creates an entry in the room's memory (`tabs`) for a tab that has none, starting at its `seen`. The entry is marked "no record" until the tab has a record ("Server: a tab leaves"): its first start answered or its first removal applied. So a readmission cut short before `ready` gives the same answer the next time (Definitions: last full connection). An entry read from storage is always a record. (Corrected 2026-12-30: it said "until that tab's first new start", which left out a tab that only erases.)

**The marks of a restart are written (FR-22; review 3, 2026-12-30).** `atRestart` marks, in memory, each tab that storage says is still in the room: left now, by a restart. The join that did the reading writes those records in its last step, with the visit. Otherwise storage would go on saying "in the room", and every later reading would give such a tab a new leaving time and new 10 minutes. It would then stay ahead of tabs that left after it, and they would lose their records in its place. This holds for a tab whose leaving could not be written, too: the next reading marks it, once. If the write fails, the timer tries again; if the room empties or restarts first, the tab counts as left at the next reading, which only keeps its record longer, as FR-22 allows. A join that fails partway writes no mark (D18). After a deploy there are no old records to mark.

**How far a log is padded (Q13, user decision, 2026-12-30: "Fix all, add limit").** `seen` comes from the client and can be up to 2^53 − 1. The join never builds more than the last 1000 answers up to it (`padAnswers`), so one join can't freeze the room or use up its memory (P10). The result is the same as padding one answer at a time, so no tab gets anything different.

The join no longer waits for `setAlarm` (today it does), so a join to a room in use needs no storage to succeed, even when the daily writes are used up (Q1; FR-11, FR-18). A join to a room nobody is in does need it, and then fails: if the object is still in memory its read throws (the probe: reads fail too), and if it is not, it can't start (next section). A read that throws is not remembered as damage, so the next attempt reads again. Whether joins succeed at the daily limits on requests and on time in memory is unknown (spec Q32).

**A join that fails partway (D18; user decision, Q11; FR-20, FR-12).** No cause is known; it would take an unexpected error in the room's own code. The join doesn't wait for anything between registering the tab and its answer, so no message, timer run or other join can see the tab in between. What the undo covers:
- **The tab's place and socket.** The tab never counted for anyone: today's protocol tells the others nothing of a join, so no `hide` is sent. Whatever was sent to the tab's socket never reaches it, since the answer that would have carried the socket is not given. Its close event finds no participant and does nothing, as today.
- **A room that this join loaded.** Nobody else can be in it, so its memory is cleared, as at the last leave (D7), but without that leave's save, presence write or alarm. The next join reads storage again, with a new `wake`. A new room life or a measurement room that this join started is gone too; nobody was told of it. Records marked `restart` at the reading are marked again at the next one, so their 10 minutes start later, never sooner (FR-22).
- **A room with others in it.** It goes on as before, with its timer running. The tab's record is as it was, and no record is dropped in a join before its last step.
- **What is pending.** The visit, the return and the alarm become pending only in the last step, so a failed join leaves none of them for the timer or for another tab's save to write. What was pending for others before stays pending.
- **An earlier connection of the same tab** is removed before the tab is registered, because the board the tab receives must have that connection's stroke ended (spec 004 FR-22), and saved before it is sent (D3, D9). That can't be undone. If the join then fails, the tab has left: its stroke stays ended and saved, its leaving is recorded, and if it was alone the ordinary last leave runs. The removal itself doesn't mark the tab as having left, so the undo has to record the leaving (corrected 2027-01-01; "Server: a tab leaves"). This records the end of the earlier stay, which was a real one, not a visit by the failed attempt. The server would have done the same within 30 seconds of the drop (spec 001 FR-25) if the tab had not come back by then. If the tab was alone while saving fails, the last leave's `save()` fails too and what was not saved is lost (FR-15). It is still a change to what is kept, during an attempt that otherwise changes nothing: accepted by the user (Q12), and one of FR-20's two exceptions (spec Q35).

**Recording the visit last** changes nothing else. If that write fails, the tab is admitted all the same, no notice shows, and the timer tries again within 60 seconds (FR-22, FR-30). A lost alarm is set again whenever a tab is admitted by a join that read the room, as FR-30's last point asks (D14); a join that fails leaves that to the next one. The write is a presence write, not a save, so it neither sends nor delays `saving`; a stroke ended by removing an earlier connection is saved before `welcome` is built, so `unsaved` is already right (D9). `setAlarm` is not awaited: if it fails after the answer, the alarm is pending again.

**A new connection to a room in use at the daily write limit was not observed.** That it gets in (spec, Edge cases) is expected from the design, since such a join needs no storage, and the documentation speaks only of objects that need to start (`provider-probe-results.md`, X-1). In the probe, the sockets tried at the limit had all been opened before it was reached, and the results report no new one to a running object. The nearest evidence is that running objects went on answering on the sockets they had. The brief also has some of the puts at the limit sent over HTTP, as new requests to a running object, but the results don't report those apart. If such a join failed after all, the entry would answer `unreadable` (next section): the tab would show the can't-load message and keep trying.

### Server: entry, when the room can't answer (D17; Q10, spec Q34)
```
entry(request):                                         # after today's checks: path, room ID, upgrade, join, version
  try: return the room's answer
  catch: accept a WebSocket here, send unreadable, close; log the error
```
Once the day's writes are used up, a room that is not in memory can't start (the probe, start checks), so its own code never runs and it can't send `unreadable`. The call to it fails in the entry with an error the entry can catch, also observed. The entry already answers `outdated` in this way. The tab then does what it does for any `unreadable`: it shows the can't-load message and keeps trying (FR-20, FR-21).

The same answer covers any other failure of the call, with or without participants in the room (spec Q34): the message then shows until the tab's next attempt. The entry writes nothing. So when the room can't start, nothing kept for it changes and the attempt is not a visit (FR-12). When the room's own code fails partway through the join, the room first takes the tab out again and records no visit (D18, "Server: join"). One case is left: the call fails after the room has answered, so the room has admitted the tab and recorded its visit, and can't know that the answer never arrived. Whether that can happen is not in the provider facts. The tab is told `unreadable`, and the room keeps a connection nobody uses until its close arrives, the timer drops it (within 30 seconds) or the tab's next attempt removes it. Until then it holds one of the room's 10 places. Accepted by the user (Q12), and the other of FR-20's two exceptions (spec Q35). A tab running another version is still refused for its version, since that check comes first.

### Server: save
```
save():                                                 # after a stroke's end, once per erase message, at a retry, at the last leave
  if measure, or nothing is waiting and saving is not failing: return
  if nothing is kept yet: setAlarm(nextSlot(now)), not awaited       # before the transaction, never in it (D14, D16)
                                                                     # if it fails: the alarm is pending
  try: transactionSync(write or delete what is dirty, "Storage"; pending presence and housekeeping;
                       nothing kept yet: `room` + `visit`; else, while failing: `visit` in any case)
       clear what was written; update `stored`
       if failing: failing = false; send saving { unsaved: false } to everyone
  catch: if not failing: failing = true; send saving { unsaved: true } to everyone
```
**The first save and its alarm (FR-12, FR-30; review 4, 2026-12-30).** The alarm used to wait for the next timer run. In those 10 seconds a restart that nobody returned from, or a last leave that could not be written, left a board with no alarm, so it was never deleted although no write had failed. Now the alarm is asked for just before the first save, in the same uninterrupted step. The order matters because the provider doesn't say whether the two reach storage together (PF5). If the room stops in between, or the save fails, what is left is an alarm for a room with nothing kept, which its own run removes ("Server: alarm", first row). The other order could leave a board without an alarm. FR-11 is met: this is a finished stroke or a removal, not a visit, and an alarm is not among what is "kept for a room" (Definitions).

**A retry always writes something** (found with review 2 and 9, 2026-12-30). A stroke drawn by a tab without a key and erased while saving fails leaves nothing waiting. A retry with nothing to write would "work" without touching storage, and the notice would go while saves still fail (FR-19, FR-25; Definitions: saved again). So every try while saving fails writes `visit` too. If nothing is kept yet, it writes `room` with it, as any first save does (N1); if that works, the room has something kept and no strokes, as when every stroke was erased (FR-11).

Order for each change: apply in memory, `save()`, then forward `end` or `erase`. Starts and points never call it (FR-25). `save()` is one uninterrupted step, so no change can be applied while it runs: a stroke end or a removal comes before it, and is included, or after it, and has its own save (spec Q33). The provider pauses outgoing network messages until earlier writes are confirmed flushed (PF7; SQLite storage API, 2026-12-22). WebSocket sends are not named there, only "outgoing network messages" in general (PF7; Rules of DOs, 2026-11-28, names responses and fetch requests). The probe observed it (F7): a message after a write arrives about 8 ms later than one without a write, or than one after a write it does not wait for.

**What this order guarantees (D9; Q2, spec Q30).** The server sends `saving` before any later message on every connection. A tab learns that a change was applied only from a later message. So **a tab without the notice that knows a change was applied knows it was saved.** One case needs a rule of its own: an answer replayed in a readmission cut short, which can come after a failed save the tab had not been told about at its first loss ("Client: a readmission"; spec Q36). The client logic relies on this, and the tests check it instead of staging the states it rules out (Testing). It needs the output gate to hold WebSocket sends, which the probe observed (F7). What happens to a held message when its write then fails was not observed; the documentation says that it is discarded (PF7).

### Server: timer in memory, every 10 s while anyone is in the room (D4; Q1)
```
tick(now): remove silent participants, ping the others, as alarm() does today
           drop the records over the limits (toDrop): the 10 minutes after a restart may have ended (FR-22)
           if failing and the last try was 50 s ago or more: save()
           if presence, a dropped record or the alarm is still pending, at most once every 50 s: write it
                                                        # while failing: `visit` and the alarm only ("Storage")
                                                        # nothing kept: nothing here, only save() (N1)
```

### Server: a tab leaves (FR-22; correction of 2026-12-30)
```
when a connection is removed and no other connection of its tab is in the room:
  the tab has a record: left = now, in memory at once; its write is pending, whether or not something is kept;
                        not when its own new join removes the connection: then nothing is marked (both corrected 2027-01-01)
  it has none:          its entry in `tabs` is deleted; nothing is written for it
                                                        # while saving fails, a record's write waits for save() ("Storage");
                                                        # so it does while nothing is kept: only save() can write then (N1)
  then drop the records over the limits (toDrop)        # not when a join removes it: that join's last step does
```
**Two corrections of 2027-01-01**, from task 10's first sitting; the user accepted both that day ("i accept, start the secong sitting"). No reason of the user's is recorded.
1. **A tab whose own new join removes its earlier connection isn't marked as having left**, since the same step readmits it. So storage never says that it left. If that join then fails partway, its undo must record the leaving: set `left`, add the record's key to what is waiting, then drop the records over the limits and write presence ("Server: join", undo; task 11).
2. **A record's leaving or return is marked as waiting also when nothing is kept for the room.** Only `save()` can write then, so N1 holds, and the record goes in with the first save. This plan said that its write is pending only if something is kept.

**A tab has a record** when it has had at least one start answered, accepted or refused, or one removal applied, in this room life, or when its record was read from storage (FR-22, first point). A discarded start, or an erase message of which nothing was applied, gives none. The content of the entry doesn't tell (a tab that only erased has no answers, like one that only watched), so the room keeps a mark in memory. The mark is in neither `TabLog` nor the saved format.

Without the deletion, entries of tabs that only watched would either count toward the 100 and push out real records, or, if `toDrop` skipped them, pile up without limit in a room in use, one for each new tab key (P10). With it, `tabs` holds at most one entry per participant and the 200 records of tabs that are gone: 210 (FR-22). The cases:
- **A watcher with another live connection** (a late join of the same tab, spec 004 FR-22): it hasn't left, so its entry stays until its last connection is removed.
- **A watcher that returns** gets a new entry at its `seen`. Nothing is lost: it had no answer to replay and no cut. With the current `wake` it is told what it is told today; with an earlier one, "no record", as before it left.
- **A watcher whose join removes its own earlier connection**: the entry goes and the same join makes a new one. If that join fails partway, none is left (D18: "none if this join made it").
- **A tab with only a refused start** has a record, so it counts toward the 100, and the refusal is replayed when it returns (spec 004 FR-16). Its record is written with its leaving. If a restart comes first, nothing changes for the tab: a refused start counts as not saved with a record or without one (FR-23: S1, S5).
- **A tab whose record was dropped**, and which returns and leaves again without drawing or erasing, goes as a watcher does.

Today's rule (`MAX_DEPARTED_TABS`, applied when a join makes a new log, oldest created first) bounds these entries until task 10 replaces it with `toDrop`; both changes are therefore in that task.

### Server: last participant removed
Finish and save the stroke in progress (or, while failing, one last full `save()`); then, **if something is kept**, write presence (`visit` left at now, the tab's `left`) and, if that worked, set the alarm to `nextSlot(now + 30 days)`; clear the memory. If nothing is kept, because nothing was drawn or the first save never worked, nothing is written and no alarm is set here (N1); one asked for before a first save that failed removes its own trace when it runs. If something is kept and the last `save()` fails, `visit` is still tried on its own; the records are not ("Storage"). If the presence write fails, the alarm already set (at most 24 h away, asked for at the first save or at the reading) finds the leave unrecorded and records it (FR-30). If that alarm is itself still pending, because an earlier `setAlarm` failed, it is tried once more here, at `nextSlot(now)`, before the memory is cleared. If that fails too, the board has no alarm until a tab is next admitted: a case the user accepted on 2027-01-01 ("What the spec may not get", 4). Clearing memory always means that every later join really reads storage (FR-1, NFR-1).

### Server: alarm, only at the room's daily slot (D14)
The handler acts first, catching every error of the action; then it sets the one next alarm. Only a failing `setAlarm` makes the handler throw, so that the provider retries it (PF8; Alarms, 2026-12-22: up to 6 retries, with exponential backoff from 2 s).

| Found | Does | Next alarm (one `setAlarm`, after acting) |
|---|---|---|
| Nothing kept (also what an earlier build's alarm left behind) | `deleteAll()`, which removes the leftover storage of that alarm (PF11) | None |
| Someone in the room (it is in memory) | Nothing | Next slot (+24 h) |
| `visit.here`, nobody in the room (a restart nobody returned from, or a leave that could not be written) | Writes `here: false, at: now` | `now + 30 days`: the same time of day, so again just after the reset. If the write fails: next slot (FR-30) |
| Left less than 30 days ago | Nothing | `nextSlot(at + 30 days)` |
| Left 30 days ago or more | `deleteAll()`, damaged board or not (atomic; also deletes the alarm, PF11) | None. If it fails: next slot (FR-30) |
| `visit` can't be read | Nothing is deleted (FR-29) | Next slot |

- **Three points settled in task 2** (`alarmStep`; not among the user's four readings). "Next slot" is strictly after now, so an alarm that runs exactly at its slot doesn't set the same one again. The rows are tried from the top, so "nothing kept" applies also with someone in the room: `deleteAll()` then removes no board, and the first save sets an alarm. If that `deleteAll()` fails, no alarm is set to try again: there is no board to delete, only the trace.
- **A `deleteAll()` that works also clears what the room remembers of its storage** (review 5, 2026-12-30): the damage, if any, and `stored`. If someone is in the room (first row only), nothing else in memory changes. If it fails, the damage is still remembered.
- **FR-12's 24 hours.** A recorded leave at `L`: deletion at the first slot after `L + 30 days`, less than 24 h after it. A restart at `r` nobody returned from: the alarm already set is at the first slot after `r` (asked for just before the first save, at the reading, or by the previous slot run while in use), so it is found at `S ≤ r + 24 h`; the deletion is at `S + 30 days`, between 0 and 24 h after `r + 30 days`. Never sooner.
- Deleting is one synchronous step against joins, and `deleteAll()` is atomic (PF11), so a join comes wholly before it (the visit counts) or wholly after it (an empty board) (FR-30).
- **Re-arming.** A failed `setAlarm` while the room is in memory is retried by the timer. Every join that reads the room and is admitted sets the alarm again, as its last step (FR-30, last point; D18). So at a slot an alarm is lost only if `setAlarm` fails there and through all 6 of the provider's retries; the board is then kept until a tab is next admitted, never deleted sooner. **Accepted by the user (Q7; spec Q29, FR-30's last point).** The other way to be left without one, at a room's first save or last leave, is "What the spec may not get", 4, accepted on 2026-12-30 (first save) and 2027-01-01 (last leave).
- **Alarms can run late** (the probe). At the daily write limit, alarms of objects not in memory did not run while the limit was in force. They ran once it lifted, 53 to 109 minutes after they were due, and none was lost. The limit itself lifted between 00:01 and 00:45 UTC, not at 00:00, so a slot can fall while it is still in force. Nothing here depends on an alarm being on time: each run works from the time it runs at, so it never deletes sooner. After such a day a deletion can be late by as much as the alarm was: up to about two hours past FR-12's 24 hours, going by the probe, whose figures are observations and not a limit. That FR-12 allows this is **this plan's reading, not the spec's words**: FR-12 says within 24 hours, except as FR-30 says when writes fail, and FR-30 speaks of a deletion that fails, not of an alarm that runs late. The user accepted it with this plan's approval (2026-12-30; "What the spec may not get", 3).
- **`setAlarm` at the limit** answered without an error; whether the alarm was stored is being checked (Open questions). If it was not, a room in use at its slot could lose its next alarm without knowing. The next recorded leave sets it again, so only a restart that nobody returns from is left: FR-30's accepted case.
- Whether alarms run, and `setAlarm` and `deleteAll()` work, at the other four limits is unknown (spec Q32); the daily ones are reset at about the slot's time, the total storage is not.

### Client: a readmission
```
at a loss on a full connection:   noticeAtLoss = the notice shows now; in-flight items → sent
at a replayed answer:             it counts for its own start only (spec Q36). accepted: that start leaves `sent`, nothing else does
                                  refused: every item of that stroke leaves `sent` and `queue`
at a loss before `ready`:         neither changes; life and wake stay those of the last full connection
at welcome:                       the notice shows exactly if `unsaved`
at ready:                         returned = same life and same wake → stayed alive: sent goes back in front of queue; readmit as today
                                  same life, other wake → brought back; other life → room life ended
                                  seen = first + saved.length if brought back with `first`; else as it is
                                  then life and wake become this connection's; no start awaits an answer; starts begins again at seen
```
**Start numbers** (FR-22, FR-23, FR-31; P3; correction of 2026-12-30). The server numbers a tab's starts in the order it answers them. `seen` is the number of the next answer the tab expects, so the i-th start still awaiting one (from 0) has the number `seen + i`.

*Which starts were saved*, brought back with a record, for a start numbered `n`:

| `n` | Outcome |
|---|---|
| Below `first` | Counts as saved (FR-22, second point). Only for a start already answered: an unanswered one can't be that old, since a tab sends at most 10 starts a second (each has its end, 50 ms apart) and a connection that brings no answers is lost within about a minute, long before 1000 |
| `first` to `first + saved.length − 1` | Saved under the identity `saved[n − first]`; not saved if that is −1 |
| `first + saved.length` or above | **Not saved**: the server never answered it, or a restart lost the answer |

A stroke not saved is S1 or S5. If it is sent again, it goes out after `ready` as a new start, with a new number from the new `seen` up and a new identity (FR-24).

*When `seen` moves.* With an earlier `wake`, `ready` stands in for the replay, so it must move `seen` as the replayed answers would have:
- **Brought back with a record** (`first` present): at `ready`, in the step that applies `readmit`'s result, `seen` becomes `first + saved.length`. If the record was ahead of the tab, `seen` goes up. If it was behind, the server has already filled it up to the tab's `seen`, so the sum equals `seen` and nothing moves. It never goes down.
- **Brought back with no record** (`first` null): `seen` stays. The server's new entry starts at the `seen` of the join, so the next start has the same number on both sides.
- **Room life ended**: `seen` stays, for the same reason.
- **Stayed alive**: as today, each replayed answer moves it by one, before `ready`.
- **A readmission cut short before `ready`**: `first` and `saved` never arrived, so `seen`, `starts` and what awaits an answer don't change, and the next join sends the same `seen` and `wake` and gets the same answer (Definitions: last full connection). Only answers replayed with the current `wake` count, as today.

Without this, the tab would join after its next short loss with the old `seen`. The server would replay answers the tab already had from `saved`, and `takeAnswer` would give them to newer strokes.

**Brought back** (FR-23). For each own stroke not known applied: `saved` gives its identity or none. With no record, a numbered stroke counts as saved if it is on the room's board, with the points it has there.

| Row | Condition | What `readmit` does |
|---|---|---|
| S1, S5 without notice | Not saved | Number cleared, sent whole by the path spec 004 FR-17 uses today; what the board shows erased becomes a held removal; nothing left → never sent (FR-33) |
| S5 with notice | Its end is in `sent`, not saved | Stroke, items and removals dropped (FR-34) |
| S2, S4 without notice | Saved, and it is the cut | Today's cut path: the rest becomes a second stroke, each part keeping what was erased of it |
| S4 with notice | As above, its end in `sent` | The rest is dropped; the first part keeps only what R2 says |
| S3 | Saved, not the cut | Shown from the room's board; held removals get its identity |
| Known applied | Numbered, **finished on the tab's board**, and with no item in `sent` or `queue` | Shown exactly as the room's board has it: on it, or erased (Q27), or lost with the notice |

A stroke still being drawn is never "known applied", even if its start was accepted and none of its points is in `sent` or `queue`: its end is not sent, so it is S1 (sent whole, and the drawing goes on) or S2 (review 8, 2026-12-30).

| Row | What `readmit` does |
|---|---|
| R1 | Dropped: its stroke is not on the room's board |
| R2 | Queued and held removals: sent, reduced by what the room's board already shows erased |
| R3 | In `sent`, all of it erased on the room's board: dropped |
| R4 without notice | In `sent`: joined with the later one, reduced as R2 |
| R4 with notice | In `sent`: dropped. A later queued one goes alone; it becomes a whole removal if the participant's own later erasing left nothing of the stroke on their board, or was made with the Stroke eraser, not if someone else's removal did (spec FR-32; wording corrected 2026-12-31, the code of task 4 already follows it) |

**Room life ended**: as "brought back" with nothing saved, every removal dropped, and strokes known applied gone.

**An answer in a readmission cut short** (review 1, 2026-12-30; spec Q36, approved the same day). Tab T sends the end of stroke A and then the start of B on C1, and both are applied. T loses C1. On C2, with the same `wake`, it gets `welcome` and the replayed `accepted` for B, and loses C2 before `ready`. The server handles a connection's messages in order, so B's answer implies that A's end was applied. It does not say whether A was saved: C2's `welcome` may even have said `unsaved`. The rule: **the answer counts for B's start and for nothing else.** B gets its identity and its start leaves `sent`, or B is dropped if it was refused, and `seen` moves. A stays in `sent` and does not count as known applied. So a cut-short readmission changes no outcome, as Definitions (last full connection) and the criterion on a second loss ask, and D9's guarantee holds again: what a tab knows was applied is what it knew at the first loss.

What becomes of A's end, for every way the story can go on. "Same" in the last column means that taking A as known applied would give the same result:

| What follows C2 | Row | No notice at the first loss | Notice at the first loss | If A counted as known |
|---|---|---|---|---|
| `ready`, room stayed alive | — | Shown as the board has it; not sent again | The same | Same |
| Brought back, with a record, A saved (also if erased since) | S3 | Not sent again | Not sent again | Same |
| Brought back, with a record, A not saved | S5 | Sent again whole | Lost | Same, if S5 is then applied "even if it knew" |
| Brought back, no record, A on the board | S3 | Not sent again | Not sent again | Same |
| Brought back, no record because none of T's changes was saved, A missing | S5 | Sent again whole | Lost | T can't tell this from the next row |
| Brought back, record dropped, A missing (erased, or its save failed) | S5 | **Sent again**: an erased A shows again, FR-22's exception (Q15, Q24) | Lost | Assumed erased (Q27) |
| Room life ended, nothing was ever saved | S5 | Sent again whole | Lost | T can't tell this from the next row |
| Room life ended by the 30-day deletion | S5 | **Sent into the new board** | Lost | Gone with the board |
| T is refused after a deploy | — | Nothing is sent (FR-14); the browser asks | The same | Would not ask |
| T still shows Reconnecting | — | **The browser asks** (FR-34) | The same | Would not ask |

What becomes of a removal R that T had sent before B's start. What T knows plays no part in FR-32, so nothing here depends on what B's answer counts for:

| What follows C2 | Row | No notice at the first loss | Notice at the first loss |
|---|---|---|---|
| `ready`, room stayed alive | — | Reduced to nothing by the room's board, which already shows it | The same |
| Brought back, all of it shown erased | R3 | Dropped | Dropped |
| Brought back, not shown erased, its stroke on the board | R4 | Sent again, joined with a later one | Lost |
| Its stroke not on the board, or the room life ended | R1 | Dropped | Dropped |

- **B itself**, and what T sent after its start: B's end is not proven by its own answer, so B follows the ordinary rows: S1 or S2 if its end was not sent, S3 to S5 if it was. With no record, B's identity from C2 finds it on the board, so it is not sent twice.
- **B's own start leaves `sent`** (N3, 2026-12-30), and no other item does. If it stayed, `hasUnsent` would make the browser ask because of a change the tab knows was applied (FR-34): with a press still held whose start alone was sent, that would be the only reason to ask. What it changes elsewhere:
  - *S1 to S5:* no row changes. Each goes by B's end, by whether B is still being drawn, and by the brought-back board or `saved`, never by B's start. S1 and S5 build the whole stroke again from the tab's board, its start included, and drop what was left of its items in `sent` and `queue`, so the start is neither missing nor sent twice.
  - *Numbers:* none changes. B leaves the starts awaiting an answer and `seen` moves by one, as at any answer; `starts` keeps B in its place.
  - *What goes back in front of `queue` at `ready`, stayed alive:* B's points and end if they were sent, without its start. No gap: B is numbered, so today's rules for a numbered stroke hold. They drop the items the server applied; if it cut B, they make a new start at the last applied point, before the first item left. If only the start was sent and the press is still held, nothing goes back, and the drawing goes on as the second part from that point.
- **A readmission cut short in a room that was brought back, or into a new room life**, replays no answer, so there is nothing to decide.
- **A refused start** learnt on C2 drops its stroke for good, as Definitions say (spec 004 FR-16).
- **Today's code** (spec 004) leaves everything where it is at a replayed `accepted`, B's own start included, since a loss puts it back in `queue` and `takeAnswer` then only looks in `inFlight`. For A that is this rule. For B's start it differs: today the browser asks because of it until `ready`. By reading, no existing test looks at `queue` or `hasUnsent` between a replayed `accepted` and `ready`, so none changes for this.
- **Rejected** (in full in Q14): taking A as known, which needs the server to tell T whether something was kept and whether its record was dropped or never existed; and taking A as known only when C2 said that saving works. Also the reviewer's fourth option, that replayed answers take effect only at `ready`, kept aside in the tab or carried by the server in `ready` itself. A's outcomes would be the same and it is more work. T would not know B's identity after C2, so with its record dropped it could not find B on the board, and B could show twice. And a refusal T was told of would be undone, against Definitions.

**FR-31's reasons, told by what the tab already knows (D9; Q2).** A stroke known applied without the notice was saved, so: if the tab's record is missing, it was dropped; if the room life has ended, everything was deleted. In both cases the stroke is not sent again. For every other stroke the outcome is the same whatever the reason. So the server sends neither a "dropped" nor a "something is kept" flag, and the tab needs no calendar clock.

## Interface
- Two more boxes styled as the stroke-limit notice (`_noticeBox`), stacked below it from the top left, 8 px apart, only those that apply: "This board isn't being saved right now. New changes may be lost." and "This board can't be loaded right now. Tandem will keep trying." (FR-16, FR-28).
- Pointer: over any of them is not over the board for drawing, and is for erasing, as for the stroke-limit notice today (FR-28).
- Each is announced once when it appears, not when it stays or goes (NFR-4). The can't-load message stays through the next attempt and goes when that attempt ends any other way (FR-21). Both use the existing notice colors (contrast already tested).
- The state is a third notifier on `RoomClient`, `({bool unsaved, bool cantLoad})`.

## The probe and the routes (FR-15; Q6, spec Q28 and Q32)
**What the probe showed** (2026-12-26 to 2026-12-29, `provider-probe-results.md`). These are dated observations of undocumented behaviour. They can change without notice, and say nothing about the other four limits.

| Observed | What follows here |
|---|---|
| At the daily write limit, a write in `transactionSync` throws an error the code catches; storage is unchanged; the object and its WebSockets keep running (A1) | Behaviour (i): FR-15 holds. **Route A** |
| `get`, `list` and `deleteAll` throw in the same way; `getAlarm` and `setAlarm` answer; nothing resets the object (A2) | A failed read is answered with `unreadable` (FR-20); a failed deletion is tried at the next slot (FR-30) |
| An object that is not in memory can't start, new or not | A room nobody is in can't be opened, and a room that restarts can't come back, until the limit lifts: D17, Q10 (spec Q34) |
| The limit took hold after about 22.7 million rows, not 100,000, and lifted between 00:01 and 00:45 UTC | Nothing here relies on either moment. The notice can stay past 00:00 UTC; the retries go on until one works (FR-25) |
| Alarms due at the limit ran 53 to 109 minutes late, none lost | D14 stands |
| Messages wait for the write before them (A3); the timer fires for 35 minutes (A5); 5,000 puts fit in one transaction (A7) | D9, D4 and D5 stand |
| About 410 ms of CPU in one invocation succeeds (A4) | A worst-case board can be brought back |
| 1.0 row per put, overwrite and delete; `deleteAll()` writes 0 rows and reads one per key (A6) | The estimates below |
| Idle objects are not counted as time in memory | A waiting tab costs no time in memory |
| An object seems to have stayed in memory for about 1 h 40 min with a connection that broke without a close | The timer has to drop silent participants, as it does today (D4) |

Not settled: F9, whether rolled-back rows count. It decides nothing at the daily write limit (D15). Not observed: a new connection to a room in use at the limit ("Server: join").

**What is documented.**
- At any of the Free plan's limits: "If you exceed any one of the free tier limits, further operations on your Durable Objects may fail with an error." Which operations, and how they fail, is not documented (PF2, PF3; DO pricing, 2026-12-11).
- At the daily limits on rows written and rows read, since 2026-12-23: an object that is not in memory "cannot start until the limits reset", and requests that need to start one fail (DO pricing, 2026-12-23; `provider-probe-results.md`, X-1). So a room nobody is in can't be opened until the limit lifts, on route A or B. The documented reset is at 00:00 UTC; the probe saw the limit on writes lift some time after it, between 00:01 and 00:45. What happens to an object already running is not documented; the probe observed it for the daily writes.
- When one object's storage is full, writes throw a catchable `SQLITE_FULL`, and reads and deletes still work (PF2, PF3; DO limits, 2026-12-22). At 1 GB or 10 GB per object (PF14), a room here never gets there. This is not the 5 GB total, and nothing says that the total behaves the same way.
- A write that fails to flush resets the object: "the system will reset the Object, discard all outgoing messages, and respond to any clients with errors instead" (PF3, PF7; SQLite storage API, 2026-12-22, option `allowUnconfirmed`). The documentation does not tie this to quota limits.

**The four limits the probe leaves out** (NFR-2, second bullet; spec Q32). The documentation's only statement about being over the limit is the general sentence above and, for the daily reads, that an object not in memory can't start. It does not say which operations fail, whether only those of the kind whose limit is reached, whether the error reaches the code, or whether the object is reset (PF2, PF3). What follows is what else it says of each, and what is recorded as unknown:

| Limit | What else is documented | Unknown (accepted risk) |
|---|---|---|
| Daily requests, 100,000 | HTTP requests, RPC sessions, WebSocket messages and alarm runs count (PF1; DO pricing, 2026-12-11). Resets at 00:00 UTC (PF, Sources) | Whether rooms in use keep running and their messages still arrive; whether joins succeed; whether alarms run |
| Daily time in memory, 13,000 GB-s | An object with an accepted standard WebSocket is charged for as long as it is connected (PF10; DO pricing, 2026-12-11). Resets at 00:00 UTC | Whether rooms in use are stopped or their WebSockets closed; whether joins succeed; whether alarms run |
| Daily reads, 5 million rows | Key-value reads are billed as rows read (PF4; DO pricing, 2026-12-11). Resets at 00:00 UTC. An object not in memory can't start until the reset (DO pricing, 2026-12-23) | For an object that can't start: whether the failure reaches the entry as an error it can catch, so that it can answer `unreadable` (D17; spec Q34). For an object already running: whether a new join succeeds; whether a read throws an error the room can catch and answer with `unreadable` (FR-20, FR-21), or the object is reset; whether anything other than reads fails |
| Total storage, 5 GB | An account total (PF14; DO limits, 2026-12-22). `deleteAll()` removes an object's storage (PF11; Access storage, 2026-11-18); once data is removed, the object "will be cleaned up automatically by the system", with no timing given (PF11; DO pricing, 2026-12-11) | Whether a write throws a catchable error or resets the object; whether reads, `setAlarm` and `deleteAll()` still work; when freed space counts |

- **What the plan does about it.** Nothing here assumes that these limits behave as the probe shows for the daily writes. If a save or a read fails there with an error the code can catch, FR-15, FR-19 to FR-21 and FR-25 are met as designed, and the tests pin that with failures made on demand.
- **Two consequences the user accepted with change 2** (2026-12-24). (1) Full total storage might not clear by itself: the 30-day deletions are what frees space, and whether deleting works then, or frees space at once, is not documented. (2) If the provider stops a room at one of these limits instead of returning an error, the not-saved notice or the can't-load message might never show.
- These unknowns choose no route and do not hold back this plan's approval (NFR-2: "no observation is required").

**What route A does under each possible behaviour** of a write over the daily limit on writes:

| Behaviour (none documented; the probe observed (i)) | Route A |
|---|---|
| **(i), observed.** The write throws inside `transactionSync`, the code catches it, and the object keeps running with its WebSockets open | **FR-15 holds**: rolled back (PF5), the notice shows, the room goes on, retries follow |
| (ii) The write seems to succeed and its flush fails: the object is reset | **FR-15 does not hold.** Every save, and every presence write at a join, resets the room: everyone shows Reconnecting, and the `saving` message is discarded with the rest, so nobody gets the notice. Each readmission reads the board again; tabs without the notice send their change again (S5); it is applied, its save resets the room again. Saved rooms are unusable until the limit lifts. A room that was never saved also resets at its first save |
| (iii) Both: a catchable error, and a reset anyway | As (ii) |

Reads that fail with an error the code can catch are FR-20 in every case. If a failed read also reset the object (not documented either), the tab would keep retrying without the can't-load message (FR-21 not met; FR-20 still met). While the daily writes are used up, the probe saw reads throw a catchable error with no reset; at the daily limit on reads this stays unknown (spec Q32). If the room's object can't start at all, the entry answers for it (D17; Q10, spec Q34).

**Route B: a storage object per room** (not chosen: the probe saw no reset), the one design that holds under (ii) and (iii). A second Durable Object class, `RoomStore`, one per room, holds everything kept, the presence and the 30-day alarm. The room object never writes its own storage, not even an alarm, so the documented reset, which concerns writes, can never touch it or its connections. The room calls its store for each save and for the reading, and holds its own outgoing messages in order behind each pending call. When the store fails, whether it throws or is reset, its caller gets an error ("respond to any clients with errors", PF3), so **the room still learns that the save failed**: it sends `saving { unsaved: true }` first, then releases what it held. D9 then holds by construction, without F7. Durability before forwarding rests on the store's *response* being held until its write is flushed, and responses are named (PF7; Rules of DOs, 2026-11-28).
- **Requests**: one call per stroke end, per erase message, per presence write and per reading: about 10,200 more on an ordinary day. **About 50.8%, over NFR-2's 50%**, under the accepted assumptions (Q4).
- **Time in memory**: the store of a room in use gets a call every few seconds, so it stays in memory about as long as the room. If an idle object counts toward the daily in-memory limit until evicted (F16), the ordinary day goes from about 71% to about 142% of that limit, beyond the limit itself. If not, about +0%.
- **Latency**: one call between objects before each forward. Measured with NFR-3 (spec 005 NFR-1 measured 86 ms p95 against 250 ms).
- **The reading crosses a call**: up to about 7.2 MB; the size limit of such a call is not in the provider facts (F18).
- **Code**: a second class and a migration tag in `wrangler.jsonc`; saves become asynchronous, so the room queues its outgoing messages. One task more than route A.

Rejected without the probe: `allowUnconfirmed` (the reset sentence is in that option's own description; it is documented for the asynchronous calls only; and it would let others see a change before it is durable, so FR-3 and D9 would go). The local runtime is not evidence of the hosted limits. Probing on Tandem's own account (rejected by the user, Q6 (c)).

**The probe** (decided, Q6 (a); brief in `probe.md`; results in `provider-probe-results.md`): a throwaway Worker with SQLite-backed Durable Objects on a separate free account the user creates, outside this repository, each deploy there and its deletion only with the user's explicit yes. Three days (the user's decision, 2026-12-24): day 1 the calibrations and the steps under normal conditions; day 2 the writes used up in the evening, observed through 00:00 UTC; day 3 the late figures read and the results written. It settles F2/F3 (at the daily limit on writes only; spec Q32) and F7 first, then F4, F9, F10, F12, F16 and F19. Tandem's live service, account and secrets are not touched.

**How the probe was to run** (as decided on 2026-12-24; what changed is under "Deviations from the brief" in the results; details in `probe.md`, sections 3 to 5, 7 and 8; the user approved the brief on 2026-12-24). The choices below are the user's, 2026-12-24, except those under "The brief's own rules"; the reasons given are the brief's or came with the options put to the user, not the user's own words:
- **Where:** in GitHub Actions, on GitHub-hosted runners, from a new **private** repository `tandem-probe` that holds only the probe account's secrets; nothing of it runs against Cloudflare from the user's computer. Private keeps the probe Worker's address, logs and artifacts private, so no outside traffic skews the counts. It needs about $6.00 (1,000 minutes; $7.20 if one day 2 is abandoned) of the $12 of Actions use GitHub Free includes a month, which all the account's private repositories share; about $8.40 must be left before day 1 (`probe.md`, section 7, Budget). Rejected: a folder or a throwaway branch of this repository (the probe's workflows would sit next to Tandem's deploy secrets); a public repository (its logs would expose the Worker's address).
- **When:** each day is cut into blocks (day 1: two; day 2: two, 2A from 18:27 to about 20:45 UTC and 2B from 22:13 to about 00:35 UTC, the user's choice; the brief's reasoning: one block from 18:45 would leave about 10 minutes under a job's 6 hours and no room for a late start; day 3: one), each started by a scheduled workflow about 30 minutes before its first step; the job waits inside until each step's UTC time, so the one-step-per-UTC-hour windows (C1 to C6, F16) stay exact. A block that starts too late or not at all is started by the user by hand; a step that can't run in its window moves to a later date, recorded as a deviation. Rejected: one run per step, or one run per block, started by hand.
- **The burn on day 2** (using up the day's writes) gets at most one hour, with the WebSockets opened before it kept open throughout and until the ops after the limit are done, since whether open sockets survive the limit decides between routes A and B. If the hour is not enough, it stops, the puts committed are recorded, and day 2 is abandoned and moves to a later date; the night block and day 3 are then skipped. Rejected: up to 22:30 UTC with new sockets opened after the first failed write; a cap at 23:30 UTC (the 23:00 alarms could run before the writes are used up).
- **When a step, or day 2, moves:** day 2 has its own date variable, and day 3 is always the date after it; changing it never runs day 1 again. Everything that ran before day 3 is read on day 3. A step run on day 3 or later is read the day after it ran, with its own short figures run started by the user, dashboard check and zip. If day 2 can't run within 7 days of day 1, whoever runs the probe stops and asks the user. Rejected: one single reading the day after the last step (day 1's hours may no longer be visible); moved steps resting on the API alone.
- **Figures:** the runs read the probe account's rows written, rows read, requests and duration per UTC hour from Cloudflare's GraphQL analytics API, which also drives day 1's C5 decision; on day 3 the user reads the dashboard as a second source. They are weighed **hour by hour**. Where both have a figure for an hour, **both must agree**: a verdict is worked out from each; if they agree it stands, and if not it is "not settled", with both figures recorded (rejected: the API decides; the dashboard decides). Where only one has a figure, that one decides alone, and the results say so and why (rejected: "not settled", which would risk F4 and so A6; stopping the probe and starting again later; the user reading day 1 on the dashboard on day 2 when the API shows it). Where neither has one, what rests on that hour is "not settled". Under the fallback below, the API's figures are logged but give no verdict, so the dashboard decides alone (rejected: dropping the fallback's day-2 reading; every such fact "not settled" and the user deciding again before day 1; the API's partial figures, such as day totals, as a partial cross-check). If the field query shows that the API gives the figures but it shows none for an hour when it runs, the calibrations still run (C5 only if the user says so, next point) and the user reads the missing hours on the dashboard: C1's on day 1 (to say whether C5 runs: not if it is over 2 rows per put), day 1's on day 2 before 19:00 UTC. **Repeated readings:** where two readings from the same source give different figures for the same hour, the later one counts, as the fuller one since the figures arrive late, also when it is lower, and the earlier one is recorded beside it. The day-1 readings, those behind the C5 decision included, count as the earliest. If the later reading has no figure for the hour, the latest earlier one that has a figure counts (rejected: the fact "not settled", in any of these cases; the earlier reading counting; the higher figure counting; the day-1 readings used only for the C5 decision). The user downloads each run's artifact from GitHub's web page on day 3 (rejected: `gh` signed in as the user, whose sign-in reaches all the user's repositories; fuller summaries on each run's page as well). Cloudflare's documentation doesn't say that the API gives these figures by hour, so before the driver is written a workflow, `fields.yml`, asks the API which fields it has; what the API says of itself counts as its documentation (the user's decision with change 1). If it does not give them (the fallback), the user reads the dashboard as before: C1's figure on day 1's afternoon (and sets the variable that says whether C5 runs), day 1's figures per hour on day 2 before 19:00 UTC, and the rest on day 3. Rejected: the dashboard only (the user present on day 1's afternoon); the API only.
- **C5 with no answer in time:** if the API shows no figure for C1's hour (or under the fallback) and the user has not said by 17:20 UTC on day 1 to run it, C5 is **skipped**, and F19's 5,000-put transaction with it. Day 1 then stays under the daily limit up to about 3.5 rows per put, and neither part affects the choice between routes A and B: C5 settles F9, which only refines the figures here, and A7 needs only F19's 1,000. The user may run C5 later by hand as a moved step; otherwise F9 is "not settled". F19's verdict rests on the 1,000 and 2,000 transactions. Rejected: running C5 anyway (safe only up to about 2.4 rows per put, with the real number not known without C1's figure).
- **The user's yes:** two kinds of token on the probe account. A deploy token, used only by the `deploy` and `delete` workflows, which run only when the user starts them by hand: that start is the action's yes, and a yes does not carry over. It is in GitHub only while needed: the user adds a new one as a repository secret just before each deploy, redeploy or delete, with the scheduled workflows disabled, and afterwards removes it and revokes it in Cloudflare. A read-only token, ending two weeks after day 1, for every other run, so a scheduled run can't deploy or delete. Every workflow checks, before any other use of its token, that it reaches only the probe account. Pushing the probe's code to `tandem-probe` needs the user's yes for each commit and push. Rejected: one token for everything; the deploy token in a GitHub environment (with or without a required-approval rule), or else as a permanent repository secret; a paid GitHub plan with a branch restriction (breaks $0 a month, P12).
- **The brief's own rules** (the planner's; approved by the user with the brief, 2026-12-24):
  - C5: "over 2 rows per put" is read as over 12,600 rows in C1's hour (12,000 plus 5% for metadata). C1's figure counts for this only if C1 ran in full and it is at least 6,000 rows, one per put; otherwise it is "no figure".
  - Every workflow that uses a Cloudflare token also stops if the account holds any Worker other than the probe's.
  - The sockets opened before the burn carry an `echo` every 10 s, so that an idle eviction (PF10) can't pass for a reset at the limit. One that closes before the writes run out is no evidence about the limit, and is opened again at once.
  - The limit counts as reached when single writes keep failing on two objects, whatever the errors, or when new objects can't start although running ones still write (then A1 is not observed, and it goes back to the user). It is checked again right after the operations; if that check fails, day 2 is abandoned. Every object the operations need is running, with an open WebSocket, before the burn. Each of the nine operations has its own object and ends in one verdict: works, catchable error, reset or dropped WebSocket, or "not settled" (no answer in 30 s included). They run twice, the second round straight after the first, with two spare objects; if the rounds give different verdicts, it is "not settled".
  - Whether an object that is not in memory can start at the limit is recorded apart and chooses no route, since both routes need it.
  - The dashboard's hourly view and its time zone are not documented; the user checks them after the deploy. If neither source has hourly figures, F4, F9 and F16 can't be settled, and the user is told before day 1 if it is known by then.
  - A moved or repeated C3, C4 or C6 writes its keys again first. Moved steps go in one run a date, C5 on a date of its own, so that each run has new objects and stays within the daily writes; a retry waits for a later date.
- The results file is still the only file the probe adds to this repository, written locally from the runs' downloaded artifacts; no workflow writes to any repository.

**Where the results lead: route A** (the same rules as `probe.md`, "What the results decide"; exactly one applies):
- **Route A, this plan as written**, when no operation tried at the limit is "not settled" and all of these are observed: (A1) at the daily rows-written limit a write in `transactionSync` throws an error the code catches, storage is unchanged, and the object keeps running with its standard WebSockets open; (A2) `getAlarm`, reads, `setAlarm` and `deleteAll()` at that limit either work or throw catchably, never resetting the object; (A3) outgoing WebSocket messages are observed to be held until the write before them is durable (F7); (A4) a reading of about 40 ms of CPU succeeds in one invocation (F12); (A5) the in-memory timer fires every 10 s for 30 minutes with a standard WebSocket open (F10); (A6) at most 2.4 rows written per put (F4); (A7) one `transactionSync` of 1,000 puts succeeds (F19). F9 and F16 then only change figures, which the plan updates. The observation is recorded as a dated, undocumented fact about the daily limit on writes: it may change without notice, and it says nothing about the other four limits (spec Q32).
- **Route B**, when A1 or A2 fails by a reset (behaviour (ii) or (iii)), idle objects are not billed for time in memory (F16), and A4 and A5 hold, whatever else fails or is not settled (reported with it): an observed reset rules out route A by itself. Route B still needs two decisions from the user before approval: NFR-2's 50% for requests (about 50.8%: a spec change, or fewer requests) and splitting the spec (11 tasks, as the list stood when these rules were approved).
- **Back to the user**, with the observations, in every other case. With a reset in A1 or A2: idle objects billed (no design here meets FR-15 within NFR-2), or F16, A4 or A5 failing or not settled. Without one: any of A1 to A7 failing or not settled, or any operation tried at the limit "not settled". What a failure means: A3 contradicted, spec Q30's proof fails (route B is then the option to put); A4, 10 ms: a worst-case board can't be brought back (ways out: reading in slices over several invocations, or cheaper checks, which weakens FR-29); A5, spec Q31 rests on it; A6, rows written over 50% on the ordinary day; A7, whether the catch-up can stay all-or-nothing some other way (FR-15, FR-25).

## Decisions
| # | Decision | Why | Rejected |
|---|---|---|---|
| D1 | Key-value calls of the room's own SQLite storage, one row per stroke and one per tab | Fewest rows per change, no schema, synchronous; every value far under the 8 MB limit (PF6; DO limits, 2026-12-22) | SQL tables: every index update counts as an extra row (PF4; SQLite storage API, 2026-12-22), and nothing needs queries. One value for the whole board: up to about 7 MB rewritten per change, close to the 8 MB limit, and its encoding at every change costs CPU (F12). One log row per change: grows for ever and is slower to read back |
| D2 | `visit` separate from `room`, with a shape that never changes | FR-12 must work for damaged and newer boards | One header row: damage to it would stop the deletion |
| D3 | Apply, save, then forward; all in one synchronous step | A stroke others saw finished is on the saved board; the guarantee behind D9 | Forward first: a restart could take back what others had seen, and tabs could know a change applied before knowing its save failed. Saving a little later in batches: breaks FR-3 right after a change |
| D4 | Heartbeat and retries on a timer in memory (user decision, Q1; spec Q31) | The 10-second alarm costs one row written and one request at each run (PF1; DO pricing, 2026-12-11): 7,200 of each on an ordinary day. A join today waits for `setAlarm`; if that fails at a limit (not documented, PF2), joins fail. With the timer, a room in use needs no storage to keep going. Relies on timers firing while standard WebSockets are open (F10): the probe showed it, and a new deployed check does too | Keep the 10-second alarm (Q1 (b), rejected by the user) |
| D5 | After a failure, everything missed in one transaction, at most 1,422 rows (review 9). While saving fails, records are written only there (review 2) | FR-15: what was missed is on the brought-back board only once all of it is saved. A record written alone could call a stroke saved that is not | One change at a time: leaves part of it saved. Remembering which erased strokes were never written: grows without limit (P10), and is not needed |
| D6 | Identities after a reading start at the time in ms × 1000, or just above the highest identity kept, the records' included, if that is higher (user decision on the records, 2026-12-30) | FR-24 with no writes, also while saving fails. 16 digits, below 2^53; it would need 1000 starts per ms to be overtaken | Reserving blocks of identities in storage: writes that can fail. A saved counter: +1 row per stroke start |
| D7 | Memory cleared at the last leave | Every bring-back takes one path, tested by every test; evidence for NFR-1 | Keeping the board in memory for a quick return: two paths, and no evidence |
| D8 | The tab sends `wake`; the server answers in `ready` | One extra message field, only at readmissions. The tab knows its last full connection, the server does not | The server deciding from its own memory: wrong after a readmission cut short. Replaying `refused` for unsaved strokes: the tab would drop them |
| D9 | The reasons in FR-31 are derived by the tab; the states D3 rules out are checked, not staged (user decision, Q2; spec Q30) | See "Server: save". No flag, no clock, less to go wrong (P6). Rests on D3, on the output gate holding WebSocket sends (F7), which the probe observed, and on an answer in a readmission cut short counting only for its own start (review 1; user decision, Q14; spec Q36) | A `dropped` flag kept in storage, a `kept` field in `welcome` and a 30-day clock in the tab, tested on the pure functions only (Q2 (b), rejected by the user): about 30 lines whose result differs only in states the server can't produce |
| D10 | `wake` is optional in the join | A spec 005 tab must get `outdated`, not an error it retries for ever | Required, as `v` was in spec 005 |
| D11 | Every value checked at a reading; damage remembered in memory until the board is deleted (review 5) | P10, FR-29; a waiting tab would otherwise read about 700 rows at each attempt | Trusting the format number alone |
| D12 | The measurement secret travels as a cookie on the join, compared in constant time; set by the deploy workflow from GitHub's secrets with `--secrets-file` (user decision, Q3) | Browsers and the raw test client can both send it, and neither the app nor any address changes (FR-18). The workflow sets it in the same deploy, and later deploys keep it (PF13) | A query field: ends up in addresses and logs. A room-ID marker: rejected in the spec (Q11). Setting it by hand with wrangler or the dashboard (Q3 (b), rejected by the user): a change outside the workflow |
| D13 | NFR-1 (b) is measured inside the deploy run, through an optional input (user decision, Q5) | Its joins must be the first after the upload, from the same runner | A separate run after the deploy: anything that opened the rooms first would spoil it |
| D14 | Storage alarms only at the room's daily slot, 00:MM UTC with MM from 5 to 59 by the object's ID; asked for just before a room's first save, in the same step (review 4); at a run, act first, then set the one next alarm; a failed `setAlarm` there throws so the provider retries; every join that reads the room and is admitted, and the timer, set it again. The residual lost alarm is accepted (user decision, Q7; spec Q29, FR-30's last point), and so is one that could not be set at the first save or the last leave (user decisions, 2026-12-30 and 2027-01-01) | An alarm that keeps failing is not run again until `setAlarm` is called (PF8; Alarms, 2026-12-22). Alarms are due just after the documented reset (PF2: 00:00 UTC). The probe saw the limit still in force at 00:01 and gone by 00:45, and alarms due meanwhile run late, not lost, for rooms not in memory. A full total storage does not reset; whether `setAlarm` fails then is unknown (spec Q32), and if it does, the accepted residual case applies. Spreading over 55 minutes spreads the deletions' writes. FR-12's 24 h hold for leaves and restarts (Algorithm). About 1 alarm run a day per room, against 720 an hour today | Alarms at the exact due time: one coming due on a day whose writes are used up fails with its retries and is lost. A registry of saved rooms woken by a daily scheduled job (Q7 (b), rejected by the user): a second class, writes for every board, a request per saved board a day, and Free-plan terms for scheduled triggers not in the provider facts |
| D15 | Retries write everything missed in one transaction, in the saved format above (one format; user decision, Q8) | Whether rolled-back rows count is not documented, and the probe did not settle it (PF9; F9). It matters only while the total storage is full: at the daily write limit the day's count is already used up (the probe: refused writes added no rows), and a passing error ends | A catch-up journal of a few large values, folded into rows later (Q8 (b), rejected by the user): a second place where a stroke can be, a fold step, more tests and more CPU at reading, and its benefit rests on a large value being one row (PF4). Writing one small row first and the rest only if it works: does not help when storage is full |
| D16 | `setAlarm` never inside `transactionSync`; a stroke's points encoded once, at its end, and its value put together from them at each save (corrected 2027-01-01, "Storage"); the CPU of a worst-case reading and catch-up measured in a test before the room uses them | `setAlarm` is not documented as part of the transaction (PF5). The CPU limit allows a worst-case reading (F12, the probe), and a room answers nobody while it works | Encoding the points at each save: a full catch-up would encode about 3.5 MB again. Keeping each value in memory too (this plan's first choice, until 2027-01-01): every stroke held twice |
| D17 | When the call to a room's object fails, the Worker's entry answers `unreadable` itself, whatever the error (user decision, Q10; spec Q34) | At the daily write limit a room not in memory can't start (the probe), so nothing else can tell the tab why, as FR-20 asks. A few lines, in the way `outdated` is answered today | Doing nothing (Q10 (b), rejected by the user): the tab shows only Connecting… or Reconnecting…, which would need an exception to FR-20. Only for the limit's own error text: undocumented, so it could change unnoticed |
| D18 | A join that fails partway takes the tab out again, and recording the visit is the join's last step (user decision, Q11: "Close the gap") | FR-20: such an attempt changes nothing that is kept and is not a visit. The join is one synchronous step, so the undo is a few lines and nobody sees the tab in between. Clearing a room that only this join loaded keeps D7's one path. The two cases it does not reach are accepted (user decision, Q12: "Accept both"; spec Q35, FR-20's two exceptions) | Leaving it (Q11 (b), rejected by the user): a board could be kept up to 30 days longer, and FR-20 would need an exception. Recording the visit only once the tab is heard from (Q12 (b), rejected by the user): more code, and very short real visits would stop counting, against FR-12. Undoing it with the ordinary leave: at a room nobody else is in, that writes a visit. Keeping the loaded board in memory for the next attempt: a second path to a brought-back board (D7) |

## Estimates against the free plan (NFR-2)
Daily limits (PF2 intro; DO pricing, 2026-12-11): 100,000 rows written, 5,000,000 rows read, 100,000 requests (incoming WebSocket messages at 20 to 1; RPC sessions and alarm runs count, PF1), 13,000 GB-s of duration (about 28.2 h of rooms in memory at 128 MB each, plan 002); the daily ones reset at 00:00 UTC; and 5 GB stored in total. What happens at each: "The probe and the routes".

**Rows per key-value put or delete (F4).** Billed as rows (PF4; DO pricing, 2026-12-11), stored in a hidden table `__cf_kv` (SQLite storage API, 2026-12-22). One row per put is not documented. **The probe measured 1.0** for a new key, an overwrite and a delete, small or 6.4 KB, and `deleteAll()` as 0 rows written and one read per key. The figures below use that. Those at **2** rows per put are kept only as a margin. The probe's figures did not show `setAlarm` as a row; it is still counted as one, as documented (PF1).

| Use | Rows written (1 per put) | Rows read | Requests | Stored |
|---|---|---|---|---|
| Room in use, nobody drawing | 0 if nothing is kept; else at most 1 a day (the slot alarm, if in use at its slot). Today: 360 an hour (PF1) | 0 | Pongs: 18 an hour per participant; at most 1 alarm run a day. Today also 360 alarm runs an hour | 0 |
| Room only visited | 0: nothing at all, not even an alarm (FR-11; PF11) | About 1 (the empty reading) | 1 per join | 0 (PF11). Today each visited room keeps the trace of its alarm |
| Visit to a saved room (a reading) | 2 (visit, alarm), +1 if the tab has a record; after a restart, +1 for each tab storage says was in the room (normally at most 10; review 3) | Everything kept, at most 712 | 1 per join | — |
| Its last leave | 2 (visit, alarm), +1 for the tab's record | 0 | — | — |
| One finished stroke of 500 points | 2 (1 for a join without a tab key) | 0 | About 52 messages = 2.6, plus cursor movement, as today | About 6.4 KB |
| One removal, whole or part | 1 (+1 for the tab's first change) | 0 | As today | Whole: frees the stroke. Part: at most about 0.2 KB |
| A tab leaves; returns | 1; 1 (+1 when an older record is dropped) | 0 | — | — |
| The record: one tab; 210 tabs | In the rows above | 1; 210 (only at a reading) | — | At most 17 KB; 3.6 MB |
| Identities (FR-24); telling a tab (FR-31) | 0; 0 | 0; 0 | 0; 0 | 0 |
| A join attempt the entry answers because the room can't (FR-20, D17; basis below the table) | 0 | 0 when the room can't start | At most 1, as for any join, and 1 Workers request. One waiting tab: at most about 300 in its first 5 minutes, then about 1,440 a day | 0 |
| A join refused by the room (FR-20) | 0 | At a read limit: 0 to 712 (how a failing read is counted: not documented). Damaged room: about 712 once, then 0 while attempts keep the object in memory | 1 each; one waiting tab about 1,440 a day (1.4%) | — . **In memory**: attempts at most 60 s apart keep the object from being evicted (70 to 140 s idle, PF10). Idle time is not counted (F16, the probe), so this costs no time in memory |
| Full room brought back after everyone left | 2 (+1) | At most 712 (500 + 210 + 2) | 1 | — |
| Full room brought back after a deploy | The same, +1 for `room`, + at most 210 old records deleted | At most 712 | 1 | — |
| Full room saved again after a failure | **At most 1,422** (500 strokes written, 500 deleted, 210 records written, 210 deleted, `room`, `visit`; corrected 2026-12-30, review 9: it said 712); typically about 512 | 0 | 0 | — |
| One failed retry | 0 if counted only when written; up to everything missed (at most 1,422) if rolled-back rows count (PF9; F9, not settled); +1 for the alarm if nothing was ever saved in the room. 0 at the daily write limit (the probe) | 0 | 0 | — |
| Failed retries for a whole day: 1 room; 10 rooms | At most 1,440 retries plus one try per stroke end or erase message, per room. Rows: 0, or up to 1,422 each if rolled-back rows count. That matters only while the total storage is full: one such room could then use up the day's writes with about 70 tries, in about 1.2 h of retries alone (at 712 rows, about 2.3 h). At the daily write limit it changes nothing | 0 | 0 | — |
| Deleting a full room (`deleteAll()`) | 0 (F4, the probe) | At most about 712: one per key (F4), and `visit` | 1 alarm run | Frees it (PF11; when the freed space counts is not documented) |
| An emptied room until then | 0 | 0 | 0 | 2 small rows + at most 17 KB per tab that drew + SQLite's own metadata (an empty database is about 12 KB, PF11) |

**Basis for the attempt the entry answers** (NFR-2: "a join attempt FR-20 refuses" includes it since spec change 3). An estimate, not a measurement:
- **Rows.** When the room can't start, none of its code runs, so it writes and reads nothing. The probe agrees as far as its hourly figures go: in the hour with both failed start checks, every row written is accounted for by successful puts, and 1 row was read in all.
- **Requests.** Spec 004 FR-2 sets the pace and the cost: at most about 300 attempts in the first 5 minutes, then one a minute, each at most one Workers request and one Durable Objects request, of 100,000 a day each. Whether a call to an object that can't start counts as a Durable Objects request is not documented, so it is counted. One tab waiting a whole day is then at most about 1,740 (1.7%), and about 57 such tabs would use up the day's requests.
- **Time in memory.** None is expected for an object that does not start. The probe did not measure it apart.
- **When the room's own code fails partway through a join** (D18), the attempt writes nothing, except what the leaving of the tab's earlier connection writes. In a room nobody is in it has read everything kept, at most 712 rows, and the next attempt reads it again. Such failures are expected to be passing. If one came back at every attempt, one tab waiting a whole day would read at most about 1.24 million rows (1,740 × 712), about 25% of the day's reads.

**Ordinary day** (Definitions: 10 rooms, 2 hours each, 500 strokes and 500 removals per room). Assumptions accepted by the user (Q4): 4 participants per room, each joins, returns once and leaves; every tab key stored; one row per removal; 5 readings per room; 500 strokes of 100 points (850 s of drawing), 500 s of erasing, 5 more minutes of pointer movement per participant; every room is new, so 10 rooms from 30 days earlier are deleted each day.

| | Today (no saving, 10-second alarm) | With saving (route A) | Share at 1 / at 2 rows per put |
|---|---|---|---|
| Rows written | 7,200 (alarm, PF1) | 10 × (500 × 2 + 500 + about 40 for visits, records and alarms) = **15,400**; the deletions write 0 | **15.4% / 30.8%** (limit 50%; reached at 3.2 rows per put) |
| Rows read | About 0 | 10 rooms × 5 readings × at most 712 = 35,600; + deletions 10 × 506 = 5,060. **At most about 40,700** | **0.8%** |
| Requests | 40,500 messages + 80 joins + 7,200 alarm runs = about 47,800 (47.8%) | 40,500 + 80 + about 20 alarm runs = about 40,600 | **About 40.6%** (route B: about 50.8%) |
| In memory | 20 h = 71% | The same: idle time after an alarm run is not counted (F16, the probe) | 71% → 71% |

- A "removal" is one that is sent (spec 005 Definitions). A long drag along a stroke sends several. At 1 row per put, the 50% would be reached at about 7 rows for each of the 5,000 removals; at 2, at about 3.
- **Requests depend on what people do, not on saving.** The figure is messages: 34,000 + 20,000 + 24,000 + 2,900 pongs = about 81,000 messages a room = 4,050 requests. With 500 strokes of 500 points (about 8.3 s each), drawing alone takes about 83,000 requests a day, 83%, over the 50% already today; the user accepted the assumptions above (Q4). Saving adds no message to a room in use. Route A lowers today's figure by the 7,200 alarm runs.

**Runs** (each limit 25%). The deployed checks' and measurement seeders' fill sockets join without a tab key (`tools/check-deployed.mjs`), so a filled stroke is 1 row.

| Run | Rows written (1 / 2 per put) | Rows read | Requests | In memory | Stored meanwhile |
|---|---|---|---|---|---|
| Deployed check run: three 500-stroke fills, emptied (500 + 500 each), the other checks about 300 | About 3,300 (3.3% / 6.6%) | Under 5,000 (0.1%) | Under 2% | Under 1 h (under 3.5%) | Under 5 MB |
| The same with NFR-1 (b) (the optional input, Q5): five full rooms of 500 × 500, drawn before the upload, emptied after | + 5 × (500 + 500 + 10) = about 8,350 (8.4% / 16.7%) | + 3,600 (under 0.2%) | + 5 × 26,000 / 20 = 6,500 (under 9%) | + about 0.5 h (under 5.5%) | About 18 MB |
| Measurement run | Full room for NFR-1 (a): filled, cut into the worst case, emptied: about 1,510. Two grid rooms filled, measured, emptied: about 2,300. Trials, strokes and visits: under 1,000. About 4,800, **at most 10,000** (10% / 20%) | Under 10,000 (0.2%) | About 13,000 (13%) | About 0.7 h (2.5%) | Under 20 MB |

- After one check run and one measurement run, at 1 row per put: 100,000 − 3,300 − 10,000 = about 86,700 rows left that day, **about 43,000 finished strokes (from keyed tabs) or 86,700 removals**. At 2 rows per put: 100,000 − 6,600 − 20,000 = 73,400, **about 18,000 strokes or 36,700 removals**. With NFR-1 (b) in the check run, subtract 5,050 (or 10,100).
- **Worst-case full rooms that fit in 5 GB**: at about 3.6 MB each, about **1,390**; with a record at its limits too (7.2 MB), about **690**. Per object (PF14), 7.2 MB is at most 0.7% of the smaller figure.
- **Storage left by earlier builds**: every room used before this spec set an alarm, so each may keep a small empty database (PF11) that nothing in this spec reaches unless its link is opened again (then its slot alarm's "nothing kept" row removes it). Not counted; the dashboard's stored figure shows it.
- The figures for runs are checked against the provider's dashboard after each run and recorded.

## Time targets (NFR-3) and CPU (F12)
- Drawing and erasing on one's own screen never wait for the server (P2), so they do not change.
- What others see waits for the write to be flushed at a stroke's end and at a removal (PF7). The probe measured that delay on the hosted Free plan: about 8 ms at the median (F7). Room to spare: spec 005 NFR-1 measured 86 ms (p95) against 250 ms. Cursor updates sent just after such a write wait with it.
- **CPU per invocation** (PF12): 30 s on DO limits (2026-12-22), or 10 ms if Durable Objects on the Free plan have "the same per invocation CPU limits as any Workers do" (Workers limits, 2026-12-22: 10 ms on Free). The probe settled it (F12): 10 ms does not apply. About 410 ms succeeded; more was not tried. Estimates, assuming V8 parses number-heavy JSON at about 5 to 10 ms per MB (to be measured):

| Invocation | Work | Estimate |
|---|---|---|
| Bringing back a worst-case board (500 × 500, each cut into 500 pieces), few records | Read about 3.2 MB, parse it, check 500,000 numbers and the parts | About 20 to 40 ms |
| The same with the record at its limits (210 tabs × 1000 answers, +3.6 MB) | As above, plus about 3.6 MB of answers | About 35 to 70 ms |
| Bringing back an ordinary-day board (500 strokes of 100 points) | About 0.7 MB | About 5 to 8 ms |
| Catch-up save of a full board | Up to 1,422 puts and deletes; the strokes' points are already encoded (D16; corrected 2027-01-01), each value is put together around them, and the rest of the work is in SQLite | Whether storage work counts as CPU is not documented. Putting together at most 500 strokes and encoding 210 records took 26.5 ms in task 2, on the dev machine; the deletes encode nothing. The probe committed 5,000 puts in one transaction (A7) |
| `deleteAll()` of a full room | One call | Not estimated, as above |
| A stroke end, a removal, a join to a room in memory | One or two puts of a few KB; today's sends | Under 1 ms of new work |

- Today's worst-case join (3,046,365 bytes sent, spec 005, 2026-12-19) worked on the live Free plan, but it parses nothing, so it says little about a reading.
- The largest estimate, 70 ms, is about a sixth of what the probe saw succeed.
- **How it is measured**: (1) done, by the probe, which ran a worst-case-sized reading inside a Durable Object on the Free plan; (2) in task 2, before the room uses them (tasks 7 and 8), `server/test/saved-cpu.test.ts` builds the worst-case kept entries and times `decodeKept` and a full catch-up's encoding in Node's V8, median of 5, printed and recorded in the task's Done line; (3) on the deployed system, the measurement run brings back the worst case and records whether the join succeeds and its time (completion criteria).
- Bringing back a full room adds one reading to a join measured at 3.6 s (median, worst case) against 10 s.

## Tools
**Deployed checks** (FR-17): the tool remembers every room it made, and at the end, whatever failed, joins each, erases everything in it (10 per message, under 30 a second) and checks that a new join shows an empty board. A room it can't empty is reported.
- New: a room drawn on and partly erased, emptied and joined again shows the same board. New: a room drawn before the upload shows the same board after it (`--draw-before <file>`, `--board-before <file>`); skipped, saying why, when the previous build's `welcome` has no `wake`.
- New (D4; F10): a socket that stops answering pings is removed within 30 s, which shows on the deployed system that the timer in memory runs while standard WebSockets are open.
- `002 FR-21` now expects the 500 strokes. `004 FR-17` now expects the same room life, the tab's missed answers and its stroke, joining with its `wake`. The spec 001 FR-22 check stays.
- **These two fail if the tool is run locally between task 8**, which brings boards back, **and task 12**, which changes them. They are not in the common check, and nothing is deployed before task 14.

**Measurement rooms** (FR-18): `MEASURE_SECRET` is read from the environment. The tool fails a measurement when its rooms' `welcome` lacks `measure`, when a later join shows another `life`, or when a rejoin finds the room gone, and then empties the room. Used for spec 001 NFR-1 and NFR-2, spec 002 NFR-2 and NFR-4; every other run uses saved rooms and empties them.

**NFR-1** (a): one full saved room, five times emptied of people and joined again; then the same room cut into the worst case, brought back and timed. (b) (Q5): with an optional input of `deploy.yml`, five full rooms drawn before the upload and joined first after it. **Evidence for each join**: its `welcome.wake` differs from the one before the room emptied or the deploy; the server makes a new one only when it reads storage.

**First deploy.** The previous build saves nothing: its boards are lost and the cross-deploy check is skipped. Before it, browser A is prepared as the spec's open check from spec 005 asks. Left-over alarms of that build find nothing kept and remove their trace. **Secret** (Q3): the deploy step writes `MEASURE_SECRET` from GitHub's secrets to a file in the runner's temporary folder, passes it with `wrangler deploy --secrets-file`, and removes it. The secret is set in that same deploy, and later deploys keep it (PF13; Workers secrets, 2026-12-22; Wrangler Workers commands, 2026-11-30: "Secrets are never deleted by a deployment"). The free plan allows 64 variables and secrets per Worker; this adds one.

**When a step before the upload can't do its part** (tasks.md, Open questions 1 and 2; user decision, 2027-01-01: "yes to both recommended options, start task 12").
- **GitHub has no `MEASURE_SECRET`** (never created, or removed): the run stops before the upload and says why. Nothing is deployed.
- **Drawing a room before the upload fails** for a reason other than a previous build that saves nothing (that one is a skip): the deploy goes on, and the check after the upload is FAIL with the reason, so the run ends red, as for the previous version in spec 005 (plan 005 Q1 (a)). The rooms of NFR-1 (b) follow the same rule (task 13).

## Testing strategy
`npm test` (vitest, with the project's workers pool for the room, and the node project) and `flutter test`. Failures on demand: tests replace the room's two storage methods (`readAll`, `commit`) on the running object, both by throwing (behaviour (i)) and by a reset (behaviour (ii): a `commit` that writes nothing, then `abortAllDurableObjects()`), so the reaction to each is pinned. A room that can't answer (D17) is staged by calling the entry with a room binding whose call throws, then with the real one. A join that fails partway (D18) is staged by replacing the room method that sends the joiner its board (`sendBoard`) with one that throws, before sending anything or after `ready`. These tests show what the room does when a save or a read fails in those ways, not how the provider fails: that is observed for the daily writes only (spec Q28, Q32). Restarts: `abortAllDurableObjects()`, with the sockets still open. Time: passed to `tick(now)`, `alarmStep`, `nextSlot` and the functions of `saved.ts`.

**How a restart is staged (review 6, 2026-12-30; by the reviewer's experiments, for tasks 7 to 12).**
- `evictDurableObject` is not used. With a socket open it was still waiting after 8 seconds (20 with `webSockets: "close"`), and vitest's limit is 5. If the clients close first, `remove()` has run, and that is everyone leaving, not a restart.
- `abortAllDurableObjects()` takes about 40 ms: the memory goes, storage stays, and the sockets close with 1006. It stops every room of the test file, which does no harm, since the tests of a file run one after another and each has its own room.
- A test with a restart may fake **`Date` and nothing else** (`vi.useFakeTimers({ toFake: ["Date"] })`; corrected 2026-12-30, N4: it said "no fake timers"). By experiment that works across restarts, so a test can move the date for "a join a day later" or "30 days later". What it must not fake is `setInterval`: the old room's survives the abort, and advancing it throws "Cannot perform I/O on behalf of a different Durable Object". These tests call `tick(now)` directly, and give the real clock back in a `finally`.
- A new version: the test assigns `env.VERSION`, which works for the entry and the room, joins with that version, and puts the old value back in a `finally`.

| Where | What |
|---|---|
| `saved.test.ts` | Format round trip; each part damaged; newer format; identities; every line of FR-22's order and limits (99, 100, 101; 10 minutes; 210; a return not recorded); every row of the alarm table before and after 30 days; `nextSlot` across midnight, at the slot itself and at month ends; the 24-hour bounds for a leave and for a restart at every hour of the day |
| `saved-cpu.test.ts` | Times a worst-case reading and catch-up (F12); prints the medians |
| `logic.test.ts` | `parseJoin` with and without `wake`; `savedAnswers` |
| `room.test.ts` | Same board after everyone leaves, a restart and a new version, right after an end and right after a removal; full board; nothing written for a visit, not even an alarm; saving failing and working in every case of FR-15, FR-19, FR-25; **a stroke end and a removal handled right after the catch-up save, each saved by its own save, with the notice up until everything applied so far is saved (spec Q33)**; a room brought back while saves still fail but reading works: `unsaved` false until a save fails in it again (FR-15); reading failing with one and several joins, one reading only; damage changes nothing; deletion against joins, with `deleteAll()`; the alarm handler throwing only when `setAlarm` fails, and a reading re-arming a lost alarm (FR-30's last point; Q7); measurement rooms with and without the secret and on a kept room; **the order of `saving` before any later message (D9; spec Q30)**; a spec 005 join gets `outdated`; **a room that can't answer, then can (D17; spec Q34)**: with nobody in it and with participants, for a saved board and a new one, for a first join and a rejoin: the entry sends `unreadable` at once, everything kept is the same before and after and no visit is recorded, participants already there notice nothing, and the next attempt is admitted; another version still gets `outdated`; **a join that fails partway (D18; Q11)**, in a room nobody is in (saved, new, and a measurement room) and in one with participants, for a first join and a rejoin: the entry sends `unreadable`; the participants, the tab's record and everything kept are as before, also after the next timer run and another tab's save; the others receive nothing; a board whose 30 days end is still deleted; the next attempt is admitted, after a new reading if nobody was in the room; with an earlier connection of the tab, alone and with others: its stroke is ended and saved and the tab counts as having left; **the join's last write failing**: the tab is admitted with no notice, and the timer records the visit and the return within 60 seconds (FR-22, FR-30) |
| `stroke_outbox_test.dart` | Every row of FR-23 and FR-32, with and without the notice, for a room brought back with a record, without one, and ended, except the states D3 rules out (below); second losses; FR-33's roundings; FR-34; what was in flight at the loss, now in `sent`: `unsentWhole` counts a stroke whose end was there, a refusal replayed after the loss drops the stroke's items there, and an ended room life keeps the order of erasures |
| `strokes_test.dart` | The random order test (P3, P9) extended with failing saves, restarts, everyone leaving and deletion, 300 seeds: all boards end the same, no change twice, only what the tables allow is lost, and **at every step a tab without the notice knows as applied only what is saved** (spec Q30) |
| `room_client_test.dart` | The notice in every state; the can't-load message through every outcome of FR-21, a late answer ignored, for a tab Connecting and one Reconnecting with unsent changes: shown with the status within its time, and the tab admitted without a reload (FR-27; spec Q34; the tab can't tell whether the room or the entry sent `unreadable`); `wake` sent; notice at the loss with a second loss; leave confirmation, also of a tab showing the updated message with a stroke whose end was in flight (an existing test, line 2649, which must stay green); an updated tab |
| `board_screen_test.dart` | Texts, one to three boxes readable together, presses and moves with each tool, announcements, contrast |

**Tests of the three gaps (correction of 2026-12-30).**
- `stroke_outbox_test.dart`. Task 3: `starts` in send order with its first number, a refused start in its place, kept at a loss, begun again at `seen` by `readmit`; `seen` unchanged by "stayed alive" and "room life ended". Task 4: `seen` after a brought-back `readmit` with the record ahead of the tab, level with it and without one, and with `first` above the tab's old `seen`; a start whose number is `first + saved.length`, and one above it, with and without the notice; then a new start, a short loss and its replay: the new stroke gets its own identity, never an older one's.
- `strokes_test.dart`, task 4, at every `ready` of the new order test: the tab's `seen` equals the number the model's room will give its next start. A floor on how often the record was ahead of the tab.
- `room_client_test.dart`, task 5: the `seen` of the join after such a `ready`, and after one cut off before `ready`.
- `room.test.ts`. Task 8: `first + saved.length` is never below the join's `seen`, and a next join with that `seen` and the current `wake` is replayed only the answers to later starts; the same `first` and `saved` again after an attempt cut short. Task 10: the cases under "Server: a tab leaves", and many new tab keys that only watch, one after another in a room in use: no entry of theirs is left and no record is dropped.

**Tests of the review's findings and of the limit (correction of 2026-12-30).** Each case is spelled out in its task in `tasks.md`.

| Review | Test file | Cases | Task |
|---|---|---|---|
| 1, N3 | `stroke_outbox_test.dart` | A replayed `accepted` leaves the earlier items in `sent` and takes out its own start: with a press still held whose start alone was sent, nothing is unsent (3). Then every row of both tables under "An answer in a readmission cut short": the ended room life in 3, the others in 4 | 3, 4 |
| 1 | `strokes_test.dart` | The order test cuts readmissions short after a replayed answer, also while saving fails. Each change ends as the first loss says. A floor on how often | 4 |
| 1, N3 | `room_client_test.dart` | The whole sequence, the second `welcome` saying `unsaved`; the browser asks while Reconnecting because of A, and doesn't because of B's start alone | 5 |
| 2 | `room.test.ts` | A stroke applied and erased while saving fails, then a save that works: its answer is kept as saved, and the cut of a cut one too (7); after a restart its tab is told that it was saved (8); a record is not written alone while saving fails (10) | 7, 8, 10 |
| 2 | `strokes_test.dart` | The model keeps what is in storage apart from what is in memory, and writes a record as the room does. A floor on strokes erased before the save that caught up | 4 |
| 3 | `room.test.ts` | The marks of a restart are in storage after the first join; a later reading changes neither the time nor the 10 minutes; the review's example | 10 |
| 4 | `room.test.ts` | An alarm right after the first save, with no timer run; a restart, and a last leave that can't be written, before the first timer run: still deleted after 30 days | 10 |
| 5 | `room.test.ts` | A damaged board, a tab that tries again and again on the same object, the 30-day deletion: the next attempt gets an empty board | 11 |
| 7 | `room_client_test.dart`, `room.test.ts` | G8, G9, G10 ("FR coverage") | 5, 8, 10 |
| 8 | `stroke_outbox_test.dart` | A stroke still being drawn, its start accepted and nothing of it in `sent` or `queue`, brought back: sent whole, and the drawing goes on | 4 |
| 9 | `room.test.ts` | Many strokes drawn and erased while saving fails leave nothing waiting (7); 500 erased and 500 new ones written in one transaction (9); a retry with nothing else to write fails while storage does (9) | 7, 9 |
| Limit (Q13) | `logic.test.ts` | `padAnswers`: `seen` behind the log, level with it, and 1, 999, 1000 and 1001 ahead; an empty log and a full one of 1000; the same as `logAnswer` with null, one at a time; 2^53 − 1; `cut`, `left` and `restart` kept; the log given not changed | 8 |
| Limit (Q13) | `room.test.ts` | A tab with a record joins with `seen` 2^53 − 1 and an earlier `wake`: it is answered at once with at most 1000 entries in `saved`, and the room goes on | 8 |
| N1 | `room.test.ts` | A new board whose first save fails for the stroke only, while a write of `visit` alone would work: a retry, a join and everyone leaving write nothing, and the next join gets an empty board (10). A retry in a room with nothing kept writes `room` with `visit` (9) | 9, 10 |
| N2 | `room.test.ts` | `setAlarm` fails at the first save, the save works and the room restarts before the timer: the board is whole, and the next join sets the alarm | 10 |
| N6 | `room.test.ts` | After a new version, while saving fails, a presence write changes `visit` only; the first save that works updates `room` and deletes the old records | 10 |

**Where each new test lands**, always with its logic: `logic.test.ts` in task 1, and in 8 for `padAnswers`; `saved.test.ts` and `saved-cpu.test.ts` in 2; `stroke_outbox_test.dart` in 3 and 4; the random order test in 4; `room_client_test.dart` in 5; `board_screen_test.dart` in 6; `measure.test.mjs` in 13. For `room.test.ts`:
- Task 1: a spec 005 join gets `outdated`.
- Task 7: nothing written for a visit; a save that fails still forwards the change and writes it with the next one; what a record calls saved after that.
- Task 8: the same board after everyone leaves, a restart and a new version, right after an end and right after a removal; the full board; a damaged board or a failed read never opens as an empty one.
- Task 9: saving failing and working (FR-15, FR-19, FR-25); right after the catch-up save (Q33); the room brought back while saves still fail; failing by reset (behaviour (ii)); the order of `saving` (D9).
- Task 10, first sitting: the join's last write failing; the records' order and limits; tabs that only watched; the marks of a restart; no `visit` alone in a room with nothing kept. Second sitting: the alarm handler; the alarm of the first save; re-arming a lost alarm; deletion against joins.
- Task 11: reading failing with one and several joins; damage changes nothing, and is forgotten once the board is deleted; a room that can't answer (D17); a join that fails partway (D18).
- Task 12: measurement rooms, D18's case of one included.

**Existing tests that change**, by task. Exactly what changes in each is in `tasks.md`. In `server/test/room.test.ts` (task 1: line numbers before it; the others: those of commit bdd2381, after it):
- Task 1, the heartbeat driven by `tick` instead of the alarm: "Heartbeat" (219), "an alarm removal mid-stroke sends end(n) then hide" (383), "records the cut when a stale connection is removed by the alarm" (988).
- Task 2, `TabLog` gains `left` and `restart` (FR-22): the expected value of "keeps a tab's last 1000 answers and the logs of at most 100 tabs with no live connection (plan D4, Q1)" (1059).
- Task 8, the board and the room life come back (FR-1, FR-2, FR-8, FR-24): "after everyone leaves, a rejoin gets only welcome: no strokes" (452), "after everyone leaves, identities start at 0 again" (832), "a lone tab's readmission keeps the board and the room life; after everyone leaves a new life starts, identities from 0, nothing replayed" (959). Because the keyed `welcome` gains `wake` (FR-31): the helper `connect` (21), which will leave it out as it does the version, and "states the server's version in every welcome, keyed and keyless" (1126).
- Task 9, every `welcome` gains `unsaved` (FR-19): the same helper and the same test (1126), and task 7's new case of a save that fails, which now also sees `saving`.
- Task 10, the new order of the records (FR-22, Q26): "keeps a tab's last 1000 answers and the logs of at most 100 tabs with no live connection (plan D4, Q1)" (1059).
- Task 11: task 8's new cases of a damaged board and a failed read, where the join now gets `unreadable` (FR-20).
- **Not changed:** "after everyone leaves, a rejoin gets a fresh room: color 0, nothing received" (197). Nothing is drawn there, so nothing is kept (FR-11).

In `server/test/logic.test.ts` (line numbers before task 1), task 1: "accepts %s" of `parseJoin` (438 to 444), "accepts a v of 1 to 64 characters of A-Z a-z 0-9 - _" (447 to 453, its keyed assertion only) and "accepts the valid room ID %j as a key" (455 to 457) gain `wake: 0` in their expected value and nothing else, because `parseJoin` returns `wake` 0 when the join has none (FR-31, D8). Correction of 2026-12-30, after this plan's approval: the list had left them out. The user decided it ("Let the tests change"); rejected: leaving `wake` out of the result when absent. No design change.

On the client, task 3 changes the seven tests of `stroke_outbox_test.dart` that expect in-flight items back in `queue` after a loss (named in `tasks.md`; FR-23, FR-34), the full `StrokeOutbox` literals there, and the calls to `readmit` in that file and in `strokes_test.dart`. Task 4 makes saving optional in the shared model of `strokes_test.dart`, off by default, so the existing order test and its floors stay as they are. Task 5 changes the harness of `room_client_test.dart`, whose `Connect` gains `wake`. Task 6 passes the third notifier at both `BoardScreen(` calls of `board_screen_test.dart`.

**Correction of 2026-12-30, after task 1.** At the user's request, tasks 2 to 14 were checked against the code, and the lists above and `tasks.md` corrected: tests and helpers left out, titles and line numbers, comments that become false, how some cases are staged, and the order and wording of local checks. `tasks.md` also has a new general rule: a literal, fake or helper may gain a newly added field or parameter that a planned type change requires, and nothing else. No design, requirement or number of tasks changed.

**Checked, not staged (Q2; spec Q30, completion criteria):** a tab without the notice that knows a change was applied although its save failed: S5 and R4 without the notice for a change known applied, FR-22's last point in that case, and Q27's contrast (no record, no notice, a stroke known applied). The `room.test.ts` order test and the `strokes_test.dart` check at every step replace them. This rests on F7, which the probe observed, and on what a tab counts as known in a readmission cut short (review 1; spec Q36): that case is staged, since the server can produce it.

**Not staged, because it can't arise (Q9; spec Q33):** a stroke end or a removal applied while the catch-up save is running, since a save is one uninterrupted step. As the amended criterion asks, the test handles a stroke end and a removal right after a catch-up, and each is saved by its own save. The notice stays until everything applied so far is saved (FR-19; Definitions: saved again). That is normally the catch-up save itself, so the notice may already be gone when the later change is applied and saved. If that later save fails, saving has failed again and the notice shows again.

**Not staged, because it is not known whether it can happen (Q12; spec Q35):** FR-20's second exception, a room that admits the tab and whose answer is then lost. It has no test, as the spec's completion criteria say. The first exception, a join that fails after removing the tab's earlier connection, is tested (D18, above).

## Principles check
| P | Result |
|---|---|
| P1, P13 | A link still opens a board with no install or account. While the day's writes or reads are used up, a board nobody is in, a new one included, can't be opened and waits (spec Context, FR-20; Q34) |
| P2 | One's own drawing never waits |
| P3 | Server order unchanged; the order test covers bringing back |
| P4 | Exactly the spec's exceptions, as amended (spec Q29), and FR-15 holds at the daily write limit (the probe; unknown at the other four limits, accepted: spec Q32). The limit under Damage (a row missing altogether) is stated |
| P5 | Figures above; every NFR has a measurement or an estimate |
| P6 | One new server file, no new dependency, no flag or clock the outcomes don't need. Route B would add a class and a queue |
| P7 | One schema for messages; one saved format, defined only in `saved.ts` (Q8) |
| P8, P9 | Rules in pure functions with time as a parameter, tests first |
| P10 | Only accepted changes are saved; everything read is checked. What a client can make the room remember is bounded: the records (210), what waits to be written (1,422 rows) and how far a join pads a log (1000 answers) |
| P11 | The secret lives in the two secret stores; the probe uses none of Tandem's secrets. The probe's tokens and account ID live only in the separate repository `tandem-probe`'s GitHub secrets (a deploy token only while a deploy or delete needs it, then revoked), never in this repository or beside Tandem's secrets |
| P12 | Within the thresholds at 1 and 2 rows per put. Settled by the probe: what fails at the daily limit on writes (F2/F3), CPU (F12), rows per put (F4), time in memory for waiting tabs (F16). Unknown and accepted (spec Q32): what happens at the daily limits on requests, on time in memory and on reads, and at the total storage, including whether deleting boards frees space once it is full. The probe itself costs $0: a free Cloudflare account, and a private repository within the $12 of Actions use GitHub Free includes a month for the whole account (about $6.00 needed, or $7.20 if one day 2 is abandoned; checked before day 1) |
| P14 | Same rules as the stroke-limit notice |

Conflicts: none with the constitution as such; what the spec may not get is in the next section.

## What the spec may not get
Reported, not changed; each goes to the user if it happens.
1. **Joining a room in use at the daily write limit** (spec, Edge cases: "a tab that joins one gets in"): expected from the design, not observed by the probe ("Server: join"). If it fails, the tab shows the can't-load message until the limit lifts.
2. **At the four limits the probe leaves out**, if the provider stops rooms there instead of returning an error: FR-15, FR-19 and FR-25 (total storage), FR-20 and FR-21 (daily reads, also if the failure of a room that can't start does not reach the entry, spec Q34), and rooms in use, joins and FR-12's and FR-30's steps at any of them. If deleting does not work, or does not free space, once the total storage is full, saving could keep failing in every room with no recovery by itself. The user has already accepted this risk (spec Q32, change 2, 2026-12-24), so it holds back nothing before approval; it shows only if the live site reaches one of them.
3. **FR-12's 24 hours, after a day whose writes ran out.** The provider can run the deletion's alarm late (53 to 109 minutes in the probe), so a board can be deleted up to about two hours after those 24 hours, never sooner. FR-30's exceptions are about writes that fail and don't name a late alarm, so calling this allowed is the plan's reading. **Accepted by the user with this plan's approval, 2026-12-30; the spec is not changed.** The two hours come from what the probe saw and are not a guaranteed maximum. Not taken: a sentence in FR-30 that says so (a spec change), or more than one slot a day, so that a late alarm still falls within the 24 hours (a change to D14).
4. **An alarm that can't be set at a room's first save, or at its last leave** (found 2026-12-30 with review 4). If `setAlarm` fails at the first save although the save itself works, and the room restarts before the timer's next run asks again, the board has no alarm. The same if it is still not set at the last leave and fails there too, since no timer runs after that. The board is then kept, without limit, until a tab is next admitted, and is never deleted sooner. FR-30's last point covers something similar, writes that fail when a room nobody is in arranges its next step, through the provider's own retries (spec Q29), but not exactly this: here nothing retries. **Accepted by the user, as a case of its own: the restart on 2026-12-30, the last leave on 2027-01-01 ("Yes, accept it"); the spec is not changed.** An earlier version of this plan called it already accepted; it was not. No such failure was seen: at the write limit `setAlarm` answered while the save failed.

FR-30's alarm lost at a slot is no longer here: the user accepted it (Q7; spec Q29), and the spec names it. Nor are FR-15 at the daily write limit, FR-1 and NFR-1 for the worst case, and D9 with FR-3: the probe settled them. Spec change 3 settled the other two: FR-20 and FR-21 for a room nobody is in at the daily write limit, met by the entry's answer (D17; Q10, spec Q34), and FR-25's catch-up criterion (Q9, spec Q33). Q11's answer settled FR-20 when the room's own code fails partway through a join (D18), but for two narrow cases: a join that fails partway after removing an earlier connection of the same tab, and a call that fails after the room has answered. The user accepted both (Q12), and spec change 4 (spec Q35, approved 2026-12-29) writes them into FR-20 as exceptions, so FR-20 as amended is met in these two cases as well.

## FR coverage
Built from this plan's own sections. "Runs" are the deployed checks and measurement runs (Tools). G1 to G10 are the gaps listed below the table. Task numbers are those under "Order of work and task list".

| FR | Implemented in | Tested in | Task |
|---|---|---|---|
| FR-1 | `saved.ts` (`decodeKept`), `index.ts` (join: the reading) | `saved.test.ts`, `room.test.ts`, `strokes_test`; runs | 2, 8, 12 |
| FR-2 | `index.ts` (save; last participant removed) | `room.test.ts`; runs; G3 | 7, 9, 12 |
| FR-3 | `index.ts` (each change saved before it is forwarded, D3) | `room.test.ts` (right after an end and a removal); runs (a board drawn before the upload) | 7, 8, 12, 14 |
| FR-4 | `saved.ts` (erased parts), `index.ts` | `saved.test.ts`, `room.test.ts`, `strokes_test`; runs | 2, 7, 8, 12 |
| FR-5 | `saved.ts` (identity order, `firstIdentity`) | `saved.test.ts`, `strokes_test` | 2, 8 |
| FR-6 | `saved.ts`, `index.ts` (today's count, over the brought-back board) | `room.test.ts` (full board); runs (`002 FR-21`) | 2, 8, 12 |
| FR-7 | `index.ts` (starts and points never saved), `stroke_outbox.dart` (S1, S5) | `stroke_outbox_test`, `strokes_test`; G3 | 4, 7, 8 |
| FR-8 | `index.ts` (`life` kept), `stroke_outbox.dart` | `stroke_outbox_test`; runs (`004 FR-17`); G4, G9 | 4, 8, 12 |
| FR-9 | `index.ts` (`room.version`) | `room.test.ts` (a new version); runs; second deploy | 8, 12, 14 |
| FR-10 | `saved.ts` (format 1) | `saved.test.ts` | 2, 8 |
| FR-11 | `index.ts` (nothing written before the first save) | `room.test.ts` (a visit writes nothing; a first save that failed leaves nothing, N1); G5, G9 | 1, 7, 8, 10 |
| FR-12 | `saved.ts` (`alarmStep`, `nextSlot`), `index.ts` (alarm; D14) | `saved.test.ts`, `room.test.ts`; G10 | 2, 10, 11 |
| FR-13 | `index.ts` (today's checks, before any save) | G1 | 7 |
| FR-14 | Existing code of spec 005 (refusal for the version), unchanged; `index.ts` as FR-7 | `room_client_test` (an updated tab); second deploy; G2 | 5, 8, 14 |
| FR-15 | `index.ts` (save, D5) | `room.test.ts`, `strokes_test` | 4, 7, 9 |
| FR-16 | `board_screen.dart` | `board_screen_test`; G6 | 6 |
| FR-17 | `check-deployed.mjs`, `measure.mjs` | Runs (each joins its rooms again and checks that they are empty) | 12, 13, 14 |
| FR-18 | `index.ts`, `worker-configuration.d.ts`, `measure.mjs`, `deploy.yml`, `measure.yml` | `room.test.ts` (measurement rooms); G7 | 1, 12, 13 |
| FR-19 | `index.ts` (`saving`, `welcome.unsaved`), `room_client.dart`, `board_screen.dart` | `room.test.ts` (with the order, D9), `room_client_test`, `board_screen_test` | 1, 5, 6, 9 |
| FR-20 | `index.ts` (join: one reading, refusal, undo D18; entry D17) | `room.test.ts` | 8, 10, 11, 12 |
| FR-21 | `room_client.dart`, `board_screen.dart` | `room_client_test`, `board_screen_test` | 1, 5, 6 |
| FR-22 | `saved.ts` (`toDrop`, `atRestart`, `encodeRecord`), `logic.ts` (`TabLog`, `padAnswers`), `index.ts` (presence; a tab leaves), `stroke_outbox.dart` (start numbers) | `saved.test.ts`, `logic.test.ts`, `room.test.ts` (a return recorded late; tabs that only watched; the marks of a restart), `stroke_outbox_test`, `strokes_test`; G4, G9 | 2, 4, 7, 8, 9, 10 |
| FR-23 | `stroke_outbox.dart` (`readmit`), `room_client.dart` | `stroke_outbox_test`, `strokes_test`, `room_client_test` (a second loss); G8 | 3, 4, 5 |
| FR-24 | `saved.ts` (`firstIdentity`, D6), `index.ts` | `saved.test.ts`; G3 | 2, 8, 9 |
| FR-25 | `index.ts` (save, timer) | `room.test.ts` | 9 |
| FR-26 | `room_client.dart` | `room_client_test` | 5 |
| FR-27 | `room_client.dart`, `board_screen.dart` | `room_client_test` | 5, 6 |
| FR-28 | `board_screen.dart` | `board_screen_test` | 6 |
| FR-29 | `saved.ts` (`decodeKept`, `readVisit`, `alarmStep`), `index.ts` | `saved.test.ts`, `room.test.ts` | 2, 8, 10, 11 |
| FR-30 | `saved.ts` (`alarmStep`), `index.ts` (timer, alarm, `deleteAll()`) | `saved.test.ts`, `room.test.ts`; G10 | 2, 10 |
| FR-31 | Protocol; `logic.ts` (`savedAnswers`, `padAnswers`), `index.ts` (`ready`), `room_client.dart` (`wake`), D9 | `logic.test.ts`, `stroke_outbox_test`, `room_client_test`; G4, G10 | 1, 4, 5, 8, 10 |
| FR-32 | `stroke_outbox.dart` (`readmit`, R1 to R4) | `stroke_outbox_test`, `strokes_test` | 3, 4 |
| FR-33 | `stroke_outbox.dart` (`readmit`) | `stroke_outbox_test`, `strokes_test` | 3, 4 |
| FR-34 | `stroke_outbox.dart` (`hasUnsent`, `unsentWhole`, `takeAnswer`), `room_client.dart` | `stroke_outbox_test`, `room_client_test` (leave confirmation) | 3, 5 |
| NFR-1 | `measure.mjs`, `deploy.yml` (D13) | Runs, with `welcome.wake` as evidence | 13, 14 |
| NFR-2 | D4, D14, D15; no code of its own | Estimates; the provider's dashboard after one check run and one measurement run | 14 |
| NFR-3 | D3; `measure.mjs`, `check-deployed.mjs` | Runs | 12, 13, 14 |
| NFR-4 | `board_screen.dart` | `board_screen_test` | 6 |

**Gaps found.** Every FR and NFR has an implementation and a task. FR-13 has no test at all in "Testing strategy", and six other places lack a test that the spec's completion criteria ask for by name. They were missing from this plan, not from the spec; tasks.md names each one in the task given:
- **G1, FR-13** (task 7, `room.test.ts`): discarded, refused and ignored messages leave nothing on what is kept.
- **G2, FR-14**: a tab with unsent changes and a stroke in progress, refused after a deploy, sends none of them (task 5, `room_client_test`); the board after the reload has everything saved before and nothing of that stroke (task 8, `room.test.ts`). "An updated tab" names only part of it, and the files table names no file for FR-14, since its code already exists.
- **G3, FR-2, FR-7, FR-24 on the server** (`room.test.ts`). Task 7, read straight from storage: the last participant leaving while drawing (the ended stroke is saved) and a restart while drawing (nothing of the stroke is saved). Task 8: the same two on the board brought back; lost identities never given again over several restarts, and an old removal of one erasing nothing. Task 9: the same identities while saving fails.
- **G4, FR-8, FR-22, FR-31 on the server** (`room.test.ts`). Task 8: what a returning tab gets with the current `wake`, with an earlier one, and with no record because nothing of it was saved (replay, `first`, `saved`, the cut), after everyone left and after a restart; and no message added while people draw. Task 10: the same with a record dropped by the limits.
- **G5, FR-11** (task 7, `room.test.ts`): a room whose every stroke was erased keeps its record and no strokes.
- **G6, FR-16** (task 6, `board_screen_test`): neither new box shows while saving and reading work.
- **G7, FR-18** (task 13, `tools/measure.test.mjs`): the tool's reaction to a room that ended or is not a measurement room. The file is in the files table but not in "Testing strategy".

Added 2026-12-30 (review 7), three more criteria that had no named test:
- **G8, FR-23** (task 5, `room_client_test`): a second loss, the readmission cut off before `ready` being into a **new** room life: after the 30-day deletion, and in a room where nothing was ever saved. Each with the notice at the first loss only and at the second only. The next join still sends the first connection's `wake`, and every outcome is the one the first loss gives.
- **G9, FR-8, FR-11, FR-22** (task 8, `room.test.ts`): a tab readmitted into its own room life after every stroke was erased and then everyone left, and the same after a restart. It gets the same `life`, an empty board, and `first` and `saved` from its record.
- **G10, FR-12, FR-30, FR-31**: a tab readmitted on day 29 in a visit that can't be recorded, and again on day 31, after the deletion. Task 10 (`room.test.ts`): the visit stays unrecorded, the board is deleted on day 30, and the join of day 31 gets a new room life with no record. Task 5 (`room_client_test`): the same two readmissions seen by the tab, which sends none of the strokes it knows were applied.

## Route B (not chosen)
The probe saw no reset, so this is kept only as a record.

What changes from route A: a class `RoomStore` (in `server/src/index.ts`) with its own SQLite storage and a migration tag `v2` in `wrangler.jsonc`; `save()` becomes a call to the store, awaited, with the room's own outgoing queue (released after the answer, `saving` first if the call failed); the reading is a call that returns the entries, checked in the room; presence and the slot alarm live in the store; the room writes nothing. Tests add a store that fails by throwing and by resetting. Figures: as route A, plus about 10,200 requests (ordinary day about 50.8%) and the store's time in memory (F16). One task more than route A ("Order of work and task list"). Before approval it would have needed the user's decisions on the 50% for requests and on splitting the spec.

## Order of work and task list
Each task in full, with its files, tests and "Done when", is in `tasks.md`. Before the tasks:
1. Done: the user approved spec change 1 (`spec-change-1.md`) on 2026-12-22, spec change 2 (`spec-change-2.md`) on 2026-12-24 and spec change 3 (`spec-change-3.md`) on 2026-12-29.
2. Done: the probe ran, 2026-12-26 to 2026-12-29, and its results are in `provider-probe-results.md`. The user accepted them on 2026-12-29.
3. Done: this plan updated to route A, figures included (2026-12-29).
4. Done: the user answered Q9 and Q10, (a) for both, and this plan is updated to the spec as change 3 amends it (2026-12-29).
5. Done: the user answered Q11, (a), and this plan is updated to it (D18), with its FR coverage added (2026-12-29).
6. Done: the user answered Q12, (a), and approved spec change 4 (`spec-change-4.md`), written from it, which is applied in spec.md (2026-12-29). No design, code or task change.
7. Done: the user decided on one spec with 14 tasks, and this plan has the new list and four corrections (2026-12-30). No design change.
8. Done: the user approved this plan, accepting the possible late deletion, and `tasks.md` is written (2026-12-30). No design change.
9. Done: the user approved `tasks.md`, and tasks 1 to 4 are implemented (2026-12-30).
10. Done: the user answered Q13, (a), and this plan and `tasks.md` have the limit and the fixes of the review's nine findings (2026-12-30).
11. Done: the user answered Q14, (a), and approved spec change 5 (`spec-change-5.md`), which is applied in spec.md, task 10 in two sittings, a rare case of a late deletion and the corrections N1 to N6 (2026-12-30). Task 3 waited for the user's word ("Approve, hold task 3") and is done.

| # | Task | FRs; gaps | Leaves working |
|---|---|---|---|
| 1 | Protocol: the new fields and types, regenerated; `parseJoin` with `wake`; `savedAnswers`; the heartbeat in memory (`tick`, D4). `alarm()` stays, empty, until task 10 | FR-11, FR-18, FR-19, FR-21, FR-31 | Everything as today, with no storage alarm |
| 2 | `saved.ts` with its tests, slots and alarm steps included; `left` and `restart` in `TabLog`; the CPU timing test (F12) | FR-1, FR-4 to FR-6, FR-10, FR-12, FR-22, FR-24, FR-29, FR-30 | As today; not used yet |
| 3 | Outbox: `sent`, `starts`, `hasUnsent`; `unsentWhole` and `takeAnswer` look in `sent`; `readmit` for a room that stayed alive and for an ended room life | FR-23, FR-32 to FR-34 | As today: `RoomClient` passes "no notice at the loss" until task 5 |
| 4 | Outbox: `readmit` for a brought-back room (S1 to S5, R1 to R4), start numbers, and the extended order test | FR-7, FR-8, FR-15, FR-22, FR-23, FR-31 to FR-33 | Pure client logic complete; the new paths not used yet |
| 5 | `RoomClient`: `wake` in the join (with the join address in `main.dart`, which needs the new `Connect`), the notice at the loss, both messages' state | FR-14, FR-19, FR-21, FR-23, FR-26, FR-27, FR-31, FR-34; G2 (tab), G8, G10 (tab) | As today against today's server, which sends none of the new fields |
| 6 | Board screen: both boxes; `main.dart` passes their state | FR-16, FR-19, FR-21, FR-27, FR-28, NFR-4; G6 | Client complete |
| 7 | Room: writes each change and the drawer's record, before forwarding it; what is waiting and what is in storage; the last leave | FR-2 to FR-4, FR-7, FR-11, FR-13, FR-15, FR-22; G1, G3 (part), G5 | As today: nothing is read back |
| 8 | Room: reads at a join; identities, version, `wake`, the answers to a returning tab, with the limit of Q13 (`padAnswers`) | FR-1, FR-3 to FR-11, FR-14, FR-20, FR-22, FR-24, FR-29, FR-31; G2 (server), G3 (part), G4 (part), G9 | Boards survive everyone leaving, restarts and new versions |
| 9 | Room: failing saves, retries, `saving` and its order | FR-2, FR-15, FR-19, FR-22, FR-24, FR-25; G3 (rest) | Failed saves are shown and made up for |
| 10 | In two sittings. First: presence (a join's last step, with the marks of a restart), the records' order and limits, tabs that only watched. Then: slot alarm (from the first save on), 30-day deletion | FR-11, FR-12, FR-20, FR-22, FR-29, FR-30, FR-31; G4 (rest), G10 (server) | Boards are deleted after 30 days |
| 11 | Room and entry: refused joins (failed reads, damage, the entry's answer D17, the undo D18) | FR-12, FR-20, FR-29 | Server complete except measurement rooms |
| 12 | Measurement rooms; deployed checks (heartbeat, cross-deploy and emptying rooms included); `deploy.yml` with the secret file and the cross-deploy check | FR-1 to FR-4, FR-6, FR-8, FR-9, FR-17, FR-18, FR-20, NFR-3 | Ready to deploy |
| 13 | `measure.mjs`, `measure.yml`; the NFR-1 (b) input of `deploy.yml` | FR-17, FR-18, NFR-1, NFR-3; G7 | Ready to measure |
| 14 | Two deploys, measurements, acceptance, documents | All; by name FR-3, FR-9, FR-14, FR-17, NFR-1 to NFR-3 | Spec accepted |

**Why the client (3 to 6) comes before the room (7 to 11).** Once a room brings boards back in the same room life, a tab with today's readmission logic would lose a half-drawn stroke after a provider restart, or show a false stroke-limit notice. The other way round nothing breaks: today's server sends no `wake`, `unsaved`, `saving` or `unreadable`. The tab then joins with `wake` 0 and takes the same room life as "stayed alive" and another as "ended", which is what holds on that server.

**Not working yet between tasks.** Only on the branch, since nothing is deployed before task 14, and the common check is green after each task:
- **7 to 8.** Nothing is read back, so boards are lost as today. When a room starts, one temporary line deletes what an earlier room life left in storage, key by key with the synchronous calls, so that two room lives never mix. Task 8 replaces it with the reading.
- **7 to 9.** A failed save shows no notice, and is tried again only at the next stroke end, removal or last leave. `save()` already catches the error in task 7, so the change is still forwarded and stays in the set to write, with a test. Without that, one failed save would leave the boards different (P3).
- **8 to 10.** No room has an alarm, so no board is deleted; that also holds between task 10's two sittings. The rest of this point ends with the first of them. The records dropped from memory by today's rule stay in storage. No leaving is recorded, so every record counts as "in the room at a restart", again at each reading, since those marks are not written before task 10 either. Each only keeps things longer.
- **8 to 11.** A read that fails, or a damaged board, makes the join throw, before anything is loaded or registered. The tab keeps Connecting… or Reconnecting… and tries again, without the can't-load message. Nobody gets an empty board in place of a saved one, and nothing is overwritten.
- **8 to 12.** The deployed checks `002 FR-21` and `004 FR-17` fail in a local run (Tools).
- **10 to 11.** A join that fails partway is not undone: the tab holds its place until its connection is removed, as today. Its visit is not recorded, since that is already the join's last step.

**Where some tests go.** The tests of D17 and D18 need presence, the timer's presence write and the 30-day deletion, so they come after task 10. So does the deletion of a damaged board. The D18 case of a measurement room comes with those rooms, in task 12.

**Sizes** are the planner's judgement; no finished task has a recorded duration. After the review of 2026-12-30, **task 10 no longer fits one session**, with the tabs that only watched, the marks of a restart, the first alarm and G10 added to what it had. **It stays one task, done in two sittings** (user decision, 2026-12-30): first presence and the records, then the alarm and the deletion, each ending with the common check green. The implementer stops and reports after the first, and the task is ticked only after the second. Rejected: two tasks, 15 in all, which widens the exception for 14; leaving it to stop wherever the session ends. Tasks 2, 8, 12 and 13 are full: 8 was borderline before the limit of Q13 and G9. Tasks 4, 7 and 11 are borderline; 3, 5, 6 and 9 fit, 5 with less room than before; 14 is as long as the last task of earlier specs. If one still turns out too big for one session, that goes back to the user, since the exception is for 14.

**The ten-task limit.** The `sdd` skill asks for a split of the spec above ten tasks. The user made an exception for this spec ("The user's decisions", 2026-12-30). The limit stands for every other spec.

**Route B** (not chosen) would have one task more than route A: "the store object and its calls" apart from "the room saving through it, with its outgoing queue". The exception was given for route A only.

## Open questions

**Provider points.** The probe settled F2/F3, F4, F7, F10, F12, F16 and F19 ("What the probe showed"). Still open; none holds back any task:
- F9. Whether rolled-back rows count (PF9). It matters only while the total storage is full (D15).
- F4. The user's dashboard reading of day 1's rows written, as the second source for 1.0. At 2 rows per put every threshold is still met.
- Whether `setAlarm` at the write limit is stored. The probe left an alarm due on 2026-12-29 at 20:34:40 UTC, and the dashboard's count of alarm runs shows whether it ran. Either way D14 stands (see "Server: alarm").

**Not probed.**
- What happens at the daily limits on requests, on time in memory and on reads, and at the total storage: recorded as unknown, and the risk accepted by the user (spec Q32, change 2, 2026-12-24), so not an open question. The documentation says only that further operations "may fail with an error" (PF2, PF3) and, for the daily reads, that an object not in memory can't start (DO pricing, 2026-12-23; Q10). Nothing in this plan takes these limits to behave as the probe shows for the daily writes. In full: "The four limits the probe leaves out".
- A new connection to a room in use at the daily write limit: expected to get in, not observed ("Server: join"). It holds back nothing.
- F18 (route B only): the largest answer a call between Durable Objects can return; not in the provider facts.

**For the user.** No question is open. The user approved this plan on 2026-12-30 and accepted, with it, a deletion up to about two hours late after a day whose writes ran out ("What the spec may not get", 3). What writing `tasks.md` raised is under "Open questions" there.

Closed, as they were put, except where a correction is noted:
- Q14 (**closed: answered by the user 2026-12-30, (a), "Approve, hold task 3"**; spec Q36, change 5, approved the same day; raised 2026-12-30 by the review, finding 1). **What an answer proves in a readmission cut short.** A tab that had no notice when it lost its connection gets back in for a moment, is told that its stroke B was accepted, and loses that connection too before the board arrives. B's answer implies that the end of its earlier stroke A was applied, but not that A was saved. The spec's Definitions and its criterion on a second loss say that the second loss changes no outcome; FR-22, FR-23 and FR-34 go by what the tab "knows". They disagree only here. In every option the ordinary case is right: A's save failed, the room restarted, and A is sent again. Not so if the tab's record was dropped as well (a fourth case, added 2026-12-30, N5, after a question that named three): with (a) A is still sent again, and with (b) it is taken as erased and lost.
  - (a) The answer counts for B only. Every outcome is the one of the first loss, nothing is added to the protocol, and D9 and spec Q30 stay true. A small spec change says so (`spec-change-5.md`). Cost, in three narrow cases: if the board was deleted after 30 days meanwhile, A is sent into the new board; if the tab's record was dropped (100 others left) and someone had erased A, it shows again; and the browser asks to confirm leaving because of A.
  - (b) A counts as known applied. Those three cases follow the letter of FR-22, FR-23 and FR-34. Cost: the tab must also be told whether something was ever kept for the room and whether its record was dropped or never existed, which are the flags rejected with Q2 (b). The server would have to remember whose records it dropped, which needs a limit of its own. It also needs a larger spec change (Definitions, Q30, two criteria) and more work in tasks 1, 3, 4, 8 and 10.
  - (c) A counts as known applied only if that readmission's `welcome` said that saving works, because A was then saved. Nothing is added to the protocol. Cost: a rule more in the tab, an outcome that depends on the second loss, and a spec change to Definitions and the criterion. While saving fails, the three cases stay as in (a).
  - Recommended: (a). It is what Definitions already say and the simplest (P6). Its first two costs need a tab away for 30 days, or 100 others leaving, besides two losses in a row. The third, the browser asking, needs only the two losses; it is one question too many and loses nothing (sentence completed 2026-12-30: it left out the third).
- Q13 (**closed: answered by the user 2026-12-30, (a), "Fix all, add limit"**; `padAnswers`; no spec change; raised 2026-12-30, after task 2). **How far a join may pad a tab's record.** "Server: join" pads the record with null up to the tab's `seen`. That number comes from the client and can be up to 2^53 − 1, so a client that has drawn once could make one join freeze the room or use up its memory (P10). An honest tab can be ahead of its record, because the latest answers were not saved before a restart, and even by more than 1000: strokes made during a long failure of saving, or many starts refused on a full board. So no `seen` can be called impossible from the record alone.
  - (a) Work out directly what padding one by one would leave: the last 1000 answers up to `seen`, any kept ones among them, and null for the rest; `first` moves up to match. At most 1000 nulls are ever built. Every tab gets exactly what this plan gives it now, so FR-22, FR-23, FR-31, FR-32 and the tables don't change.
  - (b) If `seen` is more than 1000 ahead, move `first` to `seen` and keep no answers. Simpler, but the tab would take all its earlier strokes as saved (FR-22) and not send again those that were not: an honest tab would lose work.
  - (c) If `seen` is more than 1000 ahead, refuse the join. An honest tab would be kept out until it reloads, and lose what it had not sent.
  - (d) If `seen` is more than 1000 ahead, treat the tab as having no record. An honest tab could send again a stroke that was saved and then erased, although FR-22 promises it a record.
  - Recommended: (a). No spec change; a pure function in `logic.ts` with its tests, and one room test, in task 8.
- Q12 (**closed: answered by the user 2026-12-29, (a), "Accept both"**; spec Q35, change 4, approved 2026-12-29; raised 2026-12-29 while working Q11's answer through). **What is left of FR-20's "change nothing that is kept" and "not a visit".** Two narrow cases stay after D18. (1) A tab reconnects, its new join removes its earlier connection, and then the join fails partway: the earlier connection's stroke stays ended and saved, and its leaving is recorded. The server would have recorded the same within 30 seconds of the drop. (2) The room admits the tab, but its answer never reaches the entry, which then tells the tab that the board can't be loaded: the visit is recorded, so the board can be kept up to 30 days longer, and an unused connection stays in the room for up to 30 seconds. Whether (2) can happen is not in the provider facts. (a) Accept both; one sentence in FR-20 says so, a small spec change. (b) Close (2) as well, by recording the visit only once the tab is heard from: more code, and a real visit that ends before that would not count, against FR-12's "however briefly". (1) can't be closed without sending the tab a stroke's end before it is saved, which D3 and D9 rule out. Recommended: (a). It changes no code and no task, so it can be answered together with the plan's approval.
- Q11 (**closed: answered by the user 2026-12-29, (a), "Close the gap"**; D18; no spec change; raised 2026-12-29 by spec change 3). **A room whose join fails halfway.** FR-20 now says that an attempt the room can't answer changes nothing that is kept and is not a visit. If the room can't start, that holds. But the join above registers the tab and records the visit before it sends the board. If its code failed after that, the entry would answer `unreadable` although the visit was recorded, and the tab would count as a participant until the timer drops it. No cause for such a failure is known; it would take an unexpected error in the room's code. (a) If anything fails after the tab is registered, the join takes it out again, and it writes what is pending as its last step; one more test. (b) Leave it, as a narrow gap in FR-20: the effect is a board kept up to 30 days longer. Recommended: (a). It is a few lines, and meets FR-20 as approved. Working it through left the two cases in Q12.
- Q9 (**closed: answered by the user 2026-12-29, (a)**; spec Q33, change 3, approved 2026-12-29). **FR-25's "applied while the catch-up save is running".** In route A a save is one uninterrupted step, so no stroke end or removal can be applied while it runs: the completion criterion "a stroke end and a removal applied while the catch-up save is running" and its edge case can't be staged. (a) Test instead that a stroke end and a removal handled right after a catch-up are saved by their own save, with the notice up until then: a spec change to that criterion, in the same way as Q2. (b) Keep the criterion and stage it on the pure functions only. Recommended: (a). It changes no outcome. "Until then" is made precise in the spec: until everything applied so far is saved (Testing).
- Q10 (**closed: answered by the user 2026-12-29, (a)**; spec Q34, change 3, approved 2026-12-29). **Opening a room nobody is in once the day's writes are used up.** The probe confirmed what the documentation says since 2026-12-23: the room's object can't start until the limit lifts. This includes new boards, and rooms that restart meanwhile. FR-20 already asks that the tab be told why, "for any other reason" included, but the spec's edge cases expect only saves to fail at this limit. (a) The Worker's entry answers `unreadable` in the room's place (D17), so the tab shows the can't-load message and gets in by itself later; the spec gains the edge case. When a room fails to answer for another reason, the tab shows the same message until its next attempt. (b) No message: the tab shows only Connecting… or Reconnecting…, and FR-20 gets an exception. Recommended: (a). It should also cover the daily limit on reads, if the error arrives in the same way, which is not known (spec Q32).
