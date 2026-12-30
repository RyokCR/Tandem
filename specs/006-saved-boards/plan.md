# Plan 006 — Saved boards
Implements: `specs/006-saved-boards/spec.md` (approved 2026-12-22; amended by change 1, Q28 to Q31, `spec-change-1.md`, approved by the user 2026-12-22, and by change 2, Q32, `spec-change-2.md`, approved by the user 2026-12-24).
Status: draft (fourth draft, 2026-12-29). **Route A**: the probe ran from 2026-12-26 to 2026-12-29 and conditions A1 to A7 hold (`provider-probe-results.md`). The user accepted the limit test's results on 2026-12-29, and this draft is updated from them ("What the probe showed"). The user answered Q9 and Q10 on 2026-12-29, (a) for both. Before approval: spec change 3, which records them, written and approved by the user. tasks.md is not written yet.

Builds on the code and plans of specs 001 to 005 (decisions cited as 001-Dx … 005-Dx). Toolchain unchanged (Flutter 3.44.2, Node 24). No new dependency.

**Provider facts.** `specs/006-saved-boards/provider-facts.md` (checked against Cloudflare's documentation on 2026-12-22) answers F1 to F14. This plan cites it as **PF n** (its section n), with the page and that page's date wherever a figure or a decision relies on it. Where it says "not documented", this plan treats the point as unknown and fills nothing in from memory, unless the probe observed it (spec Q28; `provider-probe-results.md`, cited as **the probe**). What happens at the four free plan limits it leaves out stays unknown, an accepted risk (spec Q32; "The four limits the probe leaves out"). Figures are arithmetic estimates, not measurements, unless a measurement is cited.

## The user's decisions (2026-12-22)
Answers to this plan's questions of the second draft, all option (a). Those that change the spec are spec change 1 (spec Q28 to Q31).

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

On 2026-12-24 the user also decided how the probe runs (no spec change): over three days, in GitHub Actions from a separate private repository, `tandem-probe`, instead of on the user's computer. See "The probe and the routes", "How the probe runs".

The same day the user accepted, as **spec change 2 (Q32)**, that the probe tests the daily writes only: what happens at the daily limits on requests, on time in memory and on reads, and at the total storage, stays unknown until the live site reaches one. No FR changes. See "The four limits the probe leaves out".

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
Approving this plan approves the following.

1. **Saved format 1** (new data format, P7; D1, D2): the keys and values under Storage. It is recorded in MEMORY.md with the first build that has it.
2. **Protocol change** (P7; D8): the join gains an optional `wake`; `welcome` gains `wake`, `unsaved`, `measure`; `ready` gains `first`, `saved`; new server messages `saving` and `unreadable`. Regenerated `lib/protocol.g.dart` and `server/src/protocol.ts`.
3. **The 10-second heartbeat in a timer in memory** (D4; decided, Q1).
4. **Storage alarms at each room's daily slot** between 00:05 and 01:00 UTC (D14).
5. **New files**: `server/src/saved.ts`, `server/test/saved.test.ts`, `server/test/saved-cpu.test.ts` (D16). No new file on the client.
6. **A secret, `MEASURE_SECRET`** (P11; D12; decided, Q3), in GitHub's repository secrets and Cloudflare's secret store, never in the repository. The user creates it.
7. **Workflow changes** (decided, Q3, Q5): `deploy.yml` passes the secret with `--secrets-file`, draws a room before the upload, and gains an optional input for NFR-1 (b) (D13). `measure.yml` passes the secret.
8. **Deployed acceptance from the branch**, with two deploys and one or two measurement runs, each only with the user's explicit yes for it. Each deploy refuses every open tab.
9. **The Worker's entry answers `unreadable`** when a room's object can't start (D17; decided, Q10).

Already decided before approval, not approved by it: **the probe** (Q6; how it runs, 2026-12-24), outside this repository, in a separate private GitHub repository `tandem-probe` run by GitHub Actions, on the separate account, each deploy there and its deletion only by a workflow run the user starts by hand (`probe.md`). Its results are in `provider-probe-results.md`. They point to route A, so this plan needs no second class, no migration and no eleventh task.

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
| `s<identity>` | `{"l":<line length>,"r":"<erased parts>","s":<start>}`: the stroke's ready-to-send `start` with every point, embedded as JSON (not as an escaped string), its line length, and its erased parts in spec 005's compact `parts` form (`encodeRuns`, at most about 191 bytes) | Stroke's end; partial removal. Deleted by a whole removal | FR-1 to FR-6 |
| `t<tab key>` | `{ first, answers, cut, left, restart }`: up to 1000 answers (identity, or null for refused or not saved); the last cut; `left` null while in the room, else when it left; `restart` true if it left by a restart | With the tab's finished strokes, its first applied removal, its leaving and return | FR-22, FR-31 |

- **One write per change.** A stroke's end writes `s…` and its drawer's `t…` in one transaction, so the board and the record always match (FR-15, FR-22). A removal writes one row per stroke it touches, plus the tab's record the first time.
- **Encoded once.** A stroke's value is built at its end and kept in memory; a partial removal rebuilds it. A catch-up writes the kept strings, so saving a full board does not encode it again (D16; F12).
- **What is dirty.** The room keeps the set of strokes and records not yet written. `save()` always writes the whole set in one transaction. While saving works that is one change; after a failure it is everything missed, which is FR-25. A failed transaction leaves storage as it was (FR-15; PF5).
- **Presence** (`visit`, `left`, `restart`) is a separate write with its own pending flag. If it fails, no notice shows and the timer retries it (FR-22, FR-30). A successful `save()` includes it.
- **An unfinished or unsaved stroke** is written as null in the record: to a returning tab it was never saved (S1, S5).
- **Nothing kept.** Until the first successful `save()`, nothing is written, not even an alarm, so a room that is only visited leaves no storage at all (FR-11; PF11, Access storage, 2026-11-18: "If you never write … (including setting alarms), then storage remains empty"). The first save adds `room` and `visit` in the same transaction (FR-30).
- **After a deploy** `room.version` differs from the running version: the old records are ignored at once, and the first successful write deletes them and updates `room` (FR-9). The number `life` stays, because no tab crosses a deploy (spec 005 FR-32); the room life's name is the pair (life, version).
- **Deletion** is `deleteAll()`: deleting keys one by one leaves metadata, and `deleteAll()` is the only way to remove all storage. It is atomic and, at this project's `compatibility_date` 2026-06-01, also deletes the alarm (PF11; Access storage, 2026-11-18; SQLite storage API, 2026-12-22).

**Damage and newer formats (FR-29).** At a reading every value is checked: known key, valid JSON, right fields, colors, widths, point counts and ranges as `logic.ts` accepts them (P10), the erased parts through `parseParts`, identity equal to the key, runs in canonical form, `room` and `visit` present when anything else is. A failure, or `format` above 1, makes the room unreadable: nobody is admitted and nothing is written. This is remembered in memory, so attempts that keep the object in memory do not read it all again. Limit: a stroke row that is missing altogether is not noticed. Noticing it needs a count rewritten at every change (about 10,000 more rows on an ordinary day); not proposed, since the storage is transactional.

## Protocol (P7)
| Message | Direction | Fields | Meaning | FR |
|---|---|---|---|---|
| join `?tab&conn&seen[&wake]&v` | client → server | `wake`: the number of the tab's last full connection, 0 or absent = none | Optional on purpose: a spec 005 tab joins without it and must still be answered `outdated`, not 400 (spec 005 FR-33) | FR-9, FR-31 |
| `welcome` | server → joiner | + `wake` (keyed), `unsaved`, `measure` (true only) | `wake`: random, new at each start and each reading. `unsaved`: saving fails now. `measure`: a measurement room | FR-18, FR-19, FR-26, FR-31, NFR-1 |
| `accepted`/`refused` replayed | server → joiner | as today | Only when the tab's `wake` is the current one, or it has none | FR-8 |
| `ready` | server → keyed joiner | + `first`, `saved` when the tab's `wake` is an earlier one | `saved[i]`: the identity under which the tab's start number `first + i` was saved, −1 if it was not. Both absent: no record. `stroke`, `count`: the cut, as today | FR-23, FR-31, FR-32 |
| `saving` | server → everyone in the room | `unsaved` | Saving started to fail (true) or the board is saved again (false) | FR-19 |
| `unreadable` | server → refused joiner | — | What is kept can't be read; then closed. Not a participant | FR-20, FR-21 |

`ready` is at most about 17 KB (1000 identities of 16 digits). No message is added while people draw (FR-31).

## Files and responsibilities
New files in bold. Route A; route B's differences are under "Route B".

| File | Responsibility | FR |
|---|---|---|
| `protocol/messages.schema.json`, `lib/protocol.g.dart`, `server/src/protocol.ts` | The fields and types above | P7 |
| **`server/src/saved.ts`** | Pure: encode, decode and check what is kept; order and limits of the records; daily slots and what the alarm does; first identity | FR-3 to FR-6, FR-10, FR-12, FR-13, FR-22, FR-24, FR-29, FR-30 |
| `server/src/logic.ts` | `parseJoin` with optional `wake`; `savedAnswers`; `TabLog` gains `left`, `restart` | FR-22, FR-31 |
| `server/src/index.ts` | Reading, saving, retries, presence, slot alarm, in-memory heartbeat, measurement rooms, new messages | FR-1 to FR-3, FR-7 to FR-9, FR-11 to FR-13, FR-15, FR-18 to FR-20, FR-22, FR-24, FR-25, FR-29 to FR-31 |
| `worker-configuration.d.ts` | `Env.MEASURE_SECRET` (optional) | FR-18 |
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
- `encodeStroke(s): string`, `encodeRecord(log, saved: (id: number) => boolean): string`, `encodeRoom(life, version): string`, `encodeVisit(here, atMs): string` — the format above.
- `readVisit(value: unknown): Visit | null` — null when it can't be read. FR-29.
- `firstIdentity(kept: Kept, nowMs: number): number` — `max(highest identity kept + 1, nowMs * 1000)`. FR-24.
- `atRestart(records, nowMs): records` — a record still marked in the room is marked `restart`, left at `nowMs`. FR-22.
- `toDrop(records, here: Set<string>, nowMs): string[]` — the records over the limits, longest gone first: at most 100 that left, plus at most 100 with `restart` whose 10 minutes are not over. FR-22.
- `slotMinute(objectId: string): number` — 5 to 59, from a hash of the object's ID: the room's minute after 00:00 UTC. D14.
- `nextSlot(nowMs, minute): number` — the first instant at or after `nowMs` whose UTC time of day is 00:`minute`:00. D14.
- `alarmStep(visit: Visit | null | "nothing", occupied: boolean, nowMs, minute): { do: "nothing" | "delete" | "recordLeft" | "wipe"; nextMs: number | null; onFailureMs: number | null }` — the table under "Server: alarm". FR-12, FR-29, FR-30.
- `BOARD_KEPT_MS` (30 days), `RESTART_GRACE_MS` (10 min), `RETRY_MS` (60 s), `DAY_MS`.

`server/src/logic.ts`:
- `parseJoin(search)` — as today, plus an optional `wake` (0 to 2^53 − 1) with `tab`; 0 when absent.
- `savedAnswers(log: TabLog): { first: number; saved: number[] }` — for `ready`. FR-31.

`lib/stroke_outbox.dart`:
- `StrokeOutbox` gains `sent` (what had been sent on the last full connection and is not known applied, kept apart from `queue` until the next `ready`) and `starts` (the own strokes whose starts went out since the last full connection began, in order, with the number of the first).
- `lostConnection(o)` — in-flight items go to `sent`. A second loss before `ready` changes nothing in it.
- `readmit(visible, incoming, o, {required Returned returned, required bool noticeAtLoss, …})` — `Returned` is one of: stayed alive; brought back, with `first`, `saved` and the cut; brought back without a record; room life ended.
- `hasUnsent(o)` — queued, held or in `sent`. FR-34.

## Algorithms

### Server: join
```
join(request):
  if nothing is loaded:
    entries = read everything kept                      # synchronous: no other join can run meanwhile (FR-20)
    if the read threw, or decodeKept is "unreadable":
      send unreadable, close; not a participant; write nothing; return
    if "nothing": a new room life, identities from 0; measure = the join carries the secret (FR-18)
    else: fill strokes, records (atRestart), life; nextStroke = firstIdentity(kept, now)
          presence pending: visit here; alarm pending: nextSlot(now)   # D14: restart detection within 24 h; re-arms a lost alarm (FR-30, last point)
    wake = a new random number; failing = false (FR-15)
  full check and earlier connections of the tab, as today
  register; start the in-memory timer if it is not running
  if something is kept: the tab's return pending; try to write what is pending (presence, then alarm)
  welcome { …, wake, unsaved: failing, measure? }
  tab's wake is 0 or the current one: replay as today
  else: pad the tab's log with null up to its `seen`, no replay
  the board; ready { cut?, first?, saved? }
```
A record created by a join with an earlier `wake` stays marked "no record" until that tab's first new start, so a readmission cut short before `ready` gives the same answer the next time (Definitions: last full connection).

The join no longer waits for `setAlarm` (today it does), so a join to a room in use needs no storage to succeed, even when the daily writes are used up (Q1; FR-11, FR-18). A join to a room nobody is in does need it, and then fails: if the object is still in memory its read throws (the probe: reads fail too), and if it is not, it can't start (next section). A read that throws is not remembered as damage, so the next attempt reads again. Whether joins succeed at the daily limits on requests and on time in memory is unknown (spec Q32).

### Server: entry, when the room's object can't start (D17; Q10)
```
entry(request):                                         # after today's checks: path, room ID, upgrade, join, version
  try: return the room's answer
  catch: accept a WebSocket here, send unreadable, close; log the error
```
Once the day's writes are used up, a room that is not in memory can't start (the probe, start checks), so its own code never runs and it can't send `unreadable`. The call to it fails in the entry with an error the entry can catch, also observed. The entry already answers `outdated` in this way. The tab then does what it does for any `unreadable`: it shows the can't-load message and keeps trying (FR-20, FR-21).

### Server: save
```
save():                                                 # after a stroke's end, once per erase message, at a retry, at the last leave
  if measure: return
  try: transactionSync(write dirty strokes and records; first save: room + visit; pending presence and housekeeping)
       clear what was written
       if failing: failing = false; send saving { unsaved: false } to everyone
       if this was the first save: alarm pending: nextSlot(now)      # outside the transaction (D16)
  catch: if not failing: failing = true; send saving { unsaved: true } to everyone
```
Order for each change: apply in memory, `save()`, then forward `end` or `erase`. Starts and points never call it (FR-25). The provider pauses outgoing network messages until earlier writes are confirmed flushed (PF7; SQLite storage API, 2026-12-22). WebSocket sends are not named there, only "outgoing network messages" in general (PF7; Rules of DOs, 2026-11-28, names responses and fetch requests). The probe observed it (F7): a message after a write arrives about 8 ms later than one without a write, or than one after a write it does not wait for.

**What this order guarantees (D9; Q2, spec Q30).** The server sends `saving` before any later message on every connection. A tab learns that a change was applied only from a later message. So **a tab without the notice that knows a change was applied knows it was saved.** The client logic relies on this, and the tests check it instead of staging the states it rules out (Testing). It needs the output gate to hold WebSocket sends, which the probe observed (F7). What happens to a held message when its write then fails was not observed; the documentation says that it is discarded (PF7).

### Server: timer in memory, every 10 s while anyone is in the room (D4; Q1)
```
tick(now): remove silent participants, ping the others, as alarm() does today
           if failing and the last try was 50 s ago or more: save()
           else if presence, a dropped record or the alarm is pending, at most once every 50 s: write it
```

### Server: last participant removed
Finish and save the stroke in progress (or, while failing, one last full `save()`); then write presence (`visit` left at now, the tab's `left`) and, if that worked, set the alarm to `nextSlot(now + 30 days)`; clear the memory. If the presence write fails, the pending alarm (at most 24 h away, set at the reading) finds the leave unrecorded and records it (FR-30). Clearing memory always means that every later join really reads storage (FR-1, NFR-1).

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

- **FR-12's 24 hours.** A recorded leave at `L`: deletion at the first slot after `L + 30 days`, less than 24 h after it. A restart at `r` nobody returned from: the pending alarm is at the first slot after `r` (set at the reading, or by the previous slot run while in use), so it is found at `S ≤ r + 24 h`; the deletion is at `S + 30 days`, between 0 and 24 h after `r + 30 days`. Never sooner.
- Deleting is one synchronous step against joins, and `deleteAll()` is atomic (PF11), so a join comes wholly before it (the visit counts) or wholly after it (an empty board) (FR-30).
- **Re-arming.** A failed `setAlarm` while the room is in memory is retried by the timer. Every reading at an admission sets the alarm again (FR-30, last point). So an alarm is lost only if `setAlarm` fails at the slot and through all 6 of the provider's retries; the board is then kept until a tab is next admitted, never deleted sooner. **Accepted by the user (Q7; spec Q29, FR-30's last point).**
- **Alarms can run late** (the probe). At the daily write limit, alarms of objects not in memory did not run while the limit was in force. They ran once it lifted, 53 to 109 minutes after they were due, and none was lost. The limit itself lifted between 00:01 and 00:45 UTC, not at 00:00, so a slot can fall while it is still in force. Nothing here depends on an alarm being on time: each run works from the time it runs at, so it never deletes sooner. After such a day a deletion can be late by as much as the alarm was, which FR-30 allows when writes fail.
- **`setAlarm` at the limit** answered without an error; whether the alarm was stored is being checked (Open questions). If it was not, a room in use at its slot could lose its next alarm without knowing. The next recorded leave sets it again, so only a restart that nobody returns from is left: FR-30's accepted case.
- Whether alarms run, and `setAlarm` and `deleteAll()` work, at the other four limits is unknown (spec Q32); the daily ones are reset at about the slot's time, the total storage is not.

### Client: a readmission
```
at a loss on a full connection:   noticeAtLoss = the notice shows now; in-flight items → sent
at a loss before `ready`:         neither changes; life and wake stay those of the last full connection
at welcome:                       the notice shows exactly if `unsaved`
at ready:                         returned = same life and same wake → stayed alive: sent goes back in front of queue; readmit as today
                                  same life, other wake → brought back; other life → room life ended
                                  then life and wake become this connection's
```
**Brought back** (FR-23). For each own stroke not known applied: `saved` gives its identity or none. With no record, a numbered stroke counts as saved if it is on the room's board, with the points it has there.

| Row | Condition | What `readmit` does |
|---|---|---|
| S1, S5 without notice | Not saved | Number cleared, sent whole by the path spec 004 FR-17 uses today; what the board shows erased becomes a held removal; nothing left → never sent (FR-33) |
| S5 with notice | Its end is in `sent`, not saved | Stroke, items and removals dropped (FR-34) |
| S2, S4 without notice | Saved, and it is the cut | Today's cut path: the rest becomes a second stroke, each part keeping what was erased of it |
| S4 with notice | As above, its end in `sent` | The rest is dropped; the first part keeps only what R2 says |
| S3 | Saved, not the cut | Shown from the room's board; held removals get its identity |
| Known applied | Not in `sent`, not queued | Shown exactly as the room's board has it: on it, or erased (Q27), or lost with the notice |

| Row | What `readmit` does |
|---|---|
| R1 | Dropped: its stroke is not on the room's board |
| R2 | Queued and held removals: sent, reduced by what the room's board already shows erased |
| R3 | In `sent`, all of it erased on the room's board: dropped |
| R4 without notice | In `sent`: joined with the later one, reduced as R2 |
| R4 with notice | In `sent`: dropped. A later queued one goes alone; if nothing of the stroke is left on the tab's board, it becomes a whole removal |

**Room life ended**: as "brought back" with nothing saved, every removal dropped, and strokes known applied gone.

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
| An object that is not in memory can't start, new or not | A room nobody is in can't be opened, and a room that restarts can't come back, until the limit lifts: D17, Q10 |
| The limit took hold after about 22.7 million rows, not 100,000, and lifted between 00:01 and 00:45 UTC | Nothing here relies on either moment. The notice can stay past 00:00 UTC; the retries go on until one works (FR-25) |
| Alarms due at the limit ran 53 to 109 minutes late, none lost | D14 stands |
| Messages wait for the write before them (A3); the timer fires for 35 minutes (A5); 5,000 puts fit in one transaction (A7) | D9, D4 and D5 stand |
| About 410 ms of CPU in one invocation succeeds (A4) | A worst-case board can be brought back |
| 1.0 row per put, overwrite and delete; `deleteAll()` writes 0 rows and reads one per key (A6) | The estimates below |
| Idle objects are not counted as time in memory | A waiting tab costs no time in memory |
| An object seems to have stayed in memory for about 1 h 40 min with a connection that broke without a close | The timer has to drop silent participants, as it does today (D4) |

Not settled: F9, whether rolled-back rows count. It decides nothing at the daily write limit (D15).

**What is documented.**
- At any of the Free plan's limits: "If you exceed any one of the free tier limits, further operations on your Durable Objects may fail with an error." Which operations, and how they fail, is not documented (PF2, PF3; DO pricing, 2026-12-11).
- At the daily limits on rows written and rows read, since 2026-12-23: an object that is not in memory "cannot start until the limits reset", and requests that need to start one fail (DO pricing, 2026-12-23; `provider-probe-results.md`, X-1). So a room nobody is in can't be opened until 00:00 UTC, on route A or B. What happens to an object already running is not documented; the probe observed it for the daily writes.
- When one object's storage is full, writes throw a catchable `SQLITE_FULL`, and reads and deletes still work (PF2, PF3; DO limits, 2026-12-22). At 1 GB or 10 GB per object (PF14), a room here never gets there. This is not the 5 GB total, and nothing says that the total behaves the same way.
- A write that fails to flush resets the object: "the system will reset the Object, discard all outgoing messages, and respond to any clients with errors instead" (PF3, PF7; SQLite storage API, 2026-12-22, option `allowUnconfirmed`). The documentation does not tie this to quota limits.

**The four limits the probe leaves out** (NFR-2, second bullet; spec Q32). The documentation's only statement about being over the limit is the general sentence above and, for the daily reads, that an object not in memory can't start. It does not say which operations fail, whether only those of the kind whose limit is reached, whether the error reaches the code, or whether the object is reset (PF2, PF3). What follows is what else it says of each, and what is recorded as unknown:

| Limit | What else is documented | Unknown (accepted risk) |
|---|---|---|
| Daily requests, 100,000 | HTTP requests, RPC sessions, WebSocket messages and alarm runs count (PF1; DO pricing, 2026-12-11). Resets at 00:00 UTC (PF, Sources) | Whether rooms in use keep running and their messages still arrive; whether joins succeed; whether alarms run |
| Daily time in memory, 13,000 GB-s | An object with an accepted standard WebSocket is charged for as long as it is connected (PF10; DO pricing, 2026-12-11). Resets at 00:00 UTC | Whether rooms in use are stopped or their WebSockets closed; whether joins succeed; whether alarms run |
| Daily reads, 5 million rows | Key-value reads are billed as rows read (PF4; DO pricing, 2026-12-11). Resets at 00:00 UTC. An object not in memory can't start until then (DO pricing, 2026-12-23) | For an object already running: whether a read throws an error the room can catch and answer with `unreadable` (FR-20, FR-21), or the object is reset; whether anything other than reads fails |
| Total storage, 5 GB | An account total (PF14; DO limits, 2026-12-22). `deleteAll()` removes an object's storage (PF11; Access storage, 2026-11-18); once data is removed, the object "will be cleaned up automatically by the system", with no timing given (PF11; DO pricing, 2026-12-11) | Whether a write throws a catchable error or resets the object; whether reads, `setAlarm` and `deleteAll()` still work; when freed space counts |

- **What the plan does about it.** Nothing here assumes that these limits behave as the probe shows for the daily writes. If a save or a read fails there with an error the code can catch, FR-15, FR-19 to FR-21 and FR-25 are met as designed, and the tests pin that with failures made on demand.
- **Two consequences the user accepted with change 2** (2026-12-24). (1) Full total storage might not clear by itself: the 30-day deletions are what frees space, and whether deleting works then, or frees space at once, is not documented. (2) If the provider stops a room at one of these limits instead of returning an error, the not-saved notice or the can't-load message might never show.
- These unknowns choose no route and do not hold back this plan's approval (NFR-2: "no observation is required").

**What route A does under each possible behaviour** of a write over the daily limit on writes:

| Behaviour (none documented; the probe observed (i)) | Route A |
|---|---|
| **(i), observed.** The write throws inside `transactionSync`, the code catches it, and the object keeps running with its WebSockets open | **FR-15 holds**: rolled back (PF5), the notice shows, the room goes on, retries follow |
| (ii) The write seems to succeed and its flush fails: the object is reset | **FR-15 does not hold.** Every save, and every presence write at a join, resets the room: everyone shows Reconnecting, and the `saving` message is discarded with the rest, so nobody gets the notice. Each readmission reads the board again; tabs without the notice send their change again (S5); it is applied, its save resets the room again. Saved rooms are unusable until 00:00 UTC. A room that was never saved also resets at its first save |
| (iii) Both: a catchable error, and a reset anyway | As (ii) |

Reads that fail with an error the code can catch are FR-20 in every case. If a failed read also reset the object (not documented either), the tab would keep retrying without the can't-load message (FR-21 not met; FR-20 still met). While the daily writes are used up, the probe saw reads throw a catchable error with no reset; at the daily limit on reads this stays unknown (spec Q32). If the room's object can't start at all, the entry answers for it (D17; Q10).

**Route B: a storage object per room** (not chosen: the probe saw no reset), the one design that holds under (ii) and (iii). A second Durable Object class, `RoomStore`, one per room, holds everything kept, the presence and the 30-day alarm. The room object never writes its own storage, not even an alarm, so the documented reset, which concerns writes, can never touch it or its connections. The room calls its store for each save and for the reading, and holds its own outgoing messages in order behind each pending call. When the store fails, whether it throws or is reset, its caller gets an error ("respond to any clients with errors", PF3), so **the room still learns that the save failed**: it sends `saving { unsaved: true }` first, then releases what it held. D9 then holds by construction, without F7. Durability before forwarding rests on the store's *response* being held until its write is flushed, and responses are named (PF7; Rules of DOs, 2026-11-28).
- **Requests**: one call per stroke end, per erase message, per presence write and per reading: about 10,200 more on an ordinary day. **About 50.8%, over NFR-2's 50%**, under the accepted assumptions (Q4).
- **Time in memory**: the store of a room in use gets a call every few seconds, so it stays in memory about as long as the room. If an idle object counts toward the daily in-memory limit until evicted (F16), the ordinary day goes from about 71% to about 142% of that limit, beyond the limit itself. If not, about +0%.
- **Latency**: one call between objects before each forward. Measured with NFR-3 (spec 005 NFR-1 measured 86 ms p95 against 250 ms).
- **The reading crosses a call**: up to about 7.2 MB; the size limit of such a call is not in the provider facts (F18).
- **Code**: a second class and a migration tag in `wrangler.jsonc`; saves become asynchronous, so the room queues its outgoing messages. **11 tasks**, over the limit of 10.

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
- **Route B**, when A1 or A2 fails by a reset (behaviour (ii) or (iii)), idle objects are not billed for time in memory (F16), and A4 and A5 hold, whatever else fails or is not settled (reported with it): an observed reset rules out route A by itself. Route B still needs two decisions from the user before approval: NFR-2's 50% for requests (about 50.8%: a spec change, or fewer requests) and splitting the spec (11 tasks).
- **Back to the user**, with the observations, in every other case. With a reset in A1 or A2: idle objects billed (no design here meets FR-15 within NFR-2), or F16, A4 or A5 failing or not settled. Without one: any of A1 to A7 failing or not settled, or any operation tried at the limit "not settled". What a failure means: A3 contradicted, spec Q30's proof fails (route B is then the option to put); A4, 10 ms: a worst-case board can't be brought back (ways out: reading in slices over several invocations, or cheaper checks, which weakens FR-29); A5, spec Q31 rests on it; A6, rows written over 50% on the ordinary day; A7, whether the catch-up can stay all-or-nothing some other way (FR-15, FR-25).

## Decisions
| # | Decision | Why | Rejected |
|---|---|---|---|
| D1 | Key-value calls of the room's own SQLite storage, one row per stroke and one per tab | Fewest rows per change, no schema, synchronous; every value far under the 8 MB limit (PF6; DO limits, 2026-12-22) | SQL tables: every index update counts as an extra row (PF4; SQLite storage API, 2026-12-22), and nothing needs queries. One value for the whole board: up to about 7 MB rewritten per change, close to the 8 MB limit, and its encoding at every change costs CPU (F12). One log row per change: grows for ever and is slower to read back |
| D2 | `visit` separate from `room`, with a shape that never changes | FR-12 must work for damaged and newer boards | One header row: damage to it would stop the deletion |
| D3 | Apply, save, then forward; all in one synchronous step | A stroke others saw finished is on the saved board; the guarantee behind D9 | Forward first: a restart could take back what others had seen, and tabs could know a change applied before knowing its save failed. Saving a little later in batches: breaks FR-3 right after a change |
| D4 | Heartbeat and retries on a timer in memory (user decision, Q1; spec Q31) | The 10-second alarm costs one row written and one request at each run (PF1; DO pricing, 2026-12-11): 7,200 of each on an ordinary day. A join today waits for `setAlarm`; if that fails at a limit (not documented, PF2), joins fail. With the timer, a room in use needs no storage to keep going. Relies on timers firing while standard WebSockets are open (F10): the probe showed it, and a new deployed check does too | Keep the 10-second alarm (Q1 (b), rejected by the user) |
| D5 | After a failure, everything missed in one transaction | FR-15: what was missed is on the brought-back board only once all of it is saved | One change at a time: leaves part of it saved |
| D6 | Identities after a reading start at the time in ms × 1000 | FR-24 with no writes, also while saving fails. 16 digits, below 2^53; it would need 1000 starts per ms to be overtaken | Reserving blocks of identities in storage: writes that can fail. A saved counter: +1 row per stroke start |
| D7 | Memory cleared at the last leave | Every bring-back takes one path, tested by every test; evidence for NFR-1 | Keeping the board in memory for a quick return: two paths, and no evidence |
| D8 | The tab sends `wake`; the server answers in `ready` | One extra message field, only at readmissions. The tab knows its last full connection, the server does not | The server deciding from its own memory: wrong after a readmission cut short. Replaying `refused` for unsaved strokes: the tab would drop them |
| D9 | The reasons in FR-31 are derived by the tab; the states D3 rules out are checked, not staged (user decision, Q2; spec Q30) | See "Server: save". No flag, no clock, less to go wrong (P6). Rests on D3 and on the output gate holding WebSocket sends (F7), which the probe observed | A `dropped` flag kept in storage, a `kept` field in `welcome` and a 30-day clock in the tab, tested on the pure functions only (Q2 (b), rejected by the user): about 30 lines whose result differs only in states the server can't produce |
| D10 | `wake` is optional in the join | A spec 005 tab must get `outdated`, not an error it retries for ever | Required, as `v` was in spec 005 |
| D11 | Every value checked at a reading; damage remembered in memory | P10, FR-29; a waiting tab would otherwise read about 700 rows at each attempt | Trusting the format number alone |
| D12 | The measurement secret travels as a cookie on the join, compared in constant time; set by the deploy workflow from GitHub's secrets with `--secrets-file` (user decision, Q3) | Browsers and the raw test client can both send it, and neither the app nor any address changes (FR-18). The workflow sets it in the same deploy, and later deploys keep it (PF13) | A query field: ends up in addresses and logs. A room-ID marker: rejected in the spec (Q11). Setting it by hand with wrangler or the dashboard (Q3 (b), rejected by the user): a change outside the workflow |
| D13 | NFR-1 (b) is measured inside the deploy run, through an optional input (user decision, Q5) | Its joins must be the first after the upload, from the same runner | A separate run after the deploy: anything that opened the rooms first would spoil it |
| D14 | Storage alarms only at the room's daily slot, 00:MM UTC with MM from 5 to 59 by the object's ID; act first, then set the one next alarm; a failed `setAlarm` throws so the provider retries; every reading and the timer set it again. The residual lost alarm is accepted (user decision, Q7; spec Q29, FR-30's last point) | An alarm that keeps failing is not run again until `setAlarm` is called (PF8; Alarms, 2026-12-22). Alarms are due just after the documented reset (PF2: 00:00 UTC). The probe saw the limit still in force at 00:01 and gone by 00:45, and alarms due meanwhile run late, not lost, for rooms not in memory. A full total storage does not reset; whether `setAlarm` fails then is unknown (spec Q32), and if it does, the accepted residual case applies. Spreading over 55 minutes spreads the deletions' writes. FR-12's 24 h hold for leaves and restarts (Algorithm). About 1 alarm run a day per room, against 720 an hour today | Alarms at the exact due time: one coming due on a day whose writes are used up fails with its retries and is lost. A registry of saved rooms woken by a daily scheduled job (Q7 (b), rejected by the user): a second class, writes for every board, a request per saved board a day, and Free-plan terms for scheduled triggers not in the provider facts |
| D15 | Retries write everything missed in one transaction, in the saved format above (one format; user decision, Q8) | Whether rolled-back rows count is not documented, and the probe did not settle it (PF9; F9). It matters only while the total storage is full: at the daily write limit the day's count is already used up (the probe: refused writes added no rows), and a passing error ends | A catch-up journal of a few large values, folded into rows later (Q8 (b), rejected by the user): a second place where a stroke can be, a fold step, more tests and more CPU at reading, and its benefit rests on a large value being one row (PF4). Writing one small row first and the rest only if it works: does not help when storage is full |
| D16 | `setAlarm` never inside `transactionSync`; a stroke's value built once at its end; the CPU of a worst-case reading and catch-up measured in a test before the room uses them | `setAlarm` is not documented as part of the transaction (PF5). The CPU limit allows a worst-case reading (F12, the probe), and a room answers nobody while it works | Building values at each save: a full catch-up would encode about 3.5 MB again |
| D17 | When the call to a room's object fails, the Worker's entry answers `unreadable` itself, whatever the error (user decision, Q10) | At the daily write limit a room not in memory can't start (the probe), so nothing else can tell the tab why, as FR-20 asks. A few lines, in the way `outdated` is answered today | Doing nothing: the tab shows only Connecting… or Reconnecting…, against FR-20. Only for the limit's own error text: undocumented, so it could change unnoticed |

## Estimates against the free plan (NFR-2)
Daily limits (PF2 intro; DO pricing, 2026-12-11): 100,000 rows written, 5,000,000 rows read, 100,000 requests (incoming WebSocket messages at 20 to 1; RPC sessions and alarm runs count, PF1), 13,000 GB-s of duration (about 28.2 h of rooms in memory at 128 MB each, plan 002); the daily ones reset at 00:00 UTC; and 5 GB stored in total. What happens at each: "The probe and the routes".

**Rows per key-value put or delete (F4).** Billed as rows (PF4; DO pricing, 2026-12-11), stored in a hidden table `__cf_kv` (SQLite storage API, 2026-12-22). One row per put is not documented. **The probe measured 1.0** for a new key, an overwrite and a delete, small or 6.4 KB, and `deleteAll()` as 0 rows written and one read per key. The figures below use that. Those at **2** rows per put are kept only as a margin. The probe's figures did not show `setAlarm` as a row; it is still counted as one, as documented (PF1).

| Use | Rows written (1 per put) | Rows read | Requests | Stored |
|---|---|---|---|---|
| Room in use, nobody drawing | 0 if nothing is kept; else at most 1 a day (the slot alarm, if in use at its slot). Today: 360 an hour (PF1) | 0 | Pongs: 18 an hour per participant; at most 1 alarm run a day. Today also 360 alarm runs an hour | 0 |
| Room only visited | 0: nothing at all, not even an alarm (FR-11; PF11) | About 1 (the empty reading) | 1 per join | 0 (PF11). Today each visited room keeps the trace of its alarm |
| Visit to a saved room (a reading) | 2 (visit, alarm), +1 if the tab has a record | Everything kept, at most 712 | 1 per join | — |
| Its last leave | 2 (visit, alarm), +1 for the tab's record | 0 | — | — |
| One finished stroke of 500 points | 2 (1 for a join without a tab key) | 0 | About 52 messages = 2.6, plus cursor movement, as today | About 6.4 KB |
| One removal, whole or part | 1 (+1 for the tab's first change) | 0 | As today | Whole: frees the stroke. Part: at most about 0.2 KB |
| A tab leaves; returns | 1; 1 (+1 when an older record is dropped) | 0 | — | — |
| The record: one tab; 210 tabs | In the rows above | 1; 210 (only at a reading) | — | At most 17 KB; 3.6 MB |
| Identities (FR-24); telling a tab (FR-31) | 0; 0 | 0; 0 | 0; 0 | 0 |
| A join refused (FR-20) | 0 | At a read limit: 0 to 712 (how a failing read is counted: not documented). Damaged room: about 712 once, then 0 while attempts keep the object in memory | 1 each; one waiting tab about 1,440 a day (1.4%) | — . **In memory**: attempts at most 60 s apart keep the object from being evicted (70 to 140 s idle, PF10). Idle time is not counted (F16, the probe), so this costs no time in memory |
| Full room brought back after everyone left | 2 (+1) | At most 712 (500 + 210 + 2) | 1 | — |
| Full room brought back after a deploy | The same, +1 for `room`, + at most 210 old records deleted | At most 712 | 1 | — |
| Full room saved again after a failure | At most 712; typically about 512 | 0 | 0 | — |
| One failed retry | 0 if counted only when written; up to everything missed (at most 712) if rolled-back rows count (PF9; F9, not settled). 0 at the daily write limit (the probe) | 0 | 0 | — |
| Failed retries for a whole day: 1 room; 10 rooms | At most 1,440 retries plus one try per stroke end or erase message, per room. Rows: 0, or up to 712 each if rolled-back rows count. That matters only while the total storage is full: one such room could then use up the day's writes in about 2.3 h. At the daily write limit it changes nothing | 0 | 0 | — |
| Deleting a full room (`deleteAll()`) | 0 (F4, the probe) | At most about 712: one per key (F4), and `visit` | 1 alarm run | Frees it (PF11; when the freed space counts is not documented) |
| An emptied room until then | 0 | 0 | 0 | 2 small rows + at most 17 KB per tab that drew + SQLite's own metadata (an empty database is about 12 KB, PF11) |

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
| Catch-up save of a full board | Up to 712 puts of strings already built (D16); the work is in SQLite | Not estimated: whether storage work counts as CPU is not documented. A few ms of JavaScript |
| `deleteAll()` of a full room | One call | Not estimated, as above |
| A stroke end, a removal, a join to a room in memory | One or two puts of a few KB; today's sends | Under 1 ms of new work |

- Today's worst-case join (3,046,365 bytes sent, spec 005, 2026-12-19) worked on the live Free plan, but it parses nothing, so it says little about a reading.
- The largest estimate, 70 ms, is about a sixth of what the probe saw succeed.
- **How it is measured**: (1) done, by the probe, which ran a worst-case-sized reading inside a Durable Object on the Free plan; (2) in task 2, `server/test/saved-cpu.test.ts` builds the worst-case kept entries and times `decodeKept` and a full catch-up's encoding in Node's V8, median of 5, printed and recorded in the task's Done line; (3) on the deployed system, the measurement run brings back the worst case and records whether the join succeeds and its time (completion criteria).
- Bringing back a full room adds one reading to a join measured at 3.6 s (median, worst case) against 10 s.

## Tools
**Deployed checks** (FR-17): the tool remembers every room it made, and at the end, whatever failed, joins each, erases everything in it (10 per message, under 30 a second) and checks that a new join shows an empty board. A room it can't empty is reported.
- New: a room drawn on and partly erased, emptied and joined again shows the same board. New: a room drawn before the upload shows the same board after it (`--draw-before <file>`, `--board-before <file>`); skipped, saying why, when the previous build's `welcome` has no `wake`.
- New (D4; F10): a socket that stops answering pings is removed within 30 s, which shows on the deployed system that the timer in memory runs while standard WebSockets are open.
- `002 FR-21` now expects the 500 strokes. `004 FR-17` now expects the same room life, the tab's missed answers and its stroke, joining with its `wake`. The spec 001 FR-22 check stays.

**Measurement rooms** (FR-18): `MEASURE_SECRET` is read from the environment. The tool fails a measurement when its rooms' `welcome` lacks `measure`, when a later join shows another `life`, or when a rejoin finds the room gone, and then empties the room. Used for spec 001 NFR-1 and NFR-2, spec 002 NFR-2 and NFR-4; every other run uses saved rooms and empties them.

**NFR-1** (a): one full saved room, five times emptied of people and joined again; then the same room cut into the worst case, brought back and timed. (b) (Q5): with an optional input of `deploy.yml`, five full rooms drawn before the upload and joined first after it. **Evidence for each join**: its `welcome.wake` differs from the one before the room emptied or the deploy; the server makes a new one only when it reads storage.

**First deploy.** The previous build saves nothing: its boards are lost and the cross-deploy check is skipped. Before it, browser A is prepared as the spec's open check from spec 005 asks. Left-over alarms of that build find nothing kept and remove their trace. **Secret** (Q3): the deploy step writes `MEASURE_SECRET` from GitHub's secrets to a file in the runner's temporary folder, passes it with `wrangler deploy --secrets-file`, and removes it. The secret is set in that same deploy, and later deploys keep it (PF13; Workers secrets, 2026-12-22; Wrangler Workers commands, 2026-11-30: "Secrets are never deleted by a deployment"). The free plan allows 64 variables and secrets per Worker; this adds one.

## Testing strategy
`npm test` (vitest, with the project's workers pool for the room, and the node project) and `flutter test`. Failures on demand: tests replace the room's two storage methods (`readAll`, `commit`) on the running object, both by throwing (behaviour (i)) and by resetting the object (behaviour (ii), with `evictDurableObject`), so the reaction to each is pinned. These tests show what the room does when a save or a read fails in those ways, not how the provider fails: that is observed for the daily writes only (spec Q28, Q32). Restarts: `evictDurableObject` with its sockets closed. Time: passed to `tick(now)`, `alarmStep`, `nextSlot` and the functions of `saved.ts`.

| Where | What |
|---|---|
| `saved.test.ts` | Format round trip; each part damaged; newer format; identities; every line of FR-22's order and limits (99, 100, 101; 10 minutes; 210; a return not recorded); every row of the alarm table before and after 30 days; `nextSlot` across midnight, at the slot itself and at month ends; the 24-hour bounds for a leave and for a restart at every hour of the day |
| `saved-cpu.test.ts` | Times a worst-case reading and catch-up (F12); prints the medians |
| `logic.test.ts` | `parseJoin` with and without `wake`; `savedAnswers` |
| `room.test.ts` | Same board after everyone leaves, a restart and a new version, right after an end and right after a removal; full board; nothing written for a visit, not even an alarm; saving failing and working in every case of FR-15, FR-19, FR-25; reading failing with one and several joins, one reading only; damage changes nothing; deletion against joins, with `deleteAll()`; the alarm handler throwing only when `setAlarm` fails, and a reading re-arming a lost alarm (FR-30's last point; Q7); measurement rooms with and without the secret and on a kept room; **the order of `saving` before any later message (D9; spec Q30)**; a spec 005 join gets `outdated`; a join whose room can't start gets `unreadable` from the entry, and a later one is admitted (D17) |
| `stroke_outbox_test.dart` | Every row of FR-23 and FR-32, with and without the notice, for a room brought back with a record, without one, and ended, except the states D3 rules out (below); second losses; FR-33's roundings; FR-34 |
| `strokes_test.dart` | The random order test (P3, P9) extended with failing saves, restarts, everyone leaving and deletion, 300 seeds: all boards end the same, no change twice, only what the tables allow is lost, and **at every step a tab without the notice knows as applied only what is saved** (spec Q30) |
| `room_client_test.dart` | The notice in every state; the can't-load message through every outcome of FR-21, a late answer ignored; `wake` sent; notice at the loss with a second loss; leave confirmation; an updated tab |
| `board_screen_test.dart` | Texts, one to three boxes readable together, presses and moves with each tool, announcements, contrast |

Existing tests that change because the spec changes: "Room lifetime", "Heartbeat" (now `tick`), "identities start at 0 again", "a lone tab's readmission", the ones driving pings through the alarm, "keeps a tab's last 1000 answers … 100 tabs" (new order).

**Checked, not staged (Q2; spec Q30, completion criteria):** a tab without the notice that knows a change was applied although its save failed: S5 and R4 without the notice for a change known applied, FR-22's last point in that case, and Q27's contrast (no record, no notice, a stroke known applied). The `room.test.ts` order test and the `strokes_test.dart` check at every step replace them. This rests on F7, which the probe observed.

**Still not testable as the spec words it, in route A:** "a stroke end and a removal applied while the catch-up save is running" (FR-25; completion criteria; its edge case), since a save is one uninterrupted step. The test shows instead that an end handled right after a catch-up is saved by its own save, with the notice up until then. This was not part of Q2: see Q9. (In route B it can arise and is tested.)

## Principles check
| P | Result |
|---|---|
| P1, P13 | Unchanged; a new board waits only while reads fail (spec) |
| P2 | One's own drawing never waits |
| P3 | Server order unchanged; the order test covers bringing back |
| P4 | Exactly the spec's exceptions, as amended (spec Q29), and FR-15 holds at the daily write limit (the probe; unknown at the other four limits, accepted: spec Q32). The limit under Damage (a row missing altogether) is stated |
| P5 | Figures above; every NFR has a measurement or an estimate |
| P6 | One new server file, no new dependency, no flag or clock the outcomes don't need. Route B would add a class and a queue |
| P7 | One schema for messages; one saved format, defined only in `saved.ts` (Q8) |
| P8, P9 | Rules in pure functions with time as a parameter, tests first |
| P10 | Only accepted changes are saved; everything read is checked |
| P11 | The secret lives in the two secret stores; the probe uses none of Tandem's secrets. The probe's tokens and account ID live only in the separate repository `tandem-probe`'s GitHub secrets (a deploy token only while a deploy or delete needs it, then revoked), never in this repository or beside Tandem's secrets |
| P12 | Within the thresholds at 1 and 2 rows per put. Settled by the probe: what fails at the daily limit on writes (F2/F3), CPU (F12), rows per put (F4), time in memory for waiting tabs (F16). Unknown and accepted (spec Q32): what happens at the daily limits on requests, on time in memory and on reads, and at the total storage, including whether deleting boards frees space once it is full. The probe itself costs $0: a free Cloudflare account, and a private repository within the $12 of Actions use GitHub Free includes a month for the whole account (about $6.00 needed, or $7.20 if one day 2 is abandoned; checked before day 1) |
| P14 | Same rules as the stroke-limit notice |

Conflicts: none with the constitution as such; what the spec may not get is in the next section.

## What the spec may not get
Reported, not changed; each goes to the user if it happens.
1. **FR-20 and FR-21 at the daily write limit**, for a room nobody is in: met by the entry's answer (D17; Q10), once spec change 3 is approved.
2. **FR-25's catch-up criterion** in route A (Q9).
3. **At the four limits the probe leaves out**, if the provider stops rooms there instead of returning an error: FR-15, FR-19 and FR-25 (total storage), FR-20 and FR-21 (daily reads), and rooms in use, joins and FR-12's and FR-30's steps at any of them. If deleting does not work, or does not free space, once the total storage is full, saving could keep failing in every room with no recovery by itself. The user has already accepted this risk (spec Q32, change 2, 2026-12-24), so it holds back nothing before approval; it shows only if the live site reaches one of them.

FR-30's lost alarm is no longer here: the user accepted it (Q7; spec Q29). Nor are FR-15 at the daily write limit, FR-1 and NFR-1 for the worst case, and D9 with FR-3: the probe settled them.

## Route B (not chosen)
The probe saw no reset, so this is kept only as a record.

What changes from route A: a class `RoomStore` (in `server/src/index.ts`) with its own SQLite storage and a migration tag `v2` in `wrangler.jsonc`; `save()` becomes a call to the store, awaited, with the room's own outgoing queue (released after the answer, `saving` first if the call failed); the reading is a call that returns the entries, checked in the room; presence and the slot alarm live in the store; the room writes nothing. Tests add a store that fails by throwing and by resetting. Figures: as route A, plus about 10,200 requests (ordinary day about 50.8%) and the store's time in memory (F16). One more task (11). Before approval it needs the user's decisions on the 50% for requests and on splitting the spec.

## Order of work and task list (proposal; tasks.md follows once the plan is approved)
Before approval:
1. Done: the user approved spec change 1 (`spec-change-1.md`) on 2026-12-22 and spec change 2 (`spec-change-2.md`) on 2026-12-24.
2. Done: the probe ran, 2026-12-26 to 2026-12-29, and its results are in `provider-probe-results.md`. The user accepted them on 2026-12-29.
3. Done: this plan updated to route A, figures included (2026-12-29).
4. Done: the user answered Q9 and Q10, (a) for both (2026-12-29). Next: spec change 3 is written from them, and the user approves it.
5. The user approves the plan; then tasks.md.

| # | Task | Leaves working |
|---|---|---|
| 1 | Protocol fields; join with `wake`; `saving`, `unreadable` | Everything as today |
| 2 | `saved.ts` with its tests, slots and alarm steps; the CPU timing test (F12) | As today; not used yet |
| 3 | Room: timer in memory, save each change, read at a join, identities, `wake` and `saved` in the answers | Boards survive; old readmission logic in tabs |
| 4 | Room: failing saves and retries, refused joins, damage | Failures handled on the server |
| 5 | Room: records' order and limits, presence, slot alarm, 30-day deletion with `deleteAll()` | Server complete except measurement rooms |
| 6 | Outbox: the tables, and the extended order test | Pure client logic complete |
| 7 | RoomClient and BoardScreen: both messages, notice at the loss, `wake` | Feature complete locally |
| 8 | Measurement rooms, deployed checks (with the heartbeat check), `deploy.yml` with the secret file and the NFR-1 (b) input | Ready to deploy |
| 9 | `measure.mjs`, `measure.yml` | Ready to measure |
| 10 | Two deploys, measurements, acceptance, documents | Spec accepted |

**Route A: ten tasks, the limit.** Tasks 3, 5 and 6 are the ones most likely to be too big for one session; if one has to be split, the spec would need splitting instead.

**Route B: eleven tasks** (task 3 splits into "the store object and its calls" and "the room saving through it, with its outgoing queue"). That is over the limit, so the spec would have to be split before tasks.md is written. The natural cut is measurement rooms and the tools (8, 9) after the feature, but spec 006's acceptance (NFR-1, NFR-3) needs them, so the split also moves those completion criteria: a spec change for the user.

## Open questions

**Provider points.** The probe settled F2/F3, F4, F7, F10, F12, F16 and F19 ("What the probe showed"). Still open; none holds back approval:
- F9. Whether rolled-back rows count (PF9). It matters only while the total storage is full (D15).
- F4. The user's dashboard reading of day 1's rows written, as the second source for 1.0. At 2 rows per put every threshold is still met.
- Whether `setAlarm` at the write limit is stored. The probe left an alarm due on 2026-12-29 at 20:34:40 UTC, and the dashboard's count of alarm runs shows whether it ran. Either way D14 stands (see "Server: alarm").

**Not probed.**
- What happens at the daily limits on requests, on time in memory and on reads, and at the total storage: recorded as unknown, and the risk accepted by the user (spec Q32, change 2, 2026-12-24), so not an open question. The documentation says only that further operations "may fail with an error" (PF2, PF3) and, for the daily reads, that an object not in memory can't start (DO pricing, 2026-12-23; Q10). Nothing in this plan takes these limits to behave as the probe shows for the daily writes. In full: "The four limits the probe leaves out".
- F18 (route B only): the largest answer a call between Durable Objects can return; not in the provider facts.

**For the user.**
- Q9 (**answered by the user 2026-12-29: (a)**; spec change 3 still to be written and approved). **FR-25's "applied while the catch-up save is running".** In route A a save is one uninterrupted step, so no stroke end or removal can be applied while it runs: the completion criterion "a stroke end and a removal applied while the catch-up save is running" and its edge case can't be staged. (a) Test instead that a stroke end and a removal handled right after a catch-up are saved by their own save, with the notice up until then: a spec change to that criterion, in the same way as Q2. (b) Keep the criterion and stage it on the pure functions only. Recommended: (a). It changes no outcome. Settled together with the route, as spec change 3 if (a).
- Q10 (**answered by the user 2026-12-29: (a)**; spec change 3 still to be written and approved). **Opening a room nobody is in once the day's writes are used up.** The probe confirmed what the documentation says since 2026-12-23: the room's object can't start until the limit lifts. This includes new boards, and rooms that restart meanwhile. FR-20 already asks that the tab be told why, "for any other reason" included, but the spec's edge cases expect only saves to fail at this limit. (a) The Worker's entry answers `unreadable` in the room's place (D17), so the tab shows the can't-load message and gets in by itself later; the spec gains the edge case. When a room fails to answer for another reason, the tab shows the same message until its next attempt. (b) No message: the tab shows only Connecting… or Reconnecting…, and FR-20 gets an exception. Recommended: (a). It should also cover the daily limit on reads, if the error arrives in the same way, which is not known (spec Q32).
