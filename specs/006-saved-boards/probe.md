# Probe 006 — What the Free plan does at its limits
Brief for a throwaway probe. For: plan 006 (`specs/006-saved-boards/plan.md`, "The probe and the routes"). Decided by the user on 2026-12-22 (plan Q6 (a), spec Q28). Status: not started; it needs the account and the user's yes first (below).

This brief is complete on its own: whoever runs the probe needs nothing from the conversation that produced it. Where it says "the user", only the user's own message counts; no agent can give a yes on the user's behalf.

## 1. Purpose
Spec 006 saves each room's board in the room's own Durable Object storage. Spec FR-15 requires that when a save fails (for example because the Free plan's 100,000 rows written a day are used up) the room keeps working live: drawing goes on, every tab shows a notice, and the server retries. Cloudflare's documentation does not say what happens at the Free plan's daily limits ("further operations on your Durable Objects may fail with an error", `provider-facts.md` §2, §3). Plan 006 has two designs: route A (the room writes its own storage) works only if a failed write is a catchable error that leaves the object and its WebSockets running; route B (a separate storage object per room) works either way but costs more. The probe observes the real behaviour on a separate free account, so the plan can choose, and also measures a few figures the plan's estimates assume.

It is evidence of what the hosted Free plan did on the dates observed, not a guarantee: undocumented behaviour can change.

## 2. The facts to settle, in order of importance
Fact numbers are the plan's (F n) and `provider-facts.md`'s sections (PF n).

| Fact | Question | Why it matters |
|---|---|---|
| **F2/F3** | Once the account's daily rows written are used up, which of these fail: `getAlarm`, `setAlarm`, reads (`ctx.storage.kv.get`, `kv.list`), writes inside `ctx.storage.transactionSync`, a bare `kv.put`, asynchronous writes (`ctx.storage.put`), `ctx.storage.deleteAll()`? For each failure: is it an error the code can catch, after which the same object instance keeps running with its standard WebSockets open, or is the object reset (new instance, WebSockets closed or errored)? Does a failed transaction leave storage unchanged? | Decides route A or B (plan A1, A2) |
| **F7** (PF7) | Are outgoing WebSocket messages held until the write before them is durable? Also: how long that hold is (what others wait for at a stroke's end) | Plan D9 and spec Q30 rely on it (plan A3) |
| F4 (PF4) | Rows written per key-value put (new key; overwrite; small and ~6.4 KB values), per delete, and for `deleteAll()` of an object with N keys | The plan's write figures (plan A6: at most 2.4 per put) |
| F9 (PF9) | Do puts in a `transactionSync` that throws (rolled back) count as rows written? | Plan D15's figures |
| F10 (PF10) | Does a `setInterval` of 10 s keep firing, on time, for 30 minutes while a standard (non-hibernating) WebSocket is open and the client sends nothing? | Plan D4, spec Q31 (plan A5) |
| F12 (PF12) | Does one invocation of a Durable Object with about 40 ms of CPU (parsing a worst-case board) succeed on the Free plan, or fail at a 10 ms limit? | FR-1 and NFR-1 for a full board (plan A4) |
| F16 | Does an idle object, with no connections and no timers, still in memory between requests up to 60 s apart, count toward the daily duration (GB-s)? | Route B's cost; the cost of a tab waiting on an unreadable board |
| F19 | Does one `transactionSync` with 1,000 puts succeed? With 2,000 and 5,000? | Plan D5's all-or-nothing catch-up (plan A7) |

Also recorded, as evidence for plan D14: whether an alarm that comes due while the day's writes are used up runs, what its `kv.put` and `setAlarm` do, whether a throwing handler is retried; and whether an alarm at 00:05 UTC, just after the reset, can write and set its next alarm.

Not in this probe (say so in the results): the 5 GB total storage limit, the daily reads limit (5 million rows), and F18 (route B only). The plan takes the behaviour at those limits as unknown.

## 3. Rules: what must never happen
- **Never deploy anything to Tandem's Cloudflare account, and never touch the Worker named `tandem`.** The probe's Worker has its own name (`storage-limits-probe`) and its config names the probe account's ID.
- **Never use Tandem's secrets or credentials**: not the GitHub secrets `CLOUDFLARE_API_TOKEN` or `CLOUDFLARE_ACCOUNT_ID`, not `MEASURE_SECRET`, not Tandem's local wrangler login.
- **Never run `wrangler login` or `wrangler logout`** on this machine: either would replace or remove Tandem's local login.
- **Never run wrangler for the probe from `C:\repos\Tandem`**, and never put the probe's code, config or logs in that repository. The only file the probe writes in the repository is the results file (section 9).
- **No deploy, redeploy or delete on the probe account without the user's explicit yes for that action.** A yes for one deploy does not carry over to the next.
- Nothing is committed or pushed anywhere (there is no git repository for the probe).
- No payment method and no paid add-on on the probe account.

## 4. What the user does
1. Check that Cloudflare's terms allow a second free account used for testing.
2. Create the account (a different email from Tandem's), on the Workers Free plan, with its own `workers.dev` subdomain. Nothing else on it.
3. In that account, create an API token from the "Edit Cloudflare Workers" template, with Account Resources = the probe account only. Note the probe account's ID.
4. Store both as user environment variables on this machine, typing the values yourself (never in a chat, a file or a terminal history you share): `PROBE_CF_API_TOKEN` and `PROBE_CF_ACCOUNT_ID`. For example in Windows' Environment Variables dialog (Settings → System → About → Advanced system settings → Environment Variables → User variables); then open a new terminal. This leaves Tandem's wrangler login untouched: the probe sets `CLOUDFLARE_API_TOKEN` from these only for its own commands (section 5), and wrangler then uses that token instead of its stored login. Whoever runs the probe checks that last point against wrangler's documentation on its environment variables before the first command; the wrapper's `whoami` check stops any command that would reach another account.
5. Give an explicit yes before each deploy to the probe account (expected: one), and before deleting the probe Worker at the end.
6. If the runner's session can't keep a long step going (F10's 30 minutes, the night's log from 22:45 to 00:30 UTC), start the given command in a PowerShell window and leave the computer on.
7. Read the results file and decide, with the planner's report, which way the plan goes.

## 5. Where it lives
- Folder: `C:\repos\tandem-probe\` (outside the repository). Plain JavaScript modules, no build step, no new install: use Tandem's installed wrangler by its absolute path, `C:\repos\Tandem\node_modules\.bin\wrangler.cmd`, always run from `C:\repos\tandem-probe` with `--config C:\repos\tandem-probe\wrangler.jsonc`.
- `wrangler.jsonc`: `name: "storage-limits-probe"`, `account_id: <the probe account's ID>`, `main: "worker.js"`, `compatibility_date: "2026-06-01"` (Tandem's, so storage behaves as Tandem's will; at this date `deleteAll()` also deletes the alarm, PF11), one Durable Object binding `PROBE` to class `Probe`, `migrations: [{ tag: "v1", new_sqlite_classes: ["Probe"] }]`, `observability: { enabled: true }` so the dashboard keeps the logs.
- Every wrangler command runs through one wrapper, `C:\repos\tandem-probe\wr.ps1`, which: stops if `PROBE_CF_API_TOKEN` or `PROBE_CF_ACCOUNT_ID` is empty; sets `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` from them for that one command only; runs `wrangler whoami` and stops unless the probe account's ID is the only account shown; refuses if the current folder is not `C:\repos\tandem-probe`; then runs the wrangler command it was given with `--config C:\repos\tandem-probe\wrangler.jsonc`.
- Logs: `C:\repos\tandem-probe\logs\`, one JSON line per event with its UTC time. They stay outside the repository; the results file quotes what it needs.
- Windows notes (Tandem's MEMORY.md): use `npm.cmd`/`npx.cmd` in PowerShell; on a slow link set `$env:NODE_OPTIONS = "--network-family-autoselection-attempt-timeout=2000"`.
- Before the deploy, try the Worker locally with `wrangler dev` (local only; local results are not evidence of the hosted limits).

## 6. The smallest design
About 200 lines for the Worker and 200 for the driver. Nothing from Tandem's code is needed.

**Worker (`worker.js`).** `fetch` routes `/o/<name>/<op>?…` to `env.PROBE.get(env.PROBE.idFromName(name))`. Anything else: 404.

**Durable Object `Probe`.**
- The constructor sets `instance = crypto.randomUUID()`. Every reply carries `instance`, so a reset shows as a new instance.
- `/o/<name>/ws[?tick=ms]` accepts a **standard** WebSocket (`new WebSocketPair()`, `server.accept()`, not the hibernation API). Each message `{ id, op, …args }` runs `op` and answers `{ id, instance, op, ok, error }`. With `tick`, a `setInterval` sends `{ tick: n, instance }` every `tick` ms.
- Every other op is also an HTTP request returning the same JSON.
- Every op runs inside `try/catch` and reports `error: { name, message }` (first line of the stack too). Nothing is retried.
- `console.log` of one JSON line for every op and every alarm, so the dashboard's logs and `wrangler tail` show them.

| Op | Does |
|---|---|
| `echo` | Nothing; answers at once |
| `put` (`n`, `mode` new or over, `size` bytes, `rollback`) | One `transactionSync` with `n` `kv.put` of new keys or overwrites of existing ones, values of `size` bytes; if `rollback`, throws at the end on purpose. Answers with the count of puts committed so far by this instance |
| `del` (`n`) | One `transactionSync` deleting `n` existing keys |
| `get`, `list` | `kv.get` of a known key; `kv.list` with a limit of 100 |
| `tx1` | One `transactionSync` with one `kv.put`; then a `kv.get` of that key, to show whether the failed transaction left it unchanged |
| `tx1send` | As `tx1`; if it does not throw, sends `"after-write"` on the WebSocket in the same synchronous step, then answers |
| `bare` | One `kv.put` outside any transaction |
| `async` | `await ctx.storage.put(k, v)` |
| `asyncNoWait`, `unconfirmed` | `ctx.storage.put(k, v)` not awaited, or with `{ allowUnconfirmed: true }` not awaited; then answers at once (F7) |
| `getAlarm`, `setAlarm` (`at`), `deleteAll` | The storage calls of the same names |
| `seedBig` | Writes 500 keys of about 6.4 KB, each a JSON stroke of 500 points (Tandem's worst case is about 3.2 MB) |
| `readBig` (`reps`) | `kv.list` of all of them, `JSON.parse` of each, and a check of every number's range; repeated `reps` times in the same invocation |
| `cpu` (`reps`) | The same parse and check on a 3.5 MB JSON string built in memory, `reps` times, no storage |

**Alarms** (`alarm()`): logs that it ran, with `instance`; tries a `kv.put` of the time it ran; tries the `setAlarm` it was told to set next (stored with the alarm); logs both results. Mode `catch` catches everything; mode `throw` throws if `setAlarm` failed, as plan D14 does, so the provider's retries show in the logs.

**Driver (`drive.mjs`, Node 24, its built-in `fetch` and `WebSocket`).** One subcommand per step in section 7. It writes every request, reply, WebSocket event (open, message, close with code and reason, error) and round-trip time to `logs\<step>.jsonl`. Objects are named per step (`v-tx1`, `a1`, …) so each observation has its own object.

## 7. Steps and schedule
All times UTC. Two days: day 1 uses up the probe account's writes in the evening and watches 00:00 UTC; day 2 reads the dashboard figures, which arrive late. Each object is named after its step, so nothing mixes.

**Budget (probe account, day 1).** Rows written: calibration under 60,000 at the dashboard's count, then the burn uses the rest. Duration: keep under about 6,500 GB-s (one object in memory for one hour at 128 MB is about 460 GB-s; under 14 object-hours in all), so the duration limit never confounds the writes limit: no WebSocket stays open longer than its step needs. Requests: well under 10,000.

**Before day 1.** The user has done section 4, steps 1 to 4. Write the code; check it locally with `wrangler dev`. Ask the user for the deploy; deploy only after the yes.

| When (day 1) | Step | How it is observed and recorded |
|---|---|---|
| 08:00 | **S0 smoke.** `echo` over HTTP and WebSocket; one log line visible in the dashboard | Instance IDs; the dashboard's logs |
| 09:00 | **C1 (F4).** `put` 5,000 new keys of 100 bytes (5 transactions of 1,000) | The dashboard's rows written for this hour, read once it shows (note when it was read). Check now whether the dashboard gives figures by hour; if it gives only day totals, stop the calibration steps and report: F4 and F9 then rest on the burn's count alone |
| 10:00 | **C2 (F4).** `put` 5,000 new keys of 6.4 KB | As C1 |
| 11:00 | **C3 (F4).** `put` 5,000 overwrites of C1's keys | As C1 |
| 12:00 | **C4 (F4).** `del` 5,000 of C2's keys; on another object with 1,000 keys, one `deleteAll` | As C1 |
| 13:00 | **C5 (F9).** `put` with `rollback`: 10 transactions of 1,000 that throw | As C1: rows counted or not |
| 14:00 | **F19.** One `transactionSync` of 1,000 puts, then 2,000, then 5,000 | Success or the error, with its message |
| 14:15 | **F12.** First time `cpu` in Node on this computer and choose `reps` so one run takes about 40 ms there. Then on the probe: `cpu` with that `reps`, ×2, ×4, ×8, over HTTP and over a WebSocket message; `seedBig` then `readBig` with 1 and 4 | Each: completed, or the error (a CPU-limit error by name). The CPU time per invocation if the dashboard's logs show it. Local Node times next to them |
| 14:45 | **F7 under normal conditions.** On one WebSocket, 150 rounds of four requests in turn: `echo`, `tx1`, `asyncNoWait`, `unconfirmed`; the client times each round trip | Median and p90 of each. Documented control: `unconfirmed` is not held (PF7). If `tx1` and `asyncNoWait` are slower than `echo` and `unconfirmed` by a steady margin, messages after a write are held; if all four match within the noise, F7 is not settled here (see 19:30's `tx1send`) |
| 15:00 | **F16.** 10 objects, one `echo` each every 60 s for 20 minutes; no WebSockets, no timers; nothing else runs from 15:00 to 16:00 | The dashboard's duration (GB-s) for 15:00 to 16:00 against 14:00 to 15:00's quieter hour. Counted: about 1,500 GB-s more. Not counted: close to 0 |
| 16:00 | **F10.** One WebSocket with `tick=10000`, open 35 minutes, the client sending nothing | Every tick's arrival time: gaps, misses, instance changes, close events |
| 19:00 | **Set-up for the limit.** Read the day's rows written so far. Set alarms: `a1` (mode catch) and `a3` (mode throw) at 23:00, each told to set its next alarm one hour later; `a2` (mode catch) at 00:05 day 2. Write one key on each of `v-reads`, `v-tx1`, `v-tx1send`, `v-bare`, `v-async`, `v-setalarm`; 100 keys on `v-deleteall` | Replies; `getAlarm` of each alarm object |
| 19:30 | **F2/F3 and F7 at the limit.** Open a WebSocket to each `v-` object. Then `put` overwrites of 1,000 on a `burn` object, one transaction at a time, until one fails; then 10, then 1. Within 5 minutes, one op per object, 10 s apart, each followed by `echo`: `v-reads`: `getAlarm`, `get`, `list`; `v-tx1`: `tx1`; `v-tx1send`: `tx1send`; `v-bare`: `bare`; `v-async`: `async`; `v-setalarm`: `setAlarm`; `v-deleteall`: `deleteAll`, then `list`. Also a WebSocket and a `list` on a new object never written (`v-new`). Close every WebSocket by 20:00 | For each op: ok or the error (name, message); the instance before and after; whether the socket stayed open (close code and reason if not); whether the next `echo` came back from the same instance; for `tx1`, whether storage was unchanged; for `tx1send`, whether `"after-write"` arrived before any close. The `burn` object's count of puts committed when the first failure came (F4 cross-check), and the burn's own failure, as observed. The UTC time of each |
| 21:00 | **Repeat** the 19:30 ops once (same objects, new WebSockets) | The same; whether it matches |
| 22:45 to 00:30 | **Alarms across the reset.** Keep `wrangler tail --format json` running through the wrapper, to `logs\night.jsonl` (or read the dashboard's logs afterwards) | `a1`, `a3` at 23:00 (while writes are used up): did each run, what did `kv.put` and `setAlarm` do, how often was `a3` retried; `a2` at 00:05: did it write and set its next alarm |
| From 00:01 if possible, else day 2 morning | **After the reset.** `tx1` on `v-tx1`; `list` on `v-deleteall` | Writes work again; the time |

| Day 2 | Step | How |
|---|---|---|
| Morning | **Figures.** Read the dashboard's day-1 figures per hour: rows written (C1 to C5, the burn), rows read, requests, duration (F16) | Each figure with the page it was read on and the time it was read |
| Morning | **Checks.** `get` on `a2` (its write after the reset); any step whose result was unclear repeated once (a redeploy only with the user's yes) | Replies |
| Then | **Results file** (section 9); then ask the user's yes to delete the probe Worker (`wr.ps1 delete`) | — |

If the limit is reached earlier than planned (for example because a put costs more rows than expected), run the 19:30 step at once: its WebSockets and objects can be prepared in a minute. If the burn never fails by 23:30, record that, and the count of puts committed.

## 8. How each fact is decided
- **F2/F3.** For each operation: "works", "throws a catchable error, same instance, socket open" (behaviour (i)), or "resets the object or drops its WebSockets" (behaviour (ii) or (iii)), from the replies, instance IDs and close events of 19:30 and 21:00.
- **F7.** Held, if at 19:30 `tx1send` appeared to succeed, its object was then reset, and `"after-write"` never arrived; not held, if it arrived before the reset; otherwise from 14:45's round trips (held if the writing requests are steadily slower than `echo` and `unconfirmed`); otherwise "not settled".
- **F4.** Rows per put = the hour's rows written ÷ the puts that hour (C1 new small, C2 new 6.4 KB, C3 overwrites), per delete (C4), and for `deleteAll` (C4, ÷ the keys it held). Cross-check: about 100,000 ÷ the puts committed in the whole day before the first failure.
- **F9.** Counted, if C5's hour shows about 10,000 rows (or the F4 multiple of it); not counted, if about 0.
- **F10.** Fired, if every tick came at 10 s ± 1 s for at least 30 minutes (the step runs 35) from one instance.
- **F12.** 30 s, if 40 ms of CPU (and more) completed; 10 ms, if it failed with a CPU-limit error; otherwise the largest that completed.
- **F16.** As in 15:00's row.
- **F19.** The largest transaction that succeeded.

## 9. The output: `specs/006-saved-boards/provider-probe-results.md`
Written in `C:\repos\Tandem\specs\006-saved-boards\`, the only file the probe adds to the repository. It contains:
- The dates and UTC hours of the runs; the probe Worker's name and compatibility date; the wrangler version; "a separate free account, not Tandem's" (no account name, email or ID).
- For each fact (F2/F3 per operation, F7, F4, F9, F10, F12, F16, F19, the alarms): what was observed, when (UTC), the evidence (the log lines quoted, with their file under `C:\repos\tandem-probe\logs\`; dashboard figures with the page and the time they were read), and the verdict from section 8: settled, with its answer, or not settled, and why.
- The plan's conditions A1 to A7 (section 10), each "holds", "fails" or "not settled", and the route they give.
- What was not probed (section 2), deviations from this brief, and whether the probe Worker was deleted.

## 10. What the results decide
The plan's conditions (plan 006, "Where the results lead"):
- **A1**: at the daily rows-written limit, a write in `transactionSync` throws an error the code catches, storage is unchanged, and the object keeps running with its standard WebSockets open.
- **A2**: `getAlarm`, reads, `setAlarm` and `deleteAll()` at that limit either work or throw catchably, never resetting the object.
- **A3**: outgoing WebSocket messages are observed to be held until the write before them is durable (F7).
- **A4**: about 40 ms of CPU in one invocation succeeds (F12).
- **A5**: the 10-second timer fires for 30 minutes with a standard WebSocket open (F10; the step runs 35).
- **A6**: at most 2.4 rows written per put (F4).
- **A7**: one `transactionSync` of 1,000 puts succeeds (F19).

Routes:
- **Route A** (plan as written): A1 to A7 all hold. F9 and F16 only change the plan's figures.
- **Route B** (a storage object per room): A1 or A2 fails by a reset or dropped WebSockets, F16 shows idle objects are not counted, and A4 and A5 hold. It still goes to the user before the plan is approved: about 50.8% of the daily requests against NFR-2's 50%, and 11 tasks, so the spec would be split.
- **Back to the user**, with the results, in every other case: a reset with idle objects counted (F16); A3 contradicted; A4, A5 or A6 failing; A7 failing in a way the plan can't work around while keeping the catch-up all-or-nothing; or F2/F3 or F7 not settled.

The planner reads the results file, updates the plan to the route, and reports. The plan is not approved before that.
