# Probe 006: change 1 to the brief

Date: 2026-12-24. Status: **approved by the user on 2026-12-24** ("approve change 1 to the probe brief"), with the five decisions below. Written into `probe.md`, whose status is approved again. (Edits 54 and 56 show its status line as it was before this approval.)
Comes from: the documentation checks (`provider-probe-results.md`) and the user's answer to them the same day (redesign day 2, add the API field query and the dollar budget).

Nothing has been committed, and no account, repository or code exists. The text approved on 2026-12-24 was never committed, so the exact edits at the end (73) are the way back to it.

## What changes

**A. Day 2.** Cloudflare now documents that, once the day's writes are used up, an object that is not in memory can't start. As approved, day 2 needed several objects to start after that moment.

| Before | Now |
|---|---|
| `burn-check` was idle when it was needed | `burn` and `burn-check` have an open socket from before the burn |
| "Used up" needed the same error four times | Four failures, whatever the errors: a write that resets its object may be followed by "can't start" |
| If running objects could go on writing past the limit, the burn would never see a failure, and every day 2 would be abandoned | A new object is tried every 5 minutes; if new ones can't start while writes still work, that counts as reaching the limit |
| REPEAT at 21:00, on objects that would have left memory | **Round 2** straight after round 1, on the same open sockets, with two spare objects for operations that lost theirs |
| `v-new` was one of ten verdicts, and could only come out "not settled", which ruled out route A | Nine verdicts. Two **start checks** (`start-new`, `start-old`) are recorded apart and choose no route |
| NIGHT expected the 23:00 alarms to run | It also records whether they run after 00:00 UTC; block 3 checks again |

LIMIT now takes at most 75 minutes instead of 70, and block 2A ends by about 20:45 UTC with the slowest burn instead of 21:15.

**B. The field query.** A new workflow, `fields.yml`, asks the analytics API which fields it has, by which times they can be grouped and how far back they reach. It runs before the driver is written, in a first small push of its own. What the API says of itself counts as its documentation. The fallback applies only if the query fails.

**C. Dollars.** GitHub's allowance is $12 a month. The probe needs about $6.00, or $7.20 with one abandoned day 2, and **$8.40 left before day 1**.

**D. Corrections** from the documentation checks: the exact token permissions; the read-only token's end date, 15 days after day 1; the "no other Worker" check in every workflow that uses a Cloudflare token; masking of the Worker's host name and subdomain; no live logs while F7, F10 or LIMIT runs; and, for each undocumented point, what is done about it.

## What approving this decided

1. **What the API says of itself counts as documentation.** Without this, the probe runs under the fallback.
2. **Round 2 replaces REPEAT.** It comes minutes after round 1, not up to an hour or more later, so it rules out a chance event but not a slow change during the evening.
3. **Day 2 may use up to about 8,100 GB-s of time in memory**, under a new ceiling of 9,000. The old ceiling was 6,500; the plan's limit is 13,000 a day.
4. **The start checks choose no route**, since both routes need objects that can start.
5. **If running objects go on writing past the limit**, the result goes back to the user, because condition A1 is worded for a write that fails.

Unchanged: the three days, the two blocks, the burn's one hour, the sockets kept open, how the two sources are weighed, the seven days for moving day 2, the tokens' handling, and the rule that two differing verdicts are "not settled".

## Not in this change

- **The spec and the plan.** If the documentation is right, a room nobody is in can't be opened once the day's writes or reads are used up, until 00:00 UTC, on either route. The server could not answer at all, so the can't-load message (FR-20, FR-21) might not show. The spec's text on the limits (Context, Q32) and the plan's (D14 included) were written before this was documented. Whether to change them now or after the probe is the user's decision (recorded as the plan's open Q10).
- **Text that was out of step**, brought up to date on 2026-12-24 after the approval: `plan.md` ("The probe and the routes": minutes, block 2A's end, "LIMIT and its repeat", the used-up rule, "may fail with an error"; also P12), `memory-update-3.md` (edit 1's rows on the blocks, the figures and `tandem-probe`; edit 3), and `provider-facts.md` (sections 2 and 3).

## Exact edits

Generated from the edits themselves. Putting every "Old" back in place of its "New" gives the text approved on 2026-12-24.

### A. Day 2

**1. Section 1**

Old:

> Cloudflare's documentation does not say what happens at the Free plan's daily limits ("further operations on your Durable Objects may fail with an error", `provider-facts.md` §2, §3).

New:

> Cloudflare's documentation says only part of what happens at the Free plan's daily limits. In general, "further operations on your Durable Objects may fail with an error" (`provider-facts.md` §2, §3). Since 2026-12-23 it also says that, once the day's rows written or rows read are used up, an object that is not in memory "cannot start until the limits reset" (`provider-probe-results.md`, X-1). What happens to an object **already running**, which is what a room in use is, it does not say.

**2. Section 2, F2/F3**

Old:

> Does a failed transaction leave storage unchanged? | Decides route A or B (plan A1, A2) |

New:

> Does a failed transaction leave storage unchanged? All this for objects **already running** when the writes run out | Decides route A or B (plan A1, A2) |

**3. Section 2, "Also recorded"**

Old:

> Also recorded, as evidence for plan D14: whether an alarm that comes due while the day's writes are used up runs, what its `kv.put` and `setAlarm` do, whether a throwing handler is retried; and whether an alarm at 00:05 UTC, just after the reset, can write and set its next alarm.

New:

> Also recorded:
> - **The start checks:** whether an object that is not in memory can start once the day's writes are used up, one never written and one written earlier. The documentation says neither can (section 1). It matters for opening a room nobody is in, on route A and route B alike, so it chooses no route (section 10).
> - **As evidence for plan D14:** whether an alarm that comes due while the day's writes are used up runs, although its object would have to start; if not, whether it runs after 00:00 UTC, and when; what its `kv.put` and `setAlarm` do; whether a throwing handler is retried; and whether an alarm at 00:05 UTC, just after the reset, can write and set its next alarm.

**4. Section 5.3, "Writes used up"**

Old:

> which runs only if the driver reported that LIMIT used up the writes, finished its ops and found the writes still failing right after them (section 7, "LIMIT in detail")

New:

> which runs only if the driver reported that LIMIT reached the limit, finished round 1 and found the same sign of the limit right after it (section 7, "LIMIT in detail")

**5. Section 6, Worker**

Old:

> (for example because the object was reset)

New:

> (for example because the object was reset, or can't start)

**6. Section 7, Budget, duration**

Old:

> - **Duration**, each day: keep under about 6,500 GB-s (one object in memory for one hour at 128 MB is about 460 GB-s; under 14 object-hours in all), so the duration limit never confounds the writes limit: no WebSocket stays open longer than its step needs. Day 2 at its longest: the nine `v-` objects set up beforehand and the `burn` object in memory for LIMIT's full 70 minutes, about 11.7 object-hours; `v-new`, `burn-check`, REPEAT (each object only for its own op), the set-up, the alarms before 00:00 UTC and up to 140 s in memory after each use (PF10), about 2 more. In all about 13.7 object-hours, about 6,300 GB-s (LIMIT's `echo` every 10 s adds nothing: an object with an open socket is charged anyway, PF10): within the 6,500, and well within the Free plan's 13,000 a day.

New:

> - **Duration**: keep under about 6,500 GB-s a day, and under about **9,000** on day 2 (one object in memory for one hour at 128 MB is about 460 GB-s), so the duration limit, 13,000 a day, never confounds the writes limit: no WebSocket stays open longer than its step needs. Day 2 at its longest: LIMIT's 13 objects with a socket (nine `v-`, two spares, `burn`, `burn-check`) in memory for its full 75 minutes, about 16.3 object-hours; the start checks, the set-up, the alarms before 00:00 UTC and up to 140 s in memory after each use (PF10), about 1.3 more. In all about 17.6 object-hours, about 8,100 GB-s (LIMIT's `echo` every 10 s adds nothing: an object with an open socket is charged anyway, PF10).

**7. Section 7, Budget, requests**

Old:

> LIMIT's `echo` every 10 s on nine sockets is about 3,800 messages in 70 minutes: about 190 requests at 20 messages to 1 (plan, Figures), and still under 10,000 in all if each counted as one. Reading the analytics API and tailing are calls to Cloudflare's API, taken not to count as requests to the probe's Worker (section 5.7).

New:

> LIMIT's `echo` every 10 s on 13 sockets is about 5,900 messages in 75 minutes: about 290 requests at 20 messages to 1 (plan, Figures), and still under 10,000 in all if each counted as one. Whether reading the analytics API and tailing count as requests to the Worker is not documented; at most a few hundred a day, they change nothing against the 100,000.

**8. Section 7, Budget, block minutes**

Old:

> 2A about 170 (a slow burn fits before REPEAT, so it adds nothing; 225 at the very most), 2B about 145, 3 about 15: about 880.

New:

> 2A about 140 with the slowest burn (215 at the very most, if it starts late), 2B about 145, 3 about 15: about 850.

**9. Section 7, Blocks, 2A**

Old:

> | D1FIG at once, SETUP 19:00, LIMIT 19:30, REPEAT 21:00 | About 21:15, also with a slow burn; 22:10 at the latest, when the driver ends the block whatever is running |

New:

> | D1FIG at once, SETUP 19:00, LIMIT 19:30 | About 20:45 with the slowest burn; 22:10 at the latest, when the driver ends the block whatever is running |

**10. Section 7, Blocks, block 3**

Old:

> | 3 | `day3.yml` | `7 9 * * *` | FIG3, A2GET | About 09:20 |

New:

> | 3 | `day3.yml` | `7 9 * * *` | FIG3, ALARMS | About 09:20 |

**11. Section 7, Blocks, why two**

Old:

> 2A from 18:27 to about 21:15 UTC and 2B from 22:13 to about 00:35 UTC; the gap between them is not billed.

New:

> 2A from 18:27 UTC (to about 20:45 since change 1; about 21:15 when decided) and 2B from 22:13 to about 00:35 UTC; the gap between them is not billed.

**12. Section 7, late steps, LIMIT**

Old:

> Its at most 70 minutes and REPEAT then end by 22:10, before block 2B starts at 22:13, and the writes are used up by 21:45 at the latest, well before the 23:00 alarms.

New:

> Its at most 75 minutes then end by 22:00, before block 2B starts at 22:13, and the writes are used up by 21:45 at the latest, well before the 23:00 alarms.

**13. Section 7, late steps, REPEAT**

Old:

> - **REPEAT** runs at 21:00, or as soon as LIMIT has ended if that is later, and is skipped if it can't start by 22:00. It can't be moved on its own, since it needs the writes used up: a skip is a deviation.

New:

> - **LIMIT's round 2** can't be moved on its own, since it needs the sockets and the writes used up: if it doesn't run, that is a deviation, and round 1 decides alone (section 8).

**14. Section 7, abandoned, conditions**

Old:

> Day 2 is abandoned if the burn has not used up the writes within its hour, if the check right after LIMIT's ops shows that they were not used up after all ("LIMIT in detail", below),

New:

> Day 2 is abandoned if the burn's hour ends with no sign of the limit, if the check right after LIMIT's round 1 no longer shows it ("LIMIT in detail", below),

**15. Section 7, abandoned, what is skipped**

Old:

> - REPEAT, block 2B (NIGHT, RESET) and block 3 are skipped: without the writes used up they show nothing.

New:

> - LIMIT's round 2, block 2B (NIGHT, RESET) and block 3 are skipped: without the writes used up they show nothing.

**16. Section 7, abandoned, alarms**

Old:

> they are over by about 01:05 UTC, write a handful of rows, and are other objects

New:

> they are over by about 01:05 UTC (later, at a time that is not documented, if their objects can't start before 00:00 UTC), write a handful of rows, and are other objects

**17. Section 7, SETUP**

Old:

> Write one key on each of `v-getalarm`, `v-get`, `v-list`, `v-tx1`, `v-tx1send`, `v-bare`, `v-async`, `v-setalarm`, `burn-check`; 100 keys on `v-deleteall` |

New:

> Write one key on each of `v-getalarm`, `v-get`, `v-list`, `v-tx1`, `v-tx1send`, `v-bare`, `v-async`, `v-setalarm`, `burn-check` and `start-old`; 100 keys on each of `v-deleteall`, `spare-1` and `spare-2`. `start-old` is then left alone, so that it leaves memory |

**18. Section 7, LIMIT row**

Old:

> Open a WebSocket to each `v-` object of SETUP. Then **the burn, one hour at most** (the user's decision, 2026-12-24): `put` overwrites on a `burn` object until the writes are used up, as "LIMIT in detail" below defines it. The WebSockets opened before it stay open throughout, with an `echo` every 10 s, and until the ops below are done. Within 5 minutes of the writes being used up, **ten ops, one per object**, each sent on that object's own WebSocket and checked as "LIMIT in detail" says, in this order: `v-getalarm`: `getAlarm`; `v-get`: `get`; `v-list`: `list`; `v-tx1`: `tx1`; `v-tx1send`: `tx1send`; `v-bare`: `bare`; `v-async`: `async`; `v-setalarm`: `setAlarm`; `v-deleteall`: `deleteAll`, with a `list` as part of its check; `v-new`, an object never written, whose WebSocket is opened just before its op: `list`. Then check that writes still fail, and close every WebSocket: at most 70 minutes after the step started. **If the writes are not used up after one hour of burn**: stop, close every WebSocket, record the puts committed and the time each transaction took, and abandon day 2 (above) |

New:

> Open a WebSocket to each of the 13 objects that must be running when the writes run out: the nine `v-` objects of SETUP, `spare-1`, `spare-2`, `burn` and `burn-check`. Then **the burn, one hour at most** (the user's decision, 2026-12-24): `put` overwrites on `burn` until the limit shows, as "LIMIT in detail" below defines it. The WebSockets opened before it stay open throughout, with an `echo` every 10 s, and until the end of the step. Then, one after the other: **round 1**, nine ops, one per object, each sent on that object's own WebSocket and checked as "LIMIT in detail" says, in this order: `v-getalarm`: `getAlarm`; `v-get`: `get`; `v-list`: `list`; `v-tx1`: `tx1`; `v-tx1send`: `tx1send`; `v-bare`: `bare`; `v-async`: `async`; `v-setalarm`: `setAlarm`; `v-deleteall`: `deleteAll`, with a `list` as part of its check; a check that the limit still shows; **round 2**, the same nine ops again on the same sockets (a spare object for an op that lost its own); **the start checks**, `start-new` and `start-old`; the check that the limit still shows, once more. Then close every WebSocket: at most 75 minutes after the step started. **If the limit has not shown after one hour of burn**: stop, close every WebSocket, record the puts committed and the time each transaction took, and abandon day 2 (above) |

**19. Section 7, LIMIT row, recorded**

Old:

> The puts committed by the time the writes were used up, added up across `burn`'s instances (F4 cross-check), and every failure of the burn, as observed. The UTC time of each |

New:

> The puts committed by the time the writes were used up, added up across `burn`'s instances (F4 cross-check), and every failure of the burn, as observed. For each start check: started or not, the error, the instance. The UTC time of each |

**20. Section 7, REPEAT row**

Old:

> | 21:00 | **REPEAT** the LIMIT ops once (same objects, order and checks), without the burn. Each object's new WebSocket is opened just before its op and closed when its check has ended, so none is ever idle; 5 minutes at most. Just before and just after them, one single put on `burn` and one on `burn-check` | The same. If any of those four puts succeeds, or fails with another error than LIMIT's, the writes were not shown to be used up: REPEAT's results are recorded, give no evidence, and REPEAT counts as skipped. Section 8 says what follows if it differs from LIMIT |

New:

(nothing)

**21. Section 7, NIGHT row**

Old:

> `a1`, `a3` at 23:00 UTC (while writes are used up): did each run, what did `kv.put` and `setAlarm` do, how often was `a3` retried; `a2` at 00:05 UTC: did it write and set its next alarm |

New:

> `a1`, `a3` at 23:00 UTC (while writes are used up): did each run, what did `kv.put` and `setAlarm` do, how often was `a3` retried. Neither object is in memory by then, so by the documentation neither can start: if they don't run at 23:00, whether they run after 00:00 UTC, and when (here, or from ALARMS on day 3). `a2` at 00:05 UTC: did it write and set its next alarm |

**22. Section 7, RESET row**

Old:

> | Writes work again; the time |

New:

> | Writes work again, and objects that had left memory start again; the time. This confirms that what LIMIT met was the daily limit; if they still fail, that is recorded, and LIMIT's results go back to the user before they are used |

**23. Section 7, "LIMIT in detail"**

Old:

> **LIMIT in detail** (the brief's own rules; the one hour and the sockets kept open are the user's decision):
> 1. **The sockets.** On each open `v-` WebSocket the driver sends an `echo` every 10 s until the sockets are closed, except during that object's op and check (4 below). So no object is ever idle for the 70 to 140 s after which it may be evicted (PF10), and no connection goes silent; Tandem's rooms in use are never silent either (a heartbeat every 10 s). `echo` reads and writes no rows. If a socket closes, or leaves an `echo` unanswered for 30 s, while the burn is still running, the driver logs it, opens a new one to the same object at once and logs whether the instance changed.
> 2. **The burn.** One transaction at a time over HTTP: 1,000 puts each until one fails, then 10 each until one fails, then single puts until one fails. A failure is an error the probe answers with: the object's own, or the Worker's answer that its call to the object failed. A timeout or a dropped connection on the runner is not one: the same transaction is sent again. If 100 transactions of 10, or 10 single puts, succeed in a row (more than the transaction that failed before them could have left room for), that failure was not the limit: it is recorded, and the burn goes back to 1,000.
> 3. **Used up** means: three single puts in a row on `burn`, 10 s apart, and then one on `burn-check`, all fail with the same error (name and message, any numbers or identifiers in it aside). Two objects tell the account's limit from trouble in one object, and the 10 s from a passing error; nothing is assumed about the error's text, which is not documented. If one of the four succeeds or fails differently, the burn goes back to 1,000. All this is inside the burn's hour.
> 4. **The ops and their checks** (in REPEAT too). The driver starts on the next object every 10 s, whether or not the one before has answered. On each: its op (after one `echo`, if its socket has just been opened); then its check, which is a `list` for `deleteAll` only, to show whether the keys are gone, an `echo`, and another `echo` 10 s after that one's answer. Opening a socket and each message wait up to 30 s; after that the driver logs "no answer" and goes on to the next. So all ten end within 5 minutes, even if nothing answers. If the socket closes, the check ends there: the driver opens a new one to the same object only to read its instance with one `echo`, which is recorded and never changes the op's verdict (section 8). If an object has no open socket when its op is due, the op is sent on a new one, recorded, and is "not settled".
> 5. **The check after the ops.** Once the last op's check has ended, one single put on `burn` and one on `burn-check`: both must still fail with that same error. If not, the writes were not shown to be used up while the ops ran: the ops' results are recorded but are no evidence, and day 2 is abandoned.

New:

> **LIMIT in detail** (the brief's own rules, rewritten by change 1; the one hour and the sockets kept open are the user's decision). By the documentation, once the day's writes are used up an object that is not in memory can't start. So everything LIMIT needs is already running, with an open socket, before the burn starts; and nothing here relies on the documentation being right.
> 1. **The sockets.** On each of the 13 open WebSockets the driver sends an `echo` every 10 s until the sockets are closed, except during that object's op and check (5 below). So no object is ever idle for the 70 to 140 s after which it may be evicted (PF10), and no connection goes silent; Tandem's rooms in use are never silent either (a heartbeat every 10 s). `echo` reads and writes no rows. If a socket closes, or leaves an `echo` unanswered for 30 s, while the burn is still running, the driver logs it, opens a new one to the same object at once and logs whether the instance changed.
> 2. **The burn.** One transaction at a time over HTTP: 1,000 puts each until one fails, then 10 each until one fails, then single puts until one fails. A failure is an error the probe answers with: the object's own, or the Worker's answer that its call to the object failed. A timeout or a dropped connection on the runner is not one: the same transaction is sent again. If 100 transactions of 10, or 10 single puts, succeed in a row (more than the transaction that failed before them could have left room for), that failure was not the limit: it is recorded, and the burn goes back to 1,000. Every 5 minutes the driver also sends one `echo` over HTTP to an object never used before (`start-b1`, `start-b2`, …), to see whether objects can still start.
> 3. **The limit shows** in one of two ways:
>    - **Writes fail:** three single puts in a row on `burn`, 10 s apart, and then one on `burn-check`, on its socket, all fail. Two objects tell the account's limit from trouble in one object, and the 10 s from a passing error. **The errors need not be the same**: if a failed write resets its object, the next error may be that the object can't start. Each error is recorded. If one of the four succeeds, the burn goes back to 1,000. All this is inside the burn's hour.
>    - **Only starts fail:** the documentation speaks only of objects that have to start, so running ones might go on writing past the limit. If an `echo` to a new object fails with an error the probe answers with, the driver tries two more new objects, 10 s apart; if they fail too while a put on `burn` still succeeds, that is recorded with its time and the puts committed by then, and the burn goes on, in case writes fail later. If the hour ends like that, and three more new objects, 10 s apart, still can't start, the limit counts as reached and the rest of the step runs.
> 4. **The check that the limit still shows**, after round 1 and again at the end, looks for the same sign: after "writes fail", one single put on `burn` and one on `burn-check` must both fail; after "only starts fail", an `echo` to one more new object must fail. If it doesn't show after round 1, the ops' results are recorded but are no evidence, and day 2 is abandoned. If it doesn't show at the end, round 2 and the start checks are recorded, give no evidence, and count as not run.
> 5. **The ops and their checks**, in both rounds. The driver starts on the next object every 10 s, whether or not the one before has answered. On each: its op; then its check, which is a `list` for `deleteAll` only, to show whether the keys are gone, an `echo`, and another `echo` 10 s after that one's answer. Each message waits up to 30 s; after that the driver logs "no answer" and goes on to the next. So a round ends within 5 minutes, even if nothing answers. If the socket closes, the check ends there: the driver tries to open a new one to the same object only to read its instance with one `echo`, which is recorded (that it can't start included) and never changes the op's verdict (section 8). If in round 1 an object has no open socket when its op is due, the op is not sent, and is "not settled".
> 6. **Round 2** tells a real effect of the limit from a coincidence, for example Cloudflare moving an object just then. It starts as soon as the check after round 1 has passed. Each op runs again on its own object, unless that object's socket is no longer open, or round 1's `deleteAll` emptied it: then it runs on a spare, an object with an open socket that no op has touched. The two spares go to the first ops that need one, in this order: `tx1`, `tx1send`, `setAlarm`, `deleteAll`, `getAlarm`, `get`, `list`, `bare`, `async`. An op with no spare left has no round 2.
> 7. **The start checks**, after round 2: one `echo` over HTTP to `start-new`, never used before, and one to `start-old`, written at SETUP and left alone since. "Can't start": the Worker answers that its call to the object failed. "Starts": the object answers, `start-old` from another instance than SETUP's (the same one means it had not left memory: "not settled"). Anything else: "not settled".
>
> Rejected, for change 1: REPEAT at 21:00 as it was, on the same objects, which would have left memory and could not start; keeping the sockets open until 21:00 for it (up to about 4 more object-hours, for no better evidence); no second round (a chance reset would then point to route B by itself); a second set of nine objects for round 2 (about 9 more object-hours, too close to the duration limit).

**24. Section 7, block 3**

Old:

> | Block 3 | **A2GET.** `get` on `a2` (its write after the reset); RESET if it was missed | Replies |

New:

> | Block 3 | **ALARMS.** `list` and `getAlarm` on `a1`, `a2` and `a3`: each run of an alarm left a key with its time, so this shows whether `a1`'s and `a3`'s alarms ran after the reset, and when, also if the tail missed it; RESET if it was missed | Replies |

**25. Section 8, F2/F3**

Old:

> Each of the ten operations gets one verdict, from the replies, instance IDs and close events of day 2's LIMIT and REPEAT steps, and only while the writes were shown to be used up (section 7, "LIMIT in detail"). In each of the two steps, the first line that applies:

New:

> Each of the nine operations gets one verdict, from the replies, instance IDs and close events of LIMIT's two rounds, and only while the limit was shown (section 7, "LIMIT in detail"). In each round, the first line that applies:

**26. Section 8, line 1**

Old:

> the socket couldn't be opened, closed before the op, or left an `echo` before the op unanswered for 30 s; or, in LIMIT, the socket the op used was opened after the burn's last successful put (`v-new`'s apart, which always is); or the socket closed after the op,

New:

> the socket was closed before the op, or left an `echo` before the op unanswered for 30 s; or the socket the op used was opened after the burn's last successful put; or the socket closed after the op,

**27. Section 8, a lost socket**

Old:

> it is recorded, and the one opened in its place counts like the first.

New:

> it is recorded, and the one opened in its place counts like the first.
>
>   **If running objects stop by themselves at the limit** (three or more sockets close, or go silent, after the burn's last successful put and before any op was sent on them, with no failure of the runner's other connections), that is recorded as an observation of its own. Their ops are then "not settled", so it goes back to the user: a room in use would stop on either route.

**28. Section 8, the operation's verdict**

Old:

> **The operation's verdict** is the one both steps give. If they differ, it is "not settled", and both are recorded. "Differ" means a different verdict of the four; another error text within the same verdict is only recorded. If REPEAT was skipped, LIMIT decides alone, and the results file says so. REPEAT never decides alone, since its sockets were opened after the writes ran out. Section 10 says what the ten verdicts lead to.

New:

> **The operation's verdict** is the one both rounds give. If they differ, it is "not settled", and both are recorded. "Differ" means a different verdict of the four; another error text within the same verdict is only recorded. If an op had no round 2 (no spare left, or round 2 gave no evidence), round 1 decides alone, and the results file says so. Round 2 never decides alone. Section 10 says what the nine verdicts lead to.
> - **The start checks.** "Can't start", "starts" or "not settled" for each of `start-new` and `start-old`, as section 7 defines them, with those made during the burn beside them. They are not among the nine verdicts.

**29. Section 8, F7**

Old:

> - **F7.** Held, if at day 2's LIMIT step `tx1send` appeared to succeed,

New:

> - **F7.** Held, if in either round of day 2's LIMIT `tx1send` appeared to succeed,

**30. Section 8, F4 cross-check**

Old:

> (the set-up and the burn; earlier days' writes were reset at 00:00 UTC).

New:

> (the set-up and the burn; earlier days' writes were reset at 00:00 UTC). If only starts failed (section 7, "LIMIT in detail", 3), the puts committed when they were first seen to fail, which is up to 5 minutes late.

**31. Section 9, facts**

Old:

> (F2/F3 per operation, F7, F4, F9, F10, F12, F16, F19, the alarms)

New:

> (F2/F3 per operation, how the limit showed, the start checks, F7, F4, F9, F10, F12, F16, F19, the alarms)

**32. Section 10, A2**

Old:

> A2 on `getAlarm`, `get`, `list` (on both its objects), `setAlarm` and `deleteAll`.

New:

> A2 on `getAlarm`, `get`, `list`, `setAlarm` and `deleteAll`.

**33. Section 10, after the resets**

Old:

> a reset in one of them is recorded and reported, and changes no route.

New:

> a reset in one of them is recorded and reported, and changes no route.
>
> **If the writes never fail** (only starts do), `tx1` and `tx1send` have the verdict "works". A1 as worded is then not observed, so it counts as "not settled" and goes back to the user, with what it would mean: running rooms go on saving past the limit.
>
> **The start checks choose no route**, because both routes need objects that can start. They are reported with the route. If objects can't start, a room nobody is in can't be opened once the day's writes are used up, until 00:00 UTC, on route A or B; and a room whose object is reset then can't come back until 00:00 UTC either. What the spec and the plan do about it is the user's decision, not the probe's.

**34. Section 10, route A**

Old:

> A1 to A7 all hold, and none of the ten operations is "not settled", `bare` and `async` included.

New:

> A1 to A7 all hold, and none of the nine operations is "not settled", `bare` and `async` included.

**35. Section 10, back to the user**

Old:

> or any of the ten operations "not settled".

New:

> or any of the nine operations "not settled".

**36. Section 8, line 2**

Old:

> at any time from the op until the driver closed it.

New:

> at any time from the op until the driver closed it or, in round 1, until it sent round 2's op on it (so one closed socket never counts in both rounds).

### B. The field query

**37. Section 4, step 6**

Old:

> 6. Say yes (or no) to each commit and push of the probe's code that whoever runs the probe proposes. Right after the first push, disable the five block workflows (`day1-a`, `day1-b`, `day2-a`, `day2-b`, `day3`) in the Actions tab; they stay disabled until step 7 enables them.

New:

> 6. Say yes (or no) to each commit and push of the probe's code that whoever runs the probe proposes.
>    - **The first push holds only the field query** (section 5.5). Start `fields.yml` by hand and tell whoever runs the probe when it has ended. The rest of the code is written after its result.
>    - Right after the push that adds the five block workflows (`day1-a`, `day1-b`, `day2-a`, `day2-b`, `day3`), disable them in the Actions tab; they stay disabled until step 7 enables them. After **every** later push, check that they are still disabled: GitHub's documentation doesn't say that a push leaves them so.

**38. Section 5.1, files**

Old:

> | `drive.mjs` | The driver (section 6)

New:

> | `fields.mjs` | The field query (section 5.5): asks the analytics API which fields it has. No dependency; the first file pushed |
> | `drive.mjs` | The driver (section 6)

**39. Section 5.2, read-only token**

Old:

> | The read-only token | The block workflows, `figures.yml` |

New:

> | The read-only token | `fields.yml`, the block workflows, `figures.yml` |

**40. Section 5.3, uploads**

Old:

> The block workflows, `figures.yml` and `deploy.yml` end with `actions/upload-artifact`

New:

> The block workflows, `fields.yml`, `figures.yml` and `deploy.yml` end with `actions/upload-artifact`

**41. Section 5.3, workflows**

Old:

> | `check.yml` | On every push, and by hand | None |

New:

> | `fields.yml` | **By hand only**, before the driver is written | Read-only token | Account check, which is also the first trial of the read-only token; `node fields.mjs` (section 5.5). Its summary lists the fields found and how far back each dataset reaches. Sends nothing to the Worker, which doesn't exist yet |
> | `check.yml` | On every push, and by hand | None |

**42. Section 5.5, "Check before relying on it"**

Old:

> **Check before relying on it.** Before writing the driver, whoever runs the probe checks against Cloudflare's documentation, and records in the results file with each page and its date: that the API gives, for an account's Durable Objects, rows written, rows read, requests and duration **by hour**; the dataset and field names; the permission the token needs; how far back it reaches (day 3 is 2 days after day 1, and up to 8 if day 2 moves); and how late an hour's figures appear. None of this is stated here as a fact: these are **to be checked against Cloudflare's documentation**, as `provider-facts.md` was.

New:

> **Check before relying on it: the field query.** Cloudflare's documentation names the four Durable Objects datasets and the permission (Account Analytics Read), but not the fields for rows written, rows read or duration, nor any figure by hour; for the fields it sends the reader to the API's own description of itself (`provider-probe-results.md`, CF-17 to CF-23). So, before the driver is written, `fields.yml` asks the API, with the read-only token on the probe account, and **what the API says of itself counts as its documentation**. `fields.mjs` makes three requests, none of which reaches a Worker:
> 1. **The fields** (introspection): for `durableObjectsInvocationsAdaptiveGroups`, `durableObjectsPeriodicGroups`, `durableObjectsStorageGroups` and `durableObjectsSubrequestsAdaptiveGroups`, every field with its type and description, and every time field it can be grouped by.
> 2. **The limits** (the settings node), for each of the four: `enabled`, `availableFields`, `notOlderThan` (how far back, in seconds) and `maxDuration` (the widest range one query may ask for).
> 3. **A trial**: yesterday's rows written, rows read, requests and duration by UTC hour, with the fields found. The account is still empty, so no figure is expected; what counts is that the API accepts the query.
>
> **It passes** if each of the four figures has a field that is available to this account and can be grouped by hour (or by a shorter time, added up), and the trial is accepted. The primary source is then the API, as above. If only some of the four pass, the fallback applies to the others. If it fails, the fallback applies to all four. Whoever runs the probe records the fields, the limits and the time of the run in the results file, and tells the user before writing the driver.
> - **How far back:** day 3 is 2 days after day 1, and up to 8 if day 2 moves. If `notOlderThan` is under 9 days, whoever runs the probe says so before day 1, with the latest date day 2 could move to and still have day 1 read on day 3 (for later dates, section 8's rule on earlier readings applies).
> - **How late an hour's figures appear** the query can't show: it stays unknown until day 1, and C5's decision (below) allows for it.

**43. Section 5.5, table, "When"**

Old:

> | When | The documentation does not show that the API gives these figures by hour. Known before day 1 | The documentation shows it, but the API has no figure for an hour when it is needed |

New:

> | When | The field query does not show that the API gives these figures by hour. Known before the driver is written | The field query shows it, but the API has no figure for an hour when it is needed |

**44. Section 5.5, neither has hourly figures**

Old:

> If this is known before day 1, whoever runs the probe stops and tells the user, who decides whether to go on.

New:

> The field query and the user's look at the dashboard both come before day 1, so it is known by then: whoever runs the probe stops and tells the user, who decides whether to go on.

**45. Section 5.6, artifacts**

Old:

> (`deploy-<run ID>` and `figures-<run ID>` for those runs)

New:

> (`deploy-<run ID>`, `fields-<run ID>` and `figures-<run ID>` for those runs)

**46. Section 7, "Before day 1"**

Old:

> The user has done section 4, steps 1 to 5. Whoever runs the probe checks the documentation (sections 5.4, 5.5 and 5.7), writes the code in the clone, and asks the user's yes for each commit and push; `check.yml` must be green on the pushed code.

New:

> The documentation checks are done (section 5.7). In this order: the user does section 4, steps 1 to 5; whoever runs the probe writes `fields.mjs` and `fields.yml` in the clone and, with the user's yes, commits and pushes them; the user starts `fields.yml`; whoever runs the probe reads its result, tells the user whether the API or the fallback applies (section 5.5), and only then writes the rest of the code, asking the user's yes for each commit and push; `check.yml` must be green on the pushed code.

**47. Section 8, fallback**

Old:

> (section 5.5: the documentation does not show that the API gives the figures by hour)

New:

> (section 5.5: the field query does not show that the API gives the figures by hour)

**48. Section 9, documentation checks**

Old:

> The documentation checks of sections 5.4, 5.5 and 5.7, each with its page and that page's date, whether the probe ran under the fallback,

New:

> The documentation checks of sections 5.4, 5.5 and 5.7, each with its page and that page's date (already written, 2026-12-24), the field query's result (the fields, the limits, when it ran), whether the probe ran under the fallback,

### C. GitHub's allowance in dollars

**49. Section 4, step 4**

Old:

> Check that its Actions use only the free minutes (no payment method for Actions overage), and, shortly before day 1, how many of the month's minutes your GitHub account has left (section 7, Budget).

New:

> Check that its Actions use only the free allowance (no payment method for Actions overage), and, shortly before day 1, how much of the month's $12 your GitHub account has left: at least **$8.40** is needed (section 7, Budget).

**50. Section 5.7, GitHub**

Old:

> GitHub Free includes 2,000 Actions minutes a month for the whole account, shared by its private repositories;

New:

> GitHub Free includes $12 of Actions use a month for the whole account, shared by its private repositories (2,000 minutes on this runner; the point as first written said 2,000 minutes);

**51. Section 7, Budget (GitHub Actions)**

Old:

> GitHub Free has 2,000 Actions minutes a month for the whole GitHub account, not per repository: all its private repositories share them, Tandem's own CI, deploy and measure runs included if Tandem's repository is private. A job is billed for its whole length, waiting included (all this to be checked, section 5.7). Estimate:

New:

> GitHub Free includes **$12** of Actions use a month for the whole GitHub account, not per repository: all its private repositories share it, Tandem's own CI, deploy and measure runs included if Tandem's repository is private, and so do Copilot code review and cloud sandboxes in private repositories. This runner costs $0.006 a minute, so $12 is 2,000 minutes. Each job is rounded up to the minute; that waiting inside a job is billed is not documented in those words, and is assumed here (`provider-probe-results.md`, GH-2 to GH-5). Estimate:

**52. Section 7, Budget, small runs**

Old:

> - `check`, `deploy`, `delete` and `figures` runs: about 5 minutes each, about 50 for ten.

New:

> - `fields`, `check`, `deploy`, `delete` and `figures` runs: about 5 minutes each, about 50 for ten.

**53. Section 7, Budget, total**

Old:

> In all about **1,000 minutes**, or about **1,200** if one day 2 is abandoned (its block 2A, up to about 200); a moved or repeated hour-bound step adds up to about 2 hours (3 for C3, C4 or C6, which first write their keys again) and a `figures` run; each further one in the same run, 1 or 2 hours. So before day 1 the account needs about **1,400 minutes left** in the month (no more than about 600 used). If GitHub's usage page shows fewer left, whoever runs the probe stops and tells the user before going on; the same check is made again before a moved day 2 (about 350 minutes).

New:

> In all about **1,000 minutes, $6.00**, or about **1,200, $7.20**, if one day 2 is abandoned (its block 2A, up to about 200); a moved or repeated hour-bound step adds up to about 2 hours, $0.72 (3 hours, $1.08, for C3, C4 or C6, which first write their keys again) and a `figures` run; each further one in the same run, 1 or 2 hours. So before day 1 the account needs about **$8.40 left** in the month (1,400 minutes: no more than about $3.60 of the $12 used). If GitHub's usage page shows less left, whoever runs the probe stops and tells the user before going on; the same check is made again before a moved day 2 (about $2.10, 350 minutes). GitHub's page may show dollars or minutes; both are given here. The allowance is monthly, so a probe that crosses into a new month has a new one for the rest.

### D. Corrections from the documentation checks

**54. Status (line 2)**

Old:

> Status: brief approved by the user on 2026-12-24 ("Approve the brief"); probe not started.

New:

> Status: **draft: change 1 (2026-12-24, `probe-change-1.md`) is written into this text and waits for the user's approval**; the text before it was approved by the user on 2026-12-24 ("Approve the brief"); probe not started.

**55. Status (line 2)**

Old:

> No question is open: the five

New:

> No question of those reviews is open: the five

**56. Status (line 2)**

Old:

> (1) the documentation checks of section 5.7 (with those of sections 5.4 and 5.5), before the code is written, any of which may bring a point back to the user; (2) the user's set-up steps (section 4, steps 1 to 5); (3) the user's yes for each commit and push, and the deploy the user starts (steps 6 and 7).

New:

> (1) the user's approval of change 1, which comes from the documentation checks of sections 5.4, 5.5 and 5.7 (done 2026-12-24, `provider-probe-results.md`); (2) the user's set-up steps (section 4, steps 1 to 5); (3) the field query (section 5.5), before the driver is written; (4) the user's yes for each commit and push, and the deploy the user starts (steps 6 and 7).

**57. Section 4, step 1**

Old:

> 1. Check that Cloudflare's terms allow a second free account used for testing.

New:

> 1. Decide whether Cloudflare's terms allow what the probe does. Its documentation allows additional free accounts; two clauses of its agreement, on getting round usage limits and on scripts that send automated requests, are for you to read (`provider-probe-results.md`, "A second free account for testing"). A new version of the agreement applies from 2027-01-15.

**58. Section 4, step 3**

Old:

> account analytics read and Workers tail read (the read-only permission for `wrangler tail`), plus whatever read-only permission the account check needs; end date two weeks after day 1 (if day 1 is put off, change it too). Then check on Cloudflare's token page that **every** permission it has is read-only. Whoever runs the probe gives the user the exact permission names, this token's and the deploy token's, after checking them against Cloudflare's documentation (section 5.4); none is stated here as a fact. The deploy token is not created yet (step 7).

New:

> three permissions, all under Account: **Account Analytics Read**, **Workers Tail Read** and **Account Settings Read** (names from Cloudflare's documentation, `provider-probe-results.md`, "Token permissions"); end date **15 days** after day 1, because a token stops at 00:00 UTC at the start of its end date, so this one works through the two weeks after day 1 (if day 1 is put off, change it too). Then check on Cloudflare's token page that **every** permission it has is read-only. The deploy token is not created yet (step 7).

**59. Section 4, step 8, first point**

Old:

> If either is not possible in time, the rules in section 7 apply.

New:

> If either is not possible in time, the rules in section 7 apply. At the first of these looks, also see whether the running job's log shows its lines as they are written (the driver writes one every 5 minutes while it waits); GitHub's documentation doesn't say so. If it doesn't, do the two dashboard readings below whatever the log would say, as under the fallback.

**60. Section 4, step 8, C5**

Old:

> If you set nothing, C5 and F19's 5,000 transaction are skipped;

New:

> Once block 1B's run has been created (from 17:27 UTC), don't change it: GitHub's documentation doesn't say when a run reads a variable. If you set nothing, C5 and F19's 5,000 transaction are skipped;

**61. Section 4, step 8, F12 CPU times**

Old:

> in the probe Worker's logs on the dashboard, read the CPU time of each of F12's `cpu` and `readBig` calls (day 1, from 19:15 UTC), if the logs show it. If they don't, note that; F12's verdict doesn't rest on it.

New:

> in the probe Worker's **stored** logs on the dashboard, read the CPU time (`$workers.cpuTimeMs`, whole milliseconds) of each of F12's `cpu` and `readBig` calls (day 1, from 19:15 UTC), if the logs show it. They are kept 7 days. If they don't show it, note that; F12's verdict doesn't rest on it.
>    - **Never open the dashboard's live logs, or start a tail, while F7, F10 (day 1, 19:45 to 21:35 UTC) or LIMIT (day 2, from 19:30 UTC until block 2A ends) runs**: Cloudflare's documentation says that it can replace running objects, which would look like a reset at the limit.

**62. Section 5.1, `account_id`**

Old:

> That wrangler uses the file's `account_id` before anything else is to be checked against Cloudflare's documentation (section 5.7); if it doesn't, back to the user before the code is written |

New:

> Cloudflare documents that wrangler uses the file's `account_id` before a stored login, and that it doesn't fall back to another account. Which wins between the file and the variable `CLOUDFLARE_ACCOUNT_ID` it doesn't document (`provider-probe-results.md`, CF-8, CF-9): so in the workflows both hold the same ID, and before any wrangler command in the clone whoever runs the probe checks that the variable is not set on the user's computer |

**63. Section 5.3, every workflow**

Old:

> so a workflow never runs twice at once.

New:

> so a workflow never runs twice at once (`queue: max` is not set: by default a newer waiting run cancels the one before it). `fields.yml` needs no `npm ci`. Every workflow that has `PROBE_WORKER_URL` first masks the Worker's host name and its `workers.dev` subdomain with `::add-mask::`, since GitHub masks only a secret's exact value.

**64. Section 5.3, duplicate guard**

Old:

> whether it is still running, finished or failed.

New:

> whether it is still running, finished or failed (a step GitHub gives no start time for has not started).

**65. Section 5.4, other Workers**

Old:

> In `deploy.yml` and `delete.yml`, it lists the account's Workers and stops if there is any other than `storage-limits-probe`:

New:

> In every workflow that uses a Cloudflare token, it lists the account's Workers (the current list, `GET /accounts/{account_id}/workers/workers`, not the deprecated `…/workers/scripts`; the read-only token may read it too) and stops if there is any other than `storage-limits-probe`:

**66. Section 5.4, last paragraph**

Old:

> The call it uses (`wrangler whoami`, or the account list of Cloudflare's API), whether the read-only token needs one more read-only permission for it, and that the deploy token can list the account's Workers are **to be checked against Cloudflare's documentation** before the code is written; whoever runs the probe also checks there that wrangler takes `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` from the environment, and the exact names of the tokens' permissions (section 4, step 3). Record in the results file the pages and their dates.

New:

> It uses the account list of Cloudflare's API (`GET /accounts`). **Not documented** (`provider-probe-results.md`, CF-13, CF-14): that a token limited to one account lists only that one, and which permission the list needs. The check stops the run in any other case, so a surprise costs time, not safety. The first run of `fields.yml` shows it for the read-only token and the first run of `deploy.yml` for the deploy token; if either lists anything but the one account, it goes back to the user before going on.

**67. Section 3, other Workers**

Old:

> and every workflow checks that before any other use of its token; the `deploy` and `delete` workflows also stop if the account holds any other Worker, as Tandem's does (section 5.4).

New:

> and every workflow checks that before any other use of its token, and stops if the account holds any other Worker, as Tandem's does (section 5.4).

**68. Section 5.5, the dashboard's hourly view**

Old:

> is checked too, not assumed: in Cloudflare's documentation before the code is written (section 5.7), and by the user looking at it after the deploy (section 4, step 7).

New:

> is not documented, nor how far back it goes or its time zone (`provider-probe-results.md`, CF-1 to CF-3): the user's look after the deploy (section 4, step 7) is the only check of it.

**69. Section 5.7, introduction**

Old:

> ### 5.7 Provider points to check first
> This brief relies on the points below but does not confirm them. Whoever runs the probe checks each **against GitHub's or Cloudflare's documentation** before writing the code, and records the page and its date in the results file. If one is wrong and changes what the user does, what is risked or what counts as evidence, it goes back to the user.

New:

> ### 5.7 Provider points checked first
> **Checked on 2026-12-24** against GitHub's and Cloudflare's documentation; each point's result, page and date are in `provider-probe-results.md`. This text already follows the results. If the code is written more than two weeks later, whoever runs the probe looks again at the pages behind X-1 (what happens at the limit) and GH-2 (GitHub's allowance): the first changed on 2026-12-23. The points checked:

**70. Section 7, S0**

Old:

> | Instance IDs; the `echo`'s log line in the tail. This also shows,

New:

> | Instance IDs; the HTTP `echo`'s log line in the tail (the WebSocket's shows only after its socket closes, as Cloudflare documents). The tail has ended before C1. This also shows,

**71. Section 8, both sources**

Old:

> if not, it is "not settled", and the results file records both figures. Rejected: the API decides; the dashboard decides.

New:

> if not, it is "not settled", and the results file records both figures. Cloudflare documents that the dashboard's charts read this same API (`provider-probe-results.md`, CF-21), so agreement shows that a figure was read correctly, not that Cloudflare counted correctly; the results file says so. Rejected: the API decides; the dashboard decides.

**72. Section 4, "The deploy token, each time", why**

Old:

> Why: as far as the planner and the coordinator recall, GitHub Free has no environments in private repositories (to be checked against GitHub's documentation, section 5.7; nothing here relies on it), and an environment

New:

> Why: GitHub Free has no environments in private repositories (`provider-probe-results.md`, GH-21), and an environment

**73. Section 7, NIGHT row, the tail**

Old:

> If the read-only token can't tail (to be checked against Cloudflare's documentation, section 5.4), the user

New:

> If the read-only token can't tail (Workers Tail Read is documented as enough; S0 shows it on day 1), the user
