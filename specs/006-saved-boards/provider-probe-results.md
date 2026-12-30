# Probe 006: results

Brief: `probe.md`. The probe ran from 2026-12-26 to 2026-12-29. Its results come first; the documentation checks (brief, section 9, second item) and the field query, both made before it ran, follow and are kept as they were written.

## Results

Every time is UTC. The probe ran from 2026-12-26 to 2026-12-29 on a separate free account, not Tandem's, driven from a separate private repository. It shows what the hosted Free plan did on those dates. It is not a guarantee.

### The outcome

**Route A: the plan as written.** A1 to A7 hold, and none of the nine operations is "not settled".

**The user accepted LIMIT's results on 2026-12-29.** The brief left this to them (section 7, RESET), because the first check after the reset, at 00:01:00, still failed. The check was repeated at 00:54:20 and passed ("The limit lifts", below).

One reading is still open: day 1's rows written have not been read on the dashboard, so F4 and A6 rest on the API alone for now.

| Condition | Verdict | Rests on |
|---|---|---|
| A1: a write in `transactionSync` fails with a catchable error, storage is unchanged, the object keeps running | Holds | `tx1`, `tx1send`; `storedBefore` in the repeated RESET |
| A2: `getAlarm`, reads, `setAlarm` and `deleteAll()` work or throw catchably, with no reset | Holds | LIMIT, both rounds |
| A3: outgoing messages wait until the write before them is durable | Holds | F7, day 1's round trips only |
| A4: about 40 ms of CPU succeeds | Holds | F12 |
| A5: the 10-second timer fires for 30 minutes | Holds | F10 |
| A6: at most 2.4 rows written per put | Holds, at 1.0 | F4; the API alone for now |
| A7: one transaction of 1,000 puts succeeds | Holds | F19; 5,000 also succeeded |

### What the plan has to take into account

None of this changes the route.

- **Reads fail too** once the day's writes are used up, in an object that is already running. `get` and `list` threw the same error as the writes.
- **A room nobody is in can't be opened at the limit.** Neither a new object nor one written earlier could start (plan Q10).
- **The limit is not exact at either end.** It took hold after 22,687,001 puts, about 227 times the documented 100,000, and it was still in force at 00:01:00, after the documented reset. It had lifted by 00:45:23. A room can therefore still be unable to save after 00:00.
- **The slot alarms (plan D14) can run late.** All three test alarms ran between 53 and 109 minutes late, and none was lost. The plan's slots, 00:05 to 00:59, fall partly inside the time the limit was still in force.
- **`setAlarm` answered without an error at the limit, but whether it was stored is not known.** See "Still to check".
- **A connection that broke without a close seems to have kept its object in memory** for about 1 h 40 min ("Time in memory after LIMIT").

### How it ran

| | |
|---|---|
| Worker | `storage-limits-probe`, compatibility date 2026-06-01, version `fb7e144b-9391-477b-b16b-f46f472b2d4d`, deployed 2026-12-25 16:09:01 with wrangler 4.168.0 from commit `7bcc9e1` |
| Runner, day 1 (block 1B) | Image `ubuntu26`, version 20261214.36.1, Node v24.24.0 |
| Fallback (brief, section 5.5) | Not used: the field query passed |

Every block was started by hand; the scheduled runs did not appear in time.

| Run | GitHub run ID | From | To | Steps |
|---|---|---|---|---|
| `deploy` | 51812123283 | 12-25 16:09 | 16:09 | Two earlier attempts stopped before deploying anything |
| `day1-a` | 51957752519 | 12-26 13:58:57 | 17:15:04 | S0, C1 to C4 |
| `day1-b` | 51992610993 | 12-26 18:51:31 | 21:45:02 | F19, F12, F7, F16, F10, C6. **C5 skipped**: too late, it had to start by 18:40 |
| `day2-a` | 52374477664 | 12-28 20:02:05 | 20:35:02 | D1FIG, SETUP, LIMIT |
| `day2-b` | 52404302694 | 12-28 23:01:48 | 12-29 00:30:00 | NIGHT, RESET (failed) |
| `figures` | 52419901329 | 12-29 00:49 | 00:49 | Reads the figures |
| `day3`, RESET only | Log not downloaded | 12-29 00:54:20 | | RESET (passed) |
| `day3` | 52539391921 | 12-29 14:17:47 | 14:17:52 | FIG3, ALARMS |

Day 2 was planned for 2026-12-27, did not run, and moved to 2026-12-28. Nothing was abandoned midway. A `figures` run of day 1 before day 2 is also not among the downloaded logs; its figures are the same as those of D1FIG and FIG3.

Evidence below is named by run and file, for example `day2-a`, `limit.jsonl`. The logs stay on the user's computer, and GitHub keeps its copies for 30 days.

### F2/F3. At the daily limit on rows written

**Settled: every failure is an error the code can catch. No object was reset and no socket was dropped by the limit.** (`day2-a`, `limit.jsonl`)

| Operation, on a running object | Round 1 | Round 2 | Verdict |
|---|---|---|---|
| `getAlarm` | Answered | Answered | Works |
| `setAlarm` | Answered | Answered | Works, as the brief defines it (see "Still to check") |
| `get` | Error | Error | Throws a catchable error |
| `list` | Error | Error | Throws a catchable error |
| `tx1`: a write in `transactionSync` | Error | Error | Throws a catchable error |
| `tx1send`: the same, then a message | Error | Error | Throws a catchable error; the message after the write was not sent |
| `bare`: `kv.put` | Error | Error | Throws a catchable error |
| `async`: `storage.put` | Error | Error | Throws a catchable error |
| `deleteAll` | Error | Error | Throws a catchable error |

- **The error** was the same every time: `Error`, "Exceeded allowed rows written in Durable Objects free tier." It carries no `retryable` property.
- **The same instance** answered the operation and every message of its check, on the same socket, in all 18 cases.
- **Running objects did not stop by themselves.** After the burn's last successful put, no socket closed until the driver closed them all at 20:35. One spare socket had broken before that, at 20:29:55, and was replaced; it is no evidence about the limit.
- **A failed transaction leaves storage unchanged.** Reads failed as well, so `tx1` could not check this itself. The repeated RESET could: it found `1798488131881` stored on `v-tx1`, which is SETUP's own write (20:02:11.881, `day2-a`, `setup.jsonl`), so neither failed `tx1` had changed it. This value comes from the run's summary, because that run's log has not been downloaded.

**How the limit showed.** The sign was "writes fail".

| Time (12-28) | What happened |
|---|---|
| 20:02:13 | The burn starts, 1,000 puts at a time |
| 20:27:14 | The last start check during the burn: a new object still starts |
| 20:31:05.112 | The last successful batch: 22,687,000 puts |
| 20:31:05.271 | The first failure |
| 20:31:27.156 | One put succeeds on `burn-check`, so the burn goes on, as the brief says |
| 20:31:27.490 | Writes fail again, and no write succeeds after this |
| 20:31:49 | The limit counts as reached: 29.6 minutes, 22,687,001 puts |
| 20:33:25, 20:35:01 | Checked after each round: still in force |

**The start checks.** Both "can't start": `start-new` (20:35:00) and `start-old` (20:35:01) got "Exceeded allowed rows read or written in Durable Objects free tier." This matches the documentation (X-1). The five checks during the burn, 20:07 to 20:27, all started.

### The limit lifts

| Time (12-29) | Evidence | State |
|---|---|---|
| 00:01:00 | RESET: `tx1` and `list` fail with the start checks' error (`day2-b`, `reset.jsonl`) | In force |
| 00:45:23 | Alarm `a1` runs and writes (`day3`, `alarms.jsonl`) | Lifted |
| 00:54:20 | RESET repeated: `tx1` and `list` work | Lifted |

The documented reset is at 00:00 UTC. Here it took effect between 1 and 45 minutes later. The analytics API counted all of the burn's rows in the hour 20:00 of the 28th and none on the 29th, so the delay does not come from writes counted in the new day.

RESET's purpose is to confirm that LIMIT met the daily limit. The repeat does so: the error names the rows-written limit, and it went away after the daily reset with nothing else changed.

### The alarms

| Alarm | Due | Ran | Next one, set an hour ahead, ran |
|---|---|---|---|
| `a1` (catches errors) | 12-28 23:00, limit in force | 12-29 00:45:23.357 | 01:45:23.406 |
| `a3` (rethrows) | 12-28 23:00, limit in force | 00:48:40.861 | 01:48:40.905 |
| `a2` (catches errors) | 12-29 00:05 | 00:57:40.950 | 01:57:40.977 |

- **Alarms that come due at the limit run late and are not lost.** Once they ran, each wrote its key and set its next alarm, which ran on time.
- **None ran while the limit was in force**, so what an alarm's own `kv.put` and `setAlarm` do at the limit was not observed. Neither were the retries of a handler that throws: the dashboard counts exactly six alarm runs, two for each alarm.
- NIGHT's tail ran from 23:01:48 to 00:30:00 and saw no alarm. The times come from the keys each run left (`day3`, `alarms.jsonl`).

### F7. Messages wait for the write

**Settled: held**, from day 1's round trips (`day1-b`, `f7.jsonl`, 12-26 19:45, 150 of each). On day 2 `tx1send` threw, so it says nothing about this.

| Request | Median | 90% within |
|---|---|---|
| `echo`: no write | 7.2 ms | 8.9 ms |
| `unconfirmed`: a write the message does not wait for | 7.2 ms | 8.8 ms |
| `tx1`: a write in a transaction | 15.4 ms | 17.0 ms |
| `asyncNoWait`: an asynchronous write, not awaited | 15.3 ms | 17.4 ms |

The wait adds about 8 ms. The fastest `tx1` (13.7 ms) is slower than the slowest `echo` (12.8 ms). This shows the wait, not what happens to a held message when the write then fails.

### The figures by hour

These are the API's figures read on 12-29 at 14:17:48 (FIG3), which are the ones that count. Every earlier reading in the logs of an hour that had ended gave the same.

| Hour | Rows written | Rows read | Requests | GB-s | What ran |
|---|---|---|---|---|---|
| 12-26 13:00 | 0 | 0 | 4 | 0.028 | S0 |
| 14:00 | 6,000 | 0 | 8 | 0.048 | C1: 6,000 new keys |
| 15:00 | 5,000 | 0 | 6 | 0.114 | C2: 5,000 new keys of 6.4 KB |
| 16:00 | 5,000 | 2 | 7 | 0.041 | C3: 5,000 overwrites |
| 17:00 | 5,000 | 5,001 | 6 | 0.163 | C4: 5,000 deletes |
| 18:00 | 0 | 0 | 2 | 0.013 | Only 1B's start |
| 19:00 | 8,950 | 2,801 | 15 | 1.099 | F19 8,000, F12 500, F7 450 |
| 20:00 | 0 | 0 | 200 | 0.072 | F16 |
| 21:00 | 0 | 1,002 | 4 | 268.8 | F10; C6: `deleteAll` of 1,000 keys |
| 12-27 22:00 | 0 | 0 | 8 | 0.047 | No step; these requests were not traced |
| 12-28 20:00 | 22,687,314 | 1 | 22,738 | 3,469.0 | SETUP, LIMIT |
| 21:00 | 0 | 0 | None | 453.1 | No step |
| 22:00 | 0 | 0 | None | 74.7 | No step |
| 12-29 00:00 | 4 | 105 | 7 | 0.123 | RESET repeated, three alarms |
| 01:00 | 3 | 6 | 3 | 0.027 | Three alarms |

**The dashboard**, read by the user on 12-29 between about 14:28 and 14:34 (Durable Objects, the namespace's Metrics tab, range December 26 to today): its charts have a point for each hour, in the user's time zone (UTC-5), and reached back three days. This answers CF-1 and CF-3 for this account. Its values were read off the charts, so they are approximate.

| Hour (UTC) | Dashboard | API | Agree |
|---|---|---|---|
| 12-28 20:00, rows written | About 22.7 million | 22,687,314 | Yes |
| 12-28 20:00, duration | About 3,500 GB-s | 3,469.0 | Yes |
| 12-26 21:00, duration | About 270 GB-s | 268.8 | Yes |
| 12-26 20:00, duration | About 0 | 0.072 | Yes |
| 12-26 14:00 to 17:00, 19:00 and 21:00, rows written | **Not read**: too small to see beside the burn | See above | Pending |

The dashboard reads the same API (CF-21). Agreement shows that a figure was read correctly, not that Cloudflare counted correctly.

### F4. Rows written per put

**Settled on the API alone, until the dashboard reading above: 1.0.**

| | Rows written ÷ operations | Rows each |
|---|---|---|
| Put of a new small key (C1) | 6,000 ÷ 6,000 | 1.0 |
| Put of a new 6.4 KB key (C2) | 5,000 ÷ 5,000 | 1.0 |
| Overwrite (C3) | 5,000 ÷ 5,000 | 1.0 |
| Delete (C4) | 5,000 ÷ 5,000 | 1.0, and 1.0 read |
| `deleteAll` of 1,000 keys (C6) | 0 ÷ 1,000 | 0, and 1.0 read |

- **The brief's cross-check says nothing.** Dividing 100,000 by the puts of the burn assumes that the limit takes hold at 100,000.
- **Day 2's own count supports 1.0.** SETUP and LIMIT made 313 and 22,687,001 successful puts, 22,687,314 in all, exactly the rows counted.
- **`setAlarm` does not appear in these figures.** That hour also had five successful `setAlarm` calls, and the hour 00:00 on the 29th had three beside its four puts. None adds a row. The documentation says each is billed as one row (`provider-facts.md`, section 1), so the plan should keep counting one.

### F9. Puts that are rolled back

**Not settled.** C5 was skipped, because block 1B was started by hand too late for it. No condition rests on F9; it only affects the figures of plan D15. C5 can still be run alone on a later date.

### F10. The 10-second timer

**Settled: it fires.** 210 ticks in 35 minutes, 12-26 21:00:10 to 21:35:00, from one instance, with gaps between 9.99 and 10.01 s, on a standard WebSocket whose client sent nothing (`day1-b`, `f10.jsonl`). The 268.8 GB-s counted is exactly 35 minutes at 128 MB.

### F12. CPU in one invocation

**Settled: 40 ms and more succeed.** (`day1-b`, `f12.jsonl`, 12-26 19:15)

- Two repetitions took 34.8 ms on the runner. The object completed 2, 4, 8 and 16, over HTTP and over a WebSocket, and parsed the stored 500-stroke board once and four times.
- The dashboard shows a highest CPU time (P999) of about 410 ms in that hour, and 0 invocations that exceeded the CPU limit. The CPU time of each call was not read from the stored logs.
- By the brief's rule, this gives the 30 s limit. The probe itself shows only that about 0.4 s is allowed.

### F16. Idle objects

**Settled: not counted**, by both sources. Ten objects got 200 `echo` requests in 19 minutes, with no connection and no timer, and the hour counts 0.072 GB-s (`day1-b`, `f16.jsonl`). Ten objects counted for 19 minutes would be about 1,460 GB-s.

### F19. The largest transaction

**Settled: 5,000 puts succeed in one `transactionSync`**, the largest tried, as do 1,000 and 2,000 (`day1-b`, `f19.jsonl`, 12-26 19:00).

### Time in memory after LIMIT

The driver closed every socket at 20:35, but the API counts 527.8 GB-s more in the next two hours. That is one object in memory for about 69 minutes after 21:00, until about 22:10.

The likely cause is `spare-1`. Its connection broke at 20:29:55 without a close (code 1006) while the burn was running, and the driver opened another. If the object never learned that the first had gone, it stayed in memory with it. The duration counted for the hour 20:00 fits this to within 0.1%. It is an inference: nothing in the logs shows it directly.

For Tandem, it means that the server has to drop silent participants itself, which the plan's in-memory heartbeat does (D4).

### Not probed

- **Four of the Free plan's limits:** the daily limits on requests, on time in memory and on rows read, and the total storage. All four are an accepted unknown (spec Q32). The results for the daily writes say nothing about them.
- **F18**, the largest answer a call between Durable Objects can return. Only route B needs it.

### Deviations from the brief

- Every block was started by hand, not by its schedule.
- C5 was skipped, and day 2 moved from 12-27 to 12-28.
- The burn wrote about 227 times what the brief expected. The brief capped its time, not its number of puts. **The test should not be repeated as it is.**
- RESET failed at 00:01 and was run again at 00:54. NIGHT started at 23:01:48 instead of 22:45, and ended before the alarms ran.
- The driver changed between 2A and 2B (commit `1de7c9d`): 2B's first check used an object that can't start at the limit. The deployed Worker did not change.
- LIMIT waits 5 seconds before each round, so that the driver's own closes are not taken for network trouble.
- Each block has a separate job for its checks, the code is split into more files than the brief lists, and the driver takes the Worker's address only from its secret.
- F12's CPU times were read from the dashboard's chart, not from the stored logs.

### Still to check

1. **Day 1's rows written on the dashboard** (F4, A6).
2. **Whether `setAlarm` at the limit was stored.** The last such call, on `v-setalarm`, set an alarm for 2026-12-29 20:34:40. If the dashboard's count of alarm runs goes from 6 to 7 after that time, it was stored. The Worker has to stay in place until then.
3. **The log of the RESET-only `day3` run**, to confirm the stored value from the log itself.
4. **The deletion of the probe Worker**: not done yet.

## Documentation checks

Read on 2026-12-25 (UTC), from GitHub's and Cloudflare's official pages only. Nothing is filled in from memory.

- **Confirmed**: the page says it. **Contradicted**: the page says something else. **Not documented**: none of the pages read says it, which does not mean it is false.
- **Dates.** Cloudflare's are each page's own "Last updated". GitHub's pages show none, so theirs is the last change to the page's source in GitHub's public `github/docs` repository; text shared between pages can be newer. Cloudflare's API reference and its current agreement show no date.

### Summary

| Result | Points |
|---|---|
| **Contradicted** | GH-2 (2,000 free minutes), X-1 (what happens at the daily write limit) |
| **Not documented** | GH-5, GH-13, GH-14, GH-17, GH-18; CF-1 to CF-5, CF-9, CF-11, CF-13, CF-14, CF-19, CF-20, CF-22, CF-23 |
| **Confirmed** | All the others, some with a limit noted in the row |

**The field query has since passed, so the fallback does not apply** ("The field query", below). On the documentation alone, the probe would run under the fallback (brief, section 5.5): it does not show that the analytics API gives the four figures by hour (CF-19). It does not show that the dashboard does either (CF-1), and for that case section 5.5 says to stop and tell the user before day 1.

### GitHub (section 5.7)

| # | Point | Result | Evidence |
|---|---|---|---|
| GH-1 | A job on a GitHub-hosted runner lasts at most 6 hours | Confirmed | "can run for up to 6 hours of execution time" ([Actions limits](https://docs.github.com/en/actions/reference/limits), 2026-11-12) |
| GH-2 | GitHub Free includes 2,000 Actions minutes a month | **Contradicted** | The allowance is now money, $12 a month on GitHub Free: "expressed as a monetary amount, not a fixed number of minutes" ([GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions), 2026-10-28). `ubuntu-latest` in a private repository is a 2-core Linux x64 machine ([GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners), 2026-11-16), at $0.006 a minute ([Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing), 2026-10-28). $12 therefore buys 2,000 minutes, if nothing else draws on it |
| GH-3 | The allowance is for the whole account, shared by its private repositories | Confirmed | "Usage is charged to the repository owner" ([GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions), 2026-10-28). Cloud sandboxes and Copilot code review in private repositories draw on it too (same page) |
| GH-4 | A job is rounded up to the minute | Confirmed | "up to the nearest whole minute" ([Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing), 2026-10-28) |
| GH-5 | A job is billed for its whole length, waiting included | **Not documented** in those words | Nearest: "based on the total processing time used by each runner type" ([GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions), 2026-10-28). Nothing says that a job waiting inside a step is free |
| GH-6 | With no payment method, runs stop at the allowance instead of being charged | Confirmed | "usage is blocked once you consume the included compute usage" ([GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions), 2026-10-28). What happens to a job already running is not documented |
| GH-7 | Scheduled runs may be delayed or dropped, most of all around the full hour | Confirmed | "High load times include the start of every hour." ([Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows), 2026-12-16) and "some queued jobs may be dropped" ([Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows), 2026-12-16) |
| GH-8 | An artifact's `retention-days` of 30 is allowed | Confirmed | "anywhere between 1 day or 400 days" ([Actions settings for a repository](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/enabling-features-for-your-repository/managing-github-actions-settings-for-a-repository), 2026-12-03), for private repositories. The default is 90, and an artifact can't exceed the repository's own setting |
| GH-9 | Secrets are masked in job logs | Confirmed, with limits | "this redaction is not guaranteed" ([Secrets](https://docs.github.com/en/actions/concepts/security/secrets), 2026-07-24) and "the runner can only redact secrets used within the current job" ([Secrets](https://docs.github.com/en/actions/concepts/security/secrets), 2026-07-24). See "Smaller changes" |
| GH-10 | A workflow gets a repository secret only if it names it | Confirmed | "only read a secret if you explicitly include the secret in a workflow" ([Secrets](https://docs.github.com/en/actions/concepts/security/secrets), 2026-07-24). Repository secrets are read when the run is queued ([Secrets reference](https://docs.github.com/en/actions/reference/security/secrets), 2026-07-16) |
| GH-11 | A workflow can be disabled and enabled by hand in the Actions tab | Confirmed | "You can disable and re-enable a workflow using the GitHub UI" ([Disabling and enabling a workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows), 2026-10-20) |
| GH-12 | A disabled workflow is not started by its schedule | Confirmed | "allows you to stop a workflow from being triggered" ([Disabling and enabling a workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows), 2026-10-20). The page gives scheduled workflows as an example |
| GH-13 | A later push does not enable it again | **Not documented** | The page describes enabling only as something done by hand, by API or by GitHub CLI ([Disabling and enabling a workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows), 2026-10-20) |
| GH-14 | Runs missed while disabled are not made up | **Not documented** | Nothing on [Disabling and enabling a workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows), 2026-10-20, or under `schedule` on [Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows), 2026-12-16 |
| GH-15 | The job's token with `actions: read` can read whether a workflow is disabled | Confirmed | `GET …/actions/workflows/{workflow_id}` needs "read" and takes an installation token, which `GITHUB_TOKEN` is ([Permissions required for GitHub Apps](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps), 2026-11-04). It returns a `state`, one of whose values is "disabled_manually" ([REST: workflows](https://docs.github.com/en/rest/actions/workflows), 2026-07-09) |
| GH-16 | It can read a run's steps with their results | Confirmed | `GET …/actions/runs/{run_id}/jobs` needs "read" ([Permissions required for GitHub Apps](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps), 2026-11-04). Each step has a `name`, `status`, `conclusion` and `started_at` ([REST: workflow jobs](https://docs.github.com/en/rest/actions/workflow-jobs), 2026-07-09) |
| GH-17 | A run uses the variables' values from when it starts | **Not documented** | [Contexts reference](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts), 2026-12-16 describes the `vars` context but not when values are read. Only secrets have a stated time (GH-10) |
| GH-18 | A running job's log can be read live | **Not documented** | "You can see whether a workflow run is in progress or complete" ([Using workflow run logs](https://docs.github.com/en/actions/how-tos/monitor-workflows/use-workflow-run-logs), 2026-07-16). Nothing says that the log of a running step shows as it is written |
| GH-19 | A concurrency group keeps one waiting run, and a newer one cancels it | Confirmed, as the default | "any existing pending job or workflow run in the same group is canceled" ([Control the concurrency of workflows and jobs](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency), 2026-03-13). The option `queue: max` changes this, so the workflows must not set it |
| GH-20 | With `actions: read`, the token can list other workflows' runs, whether they have ended, and when their steps started | Confirmed | `GET …/actions/workflows/{workflow_id}/runs` needs "read" ([Permissions required for GitHub Apps](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps), 2026-11-04) and returns each run's `status` ([REST: workflow runs](https://docs.github.com/en/rest/actions/workflow-runs), 2026-07-09). For steps, see GH-16; `started_at` can be empty, so the guard must handle that |
| GH-21 | For the record: GitHub Free has no environments in private repositories | Confirmed | "GitHub Free plans can only configure environments for public repositories" ([Managing environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments), 2026-12-10) |

### Cloudflare: section 5.7

| # | Point | Result | Evidence |
|---|---|---|---|
| CF-1 | The dashboard shows Durable Objects rows written, rows read, requests and duration by hour | **Not documented** | The page names the steps "View account-level Durable Objects usage." ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08) and "Metrics", but neither these four figures nor any hourly view |
| CF-2 | How far back it does so | **Not documented** | "You can optionally select a time window to query." ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08) No maximum is given. The 32 days on [Workers metrics](https://developers.cloudflare.com/workers/observability/metrics-and-analytics/), 2026-12-17 are for a Worker's own metrics |
| CF-3 | In which time zone | **Not documented** | Nothing on [DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08 or [Workers metrics](https://developers.cloudflare.com/workers/observability/metrics-and-analytics/), 2026-12-17 |
| CF-4 | Calls to the analytics API do not count as requests to the Worker | **Not documented** | Nearest: billed requests are "Inbound requests to your Worker." ([Workers pricing](https://developers.cloudflare.com/workers/platform/pricing/), 2026-12-21) |
| CF-5 | `wrangler tail` does not count as requests to the Worker | **Not documented** | As CF-4. [Real-time logs](https://developers.cloudflare.com/workers/observability/logs/real-time-logs/), 2026-11-30 says nothing about billing |
| CF-6 | `observability` keeps day 2's night until day 3, and day 1's logs until they are read | Confirmed, for 7 days | "Seven days of retention" ([Observability pricing](https://developers.cloudflare.com/observability/pricing/), 2026-12-14) on Free, up to 0.5 GB a day. After the daily amount, new logs are dropped until 00:00 UTC |
| CF-7 | The Workers logs show F12's CPU time per call | Confirmed | "CPU time the invocation used, in milliseconds." ([Workers Logs](https://developers.cloudflare.com/workers/observability/logs/workers-logs/), 2026-12-22) The field is `$workers.cpuTimeMs`, rounded down to whole milliseconds |
| CF-8 | Wrangler uses the file's `account_id` before a stored login | Confirmed | The file's `account_id` or the environment variable comes first; "Otherwise, the account selected for the profile during login." ([Wrangler profiles](https://developers.cloudflare.com/workers/wrangler/profiles/), 2026-08-12) Also: "Wrangler does not fall back to another account." ([Wrangler profiles](https://developers.cloudflare.com/workers/wrangler/profiles/), 2026-08-12) |
| CF-9 | Wrangler uses the file's `account_id` before the environment | **Not documented** | [Wrangler profiles](https://developers.cloudflare.com/workers/wrangler/profiles/), 2026-08-12 puts both in the same step, with no order between them. Outside the documentation, a change merged into Cloudflare's own Wrangler repository on 2026-11-27 says the file's value wins (https://github.com/cloudflare/workers-sdk/pull/17205) |
| CF-10 | A token can have an end date | Confirmed | "Dates selected are defined as 00:00 UTC of that day." ([Restrict tokens](https://developers.cloudflare.com/fundamentals/api/how-to/restrict-tokens/), 2026-04-20) So a token stops at the **start** of its end date. The choices offered are 7, 30 or 90 days, 1 year, or Custom ([Create API token](https://developers.cloudflare.com/fundamentals/api/get-started/create-token/), 2026-12-18) |
| CF-11 | A token can be revoked at once | **Not documented** as immediate | Deleting it is documented: "Destroy a token." ([API: Delete Token](https://developers.cloudflare.com/api/resources/user/subresources/tokens/methods/delete/), no date shown) No page read says how soon it stops working |

### Cloudflare: section 5.4 (the account check)

| # | Point | Result | Evidence |
|---|---|---|---|
| CF-12 | Wrangler takes `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` from the environment | Confirmed | "Wrangler supports the following environment variables" ([Wrangler environment variables](https://developers.cloudflare.com/workers/wrangler/system-environment-variables/), 2026-11-12): both are listed. The token wins over any stored login ([Wrangler profiles](https://developers.cloudflare.com/workers/wrangler/profiles/), 2026-08-12) |
| CF-13 | The account list (`GET /accounts`, or `wrangler whoami`) shows exactly the accounts the token reaches | **Not documented** for a restricted token | "List all accounts you have ownership or verified access to." ([API: List Accounts](https://developers.cloudflare.com/api/resources/accounts/methods/list/), no date shown) It does not say whether a token limited to one account lists only that one |
| CF-14 | Whether the read-only token needs one more permission for it | **Not documented** for the list | [API: List Accounts](https://developers.cloudflare.com/api/resources/accounts/methods/list/), no date shown names no permission. The call for one account, `GET /accounts/{account_id}`, accepts `Account Settings Read` or `Workers Tail Read`, among others ([API: Account Details](https://developers.cloudflare.com/api/resources/accounts/methods/get/), no date shown) |
| CF-15 | The deploy token can list the account's Workers | Confirmed | `GET /accounts/{account_id}/workers/workers` accepts `Workers Scripts Write` or `Workers Tail Read` ([API: List Workers](https://developers.cloudflare.com/api/resources/workers/subresources/beta/subresources/workers/methods/list/), no date shown). The older `…/workers/scripts` list is marked deprecated |
| CF-16 | The read-only token can tail | Confirmed | `Workers Tail Read` is an accepted permission for starting a tail ([API: Start Worker Tail](https://developers.cloudflare.com/api/resources/workers/subresources/scripts/subresources/tail/methods/create/), no date shown) |

CF-15 also means that **the read-only token can list the account's Workers**, so the "no other Worker" check could run in every workflow, not only in `deploy` and `delete`.

### Cloudflare: section 5.5 (the figures)

| # | Point | Result | Evidence |
|---|---|---|---|
| CF-17 | The API has datasets for Durable Objects | Confirmed | `durableObjectsInvocationsAdaptiveGroups`, `durableObjectsPeriodicGroups`, `durableObjectsStorageGroups` and `durableObjectsSubrequestsAdaptiveGroups` ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08) |
| CF-18 | The permission the token needs | Confirmed: `Account Analytics Read` | "select Account in the first drop-down list" ([Analytics API token](https://developers.cloudflare.com/analytics/graphql-api/getting-started/authentication/api-token-auth/), 2026-04-23), then "Account Analytics", then "Read" |
| CF-19 | The API gives rows written, rows read, requests and duration **by hour** | **Not documented** | [DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08 shows `requests` (no hour) but names no field for rows written, rows read or duration. For the fields it says "Use GraphQL Introspection to get information on the fields" ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08), which takes a token and an account |
| CF-20 | The field names | **Not documented** for rows and duration | As CF-19 |
| CF-21 | The dashboard and the API are separate sources | See the note below | "charts are queried from Cloudflare's GraphQL Analytics API" ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08) |
| CF-22 | How far back the API reaches (2 days, up to 8) | **Not documented** for these datasets | Each has its own limit, readable with a token: "how far back in time a query can read" ([GraphQL settings node](https://developers.cloudflare.com/analytics/graphql-api/features/discovery/settings/), 2026-11-23). The 31 days on [GraphQL API limits](https://developers.cloudflare.com/analytics/graphql-api/limits/), 2026-11-23 are for "adaptive" datasets only |
| CF-23 | How late an hour's figures appear | **Not documented** for Durable Objects | Nearest, for Workers: "a slight delay in aggregation and metrics delivery" ([Workers metrics](https://developers.cloudflare.com/workers/observability/metrics-and-analytics/), 2026-12-17) |

**CF-21.** The dashboard's charts read the same API. Section 8 weighs the two hour by hour as if they were independent. Agreement between them shows that the figure was read correctly, not that Cloudflare counted correctly.

### Beyond the listed points: what the documentation now says about the limit itself

| # | Point | Result | Evidence |
|---|---|---|---|
| X-1 | Section 1: Cloudflare's documentation does not say what happens at the daily limits | **Contradicted in part** | At the daily limit on rows read or written, objects "cannot start until the limits reset" ([DO pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/), 2026-12-23). Requests that need to start one fail, "even if they do not access storage" ([DO pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/), 2026-12-23) |
| X-2 | Not in the brief: starting `wrangler tail`, or opening the dashboard's live logs, can restart running objects | New | "Enabling wrangler tail or Cloudflare dashboard logs requires a software update." ([DO known issues](https://developers.cloudflare.com/durable-objects/platform/known-issues/), 2026-10-30) The same paragraph says that a software update may replace an object |
| X-3 | Not in the brief: a tail shows what a WebSocket handler logs only once the socket closes | New | "hidden until the WebSocket client closes the connection" ([Real-time logs](https://developers.cloudflare.com/workers/observability/logs/real-time-logs/), 2026-11-30) |

X-1 was added on 2026-12-23 (https://github.com/cloudflare/cloudflare-docs/pull/36733), the day after `provider-facts.md` was checked, so sections 2 and 3 of that file are out of date. What happens to an object that is **already running** is still not documented, so the probe's main question stands.

### Token permissions (section 4)

Names as Cloudflare's token page shows them. The API and the template list say "Write" where the page says "Edit" ([API token permissions](https://developers.cloudflare.com/fundamentals/api/reference/permissions/), 2026-12-18).

**Read-only token**, three permissions, all under Account:

| Permission | For |
|---|---|
| **Account Analytics Read** | The analytics API (CF-18) |
| **Workers Tail Read** | `wrangler tail` (CF-16); it also lists the account's Workers (CF-15) |
| **Account Settings Read** | The account check. Cloudflare's own deploy template includes it; that the account list needs it is not documented (CF-14) |

**Deploy token**: the template is still called "Edit Cloudflare Workers". It grants ([API token templates](https://developers.cloudflare.com/fundamentals/api/reference/template/), 2026-04-20):

| Scope | Permissions |
|---|---|
| Account | **Workers Scripts Edit**, **Workers KV Storage Edit**, **Workers R2 Storage Edit**, **Workers Tail Read**, **Account Settings Read** |
| Zone | **Workers Routes Edit** |
| User | **User Details Read**, **Memberships Read** ("User Memberships Read" in the template list) |

The probe uses no KV, R2 or routes, so those three could be removed when the token is created. Which permissions `wrangler deploy` and `wrangler delete` need at the least is not documented on the pages read.

### A second free account for testing (section 4, step 1)

**Result: allowed by the documentation; two clauses of the agreement are for the user to read.** This is a reading of the pages, not legal advice.

- **More than one free account is a documented feature**: "You can create up to five additional Free accounts." ([Create account](https://developers.cloudflare.com/fundamentals/account/create-account/), 2026-09-17) The page describes it for an existing user, who must be at least seven days old and a Super Administrator. It says nothing against a separate sign-up with another email, which is what step 2 plans, nor does it mention it.
- **The agreement has no clause against holding several accounts** ([Self-Serve Subscription Agreement](https://www.cloudflare.com/terms/), no date shown). Two of its restrictions (2.2.1) touch the probe:
  - (c) forbids use that "is intended to circumvent Service-specific usage limits, quotas" ([Self-Serve Subscription Agreement](https://www.cloudflare.com/terms/), no date shown). The probe reaches a limit to see what happens and gains no capacity for Tandem, but the clause has no exception for tests.
  - (e) forbids scripts that "produce multiple accounts, generate automated searches, requests or queries" ([Self-Serve Subscription Agreement](https://www.cloudflare.com/terms/), no date shown). The user creates the account by hand, but the driver does send automated requests, to the probe's own Worker. Read literally, the clause could cover any load test.
- **Benchmark tests are expressly permitted** (2.2.2). Whoever publishes the results must also make available "all information necessary to replicate such benchmark tests" ([Self-Serve Subscription Agreement](https://www.cloudflare.com/terms/), no date shown). This matters if this file is ever public while `tandem-probe` stays private.
- **A new version applies from 2027-01-15** ([the same agreement from 2027-01-15](https://www.cloudflare.com/terms-update/), effective 2027-01-15). These clauses read the same in it.

If the user wants certainty about (c) and (e), only Cloudflare can give it.

## The field query (brief, section 5.5)

Run on 2026-12-25 by `fields.yml` in the probe's repository, run ID 51728812503, with the read-only token. It sent nothing to a Worker; none was deployed yet. What the API says of itself counts as its documentation (the user's decision with change 1).

**It passed: all four figures are available by UTC hour, so the analytics API is the primary source and the probe does not run under the fallback.** This settles CF-19, CF-20 and CF-22 for this account.

| Figure | Dataset and field | The API's description | Trial query by `datetimeHour` |
|---|---|---|---|
| Rows written | `durableObjectsPeriodicGroups`, `sum.rowsWritten` | "Sum of rows written (by sqlite backed DOs)" | Accepted |
| Rows read | `durableObjectsPeriodicGroups`, `sum.rowsRead` | "Sum of rows read (by sqlite backed DOs)" | Accepted |
| Requests | `durableObjectsInvocationsAdaptiveGroups`, `sum.requests` | "Sum of requests" | Accepted |
| Duration | `durableObjectsPeriodicGroups`, `sum.duration` | "Sum of Duration - GB*s, weighted by the configured Durable Object memory limit" | Accepted |

- **How far back:** 90 days, and up to 32 days in one query, for all four datasets. Moving day 2 by up to 7 days is within reach.
- **The account check** passed with the read-only token: the account list showed exactly the one account the token is limited to (CF-13, CF-14, for this token), and the account held no other Worker.
- **Still unknown:** how late an hour's figures appear (CF-23), and everything about the dashboard's hourly view (CF-1 to CF-3).
- The trial queries ran on an empty account, so they show that the API accepts them, not that its figures are right.

## What the contradicted and undocumented points change in the brief

### To decide before the code is written

**1. X-1: objects can't start once the day's writes are used up.** As written, day 2 depends on objects starting after that moment. If the documentation is right:

| Part of the brief | What would happen | Possible change |
|---|---|---|
| `burn-check` (section 7, "LIMIT in detail", point 3) | It has no open socket, so it leaves memory 70 to 140 s after its set-up ([DO lifecycle](https://developers.cloudflare.com/durable-objects/concepts/durable-object-lifecycle/), 2026-12-22). Its put then fails because it can't start, probably with another error than `burn`'s. "Used up" needs the same error from both, so the burn would go on for its hour and **day 2 would be abandoned** | Keep a socket with an `echo` open to it, as for the `v-` objects |
| `v-new` (LIMIT) | It is first opened after the limit, so its socket can't open: "not settled" (section 8, line 1). Any "not settled" goes back to the user (section 10), so **route A could never come out** | Take it out of the ten verdicts, and record it as the check of X-1 |
| REPEAT, 21:00 | Its objects have left memory and can't start. Either REPEAT counts as skipped, or every verdict differs from LIMIT's and becomes "not settled" | Repeat on sockets kept open since LIMIT, or drop REPEAT |
| NIGHT, the 23:00 alarms (`a1`, `a3`) | They probably don't run, since their objects must start. The documentation doesn't mention alarms here | Keep it; expect no run, and record when they do run |
| Section 1 | Its statement that the documentation doesn't say is out of date | Correct it |

It also reaches beyond the brief, to the plan and the spec. Once the day's writes (or reads) are used up, **a room that is not already in memory can't be opened until 00:00 UTC**, on route A or B. The daily limit on reads, one of the four accepted as unknown (spec Q32), is now partly documented.

**2. CF-1, CF-19, CF-20: no hourly figures in the documentation, from either source.** Under section 5.5 this is the fallback with no hourly view on the dashboard: whoever runs the probe stops and the user decides whether to go on. F4 (and with it A6), F9 and F16 depend on it. The documentation points to a way to find out: once the account and the read-only token exist, one introspection query lists the real fields, and the settings node gives how far back they reach. If the user accepts that as the check, it replaces the documentation for CF-19, CF-20 and CF-22, and can be done before the driver is written.

### To correct in the brief

| Point | Change |
|---|---|
| GH-2 (minutes are now dollars) | Sections 4 (step 4), 5.7 and 7 (Budget) should count in dollars, as GitHub's usage page may. At $0.006 a minute: the probe, about $6.00 (1,000 minutes), or $7.20 with one abandoned day 2; needed before day 1, **$8.40 left of $12** (1,400 minutes, so no more than $3.60 used); before a moved day 2, $2.10 (350 minutes). Copilot code review and cloud sandboxes also use it up |
| CF-13, CF-14 (the account list) | Give the read-only token `Account Settings Read`. The check already stops unless exactly one account is listed, so if the list behaves otherwise the run stops safely. The first `deploy` run shows it for the deploy token; the read-only token should have a trial run before day 1 |
| CF-2, CF-3 (the dashboard's reach and time zone) | Nothing new: section 4, step 7 already has the user look after the deploy. That look is now the only source |
| CF-22, CF-23 (how far back, how late) | Nothing new if the settings node shows at least 8 days. The lateness stays unknown until day 1, which C5's decision already allows for |

### No change needed, or a small precaution

| Point | Why |
|---|---|
| GH-5 (waiting is billed) | The budget already assumes it, which is the safe side |
| GH-13 (a push does not enable again) | Check that the five block workflows are still disabled after every push, not only the first. `deploy.yml` checks it too |
| GH-14 (missed runs are not made up) | A run made up on another date would stop at the date gate; on the same date, the duplicate guard stops a second one |
| GH-17 (when variables are read) | `PROBE_RUN_C5` is set by 17:20 and block 1B is due at 17:27, so either reading gives the same value. Don't change a variable while a run that uses it is waiting |
| GH-18 (live logs) | Look at the first `check` run while it is running. If its log doesn't show live, the user reads C1's hour on the dashboard on day 1 whatever the log says, as under the fallback |
| CF-4, CF-5 (API calls and tails as requests) | Even if counted, they are few against the 100,000 requests a day |
| CF-9 (file before environment) | In the workflows both hold the same ID. It matters only on the user's computer, if `CLOUDFLARE_ACCOUNT_ID` is set there: check that it is not. Section 5.1 sends this point back to the user only if the file does **not** win, and Cloudflare's own repository says it does |
| CF-11 (revoked at once) | Removing the secret from GitHub already stops the workflows from using the token. The token's short end date is the second protection |

### Smaller changes, from confirmed points

- **CF-10**: the read-only token ends at 00:00 UTC at the start of its end date. Set the date to the day **after** the last one it is needed.
- **X-2**: nobody opens the dashboard's live logs, or starts a tail, while F7, F10 or LIMIT runs: it could restart the objects and look like a reset caused by the limit. NIGHT's tail starts after LIMIT and REPEAT, so it can stay.
- **X-3**: in S0, only the HTTP `echo` is sure to show in the tail at once. The WebSocket's shows after it closes.
- **GH-9**: GitHub masks exact values, and only secrets the job uses. The Worker's address is masked as a whole, but its host name or subdomain alone is not. Each workflow should mask those too, with `::add-mask::`.
- **CF-15**: use the current Workers list, not the deprecated one.
- **CF-6**: logs last 7 days, so F12's CPU times must be read within a week of day 1. Section 4, step 8 already has them read the next day.
