Approved by the user on 2026-12-24 ("Approve the change"); applied in spec.md, whose status is approved again. The question put was "Do you approve spec change 2, including the two consequences above?", so the two consequences below (total storage; the two messages) are accepted with it.

# Spec 006 — Change 2 (Q32)
Date: 2026-12-24. Status: pending the user's approval.
Comes from: the user's answer of 2026-12-24 ("Accept all four") on the free plan limits the probe does not test, recorded in the spec as Q32. The gap was found while reviewing the reworked probe brief.

In short: the probe observes what happens at the daily limit on writes (rows written) only. For the other four limits (the daily limits on requests, on time in memory and on reads, and the total storage), what the documentation does not say is recorded as unknown, and the risk is accepted. No functional requirement (FR) changes.

Approving this file approves every change below. Until then spec.md's status is draft, and the plan can't be approved (sdd skill: Change).

Two consequences follow from the accepted risk and were not spelled out when the question was asked. Changes 3, 4, 6 and 7 now state them:
- **Total storage.** The spec counts on boards being deleted after 30 days to free space (Q16's accepted risk; the edge case on full storage). Whether deleting still works once the total storage is full, and frees space at once, is not documented (`provider-facts.md`, sections 2 and 11). If it does not, saving could keep failing in every room, with no recovery by itself.
- **The two messages.** If the provider stops a room at one of these limits instead of returning an error, the not-saved notice or the can't-load message might not show.

Nothing else in the spec changes. Checked and left as they are:
- FR-15, FR-19 and FR-25 (total storage), and FR-20 and FR-21 (daily reads): they say what the system must do when a save or a reading fails. The user accepted that the provider's behaviour is unknown, not that these are dropped. Automated tests check them with failures made on demand.
- FR-12, FR-30 and Q29: they already cover writes and deletions that fail, and never delete a board sooner. Whether the steps arranged for a room nobody is in run at all at a limit is in the new accepted risk (change 4).
- FR-3: a restart, whatever its cause, still brings back the saved board.
- The accepted risk on one client using up the shared limits (Q16): its "until enough boards are deleted" is qualified by the new paragraph right after it.
- US-5 ("behave predictably when a limit is reached"): it is the goal, and stays.
- Spec 001 NFR-4 and Q10 (ordinary statuses at a free-tier limit), as this spec's Context amends them.
- NFR-2's first, third and fourth bullets: thresholds and estimates, not behaviour at a limit.
- Completion criteria for the automated tests on failing saves and reads: they don't depend on how the provider fails.
- FR-25's "a stroke end or a removal applied while such a save is running", its edge case and its completion criterion: the plan's open Q9, which has not been put to the user. This change does not touch those sentences.

## Changes

### 1. Status line (line 2)
- **Old:** `Status: approved (2026-12-22, amended per Q28 to Q31; previously approved 2026-12-22)`
- **New:** `Status: draft (amended per Q32, 2026-12-24, pending the user's approval; previously approved 2026-12-22, amended per Q28 to Q31)`
- **Why:** an approved spec that changes goes back to draft until the user approves the change (sdd skill), as in change 1.

### 2. Context, the paragraph on the free plan
- **Old:** "Over a limit, further operations of that kind fail with an error; the daily limits reset at 00:00 UTC."
- **New:** "Daily limits also apply to requests and to how long rooms are in memory (NFR-2). Over any one of these limits, the provider's documentation says only that further operations "may fail with an error", not which ones or how (`provider-facts.md`, sections 2 and 3, checked 2026-12-22); NFR-2 says what is observed and what stays unknown (Q28, Q32). The daily limits reset at 00:00 UTC."
- **Why:** the old sentence stated as a fact what the documentation does not say: that operations do fail, and only those of the kind whose limit is reached.

### 3. Context, "What P4 still allows", second point
- **Old:** "Every tab in the room is told by the not-saved notice."
- **New:** "Every tab in the room is told by the not-saved notice (when the total storage is full, whether the hosting provider lets this work is not known: accepted risk below; Q32)."
- **Why:** Q32. The sentence describes how far the exception to P4 goes, and one of its cases rests on behaviour that is now an accepted unknown.

### 4. Context, a new accepted risk (after the one on one client using up the shared limits)
- **Old:** none.
- **New:** "**Accepted risk: four limits whose effect is unknown (Q32).** What the hosting provider does at a limit is observed, before the plan is approved, only for the daily writes (NFR-2; Q28). For the other four, the daily limits on requests, on time in memory and on reads, and the total storage, what happens to rooms stays unknown until the live site reaches one:
  - Documented: only that further operations "may fail with an error" (`provider-facts.md`, sections 2 and 3). When a single room's own storage is full, which is a different limit, writes fail with an error the server can catch, and reads and deletions still work (same sections); nothing says that the total storage behaves the same way.
  - Unknown: whether, at these limits, rooms in use keep running, joins succeed, and the steps arranged for rooms nobody is in (FR-12, FR-30) run; and whether, once the total storage is full, deleting boards still works and frees space.
  - No requirement changes. FR-15, FR-19 to FR-21 and FR-25 still say what the system must do when a save or a reading fails at one of these limits, and automated tests check it with failures made on demand (Completion criteria). The risk is that the provider does something else there, for example stops the room instead of returning an error: the room might then not keep working, and the not-saved notice or the can't-load message might not show."
- **Why:** Q32. It says in one place what was accepted, what is documented and what is not.

### 5. NFR-2, second bullet
- **Old:** "…and (2) whether joins, or that timer, fail once a daily limit or the total storage is reached. If FR-15's "keep the room working live" can't be met, that goes back to the user."
- **New:** "…and (2) whether joins, or that timer, fail once the daily limit on writes (rows written) is reached. For the free plan's other four limits (the daily limits on requests, on time in memory and on reads, and the total storage), the plan SHALL state what the documentation says, citing it, and record as unknown what it does not say; no observation is required, and what stays unknown is an accepted risk (Context; Q32). If FR-15's "keep the room working live" can't be met, that goes back to the user."
- **Why:** Q32. The old text asked for every limit to be established, which neither the documentation nor the probe does. The rest of the bullet is unchanged.

### 6. Edge cases, "Saving fails", the total storage is full
- **Old:** "…a small save that would fit does not hide the notice (FR-15, FR-25)."
- **New:** "…a small save that would fit does not hide the notice (FR-15, FR-25). Whether the hosting provider lets this work then, deleting included, is not known (Context: accepted risk; Q32)."
- **Why:** Q32. The case describes a recovery that relies on deletions working when the total storage is full.

### 7. Edge cases, "Reading fails", the day's reads are used up
- **Old:** "Rooms that have participants need no reading and are unaffected."
- **New:** "Rooms that have participants need no reading, so failing reads alone do not affect them. Whether the hosting provider fails only reads then, and in a way that lets the server answer, is not known, here and in the next case (Context: accepted risk; Q32)."
- **Why:** Q32. "Are unaffected" stated as a fact what the documentation does not say. The next case is a restart while the day's reads are used up.

### 8. Completion criteria, the point on what automated tests alone check
- **Old:** "…FR-25 to FR-30 and NFR-4 are checked by automated tests only."
- **New:** "…FR-25 to FR-30 and NFR-4 are checked by automated tests only. Those tests make saving and reading fail on demand; how the hosting provider itself fails is observed for the daily writes only (NFR-2; Q28), and for the other four limits is an accepted unknown (Context; Q32)."
- **Why:** Q32. It says what those tests don't prove, so that passing them is not read as evidence of the provider's behaviour.

### 9. Open questions, the introduction
- **Old:** "…were answered on 2026-12-22 and amend it. No question is open."
- **New:** "…were answered on 2026-12-22 and amend it. Q32, raised by the review of the plan's probe, was answered on 2026-12-24 and amends it too. No question is open."
- **Why:** records the new round.

### 10. Open questions, Q28
- **Old:** "…(d) not finding out."
- **New:** the same, followed by "Narrowed by Q32 (2026-12-24): only the daily limit on writes is observed; what happens at the other four limits stays unknown, an accepted risk."
- **Why:** Q28 speaks of "a free plan limit" in general.

### 11. Open questions, new Q32 (after Q31)
- **Old:** none.
- **New:** a round "Raised by the review of the plan's probe; answered by the user on 2026-12-24. It amends the approved spec (status line):", with:
  - "Q32 (answered 2026-12-24, "Accept all four") **The free plan limits the probe does not test.** The probe (Q28) uses up only the daily writes. For the other four limits, the daily limits on requests, on time in memory and on reads, and the total storage, the risk is accepted: what happens to rooms there stays unknown until the live site reaches one (Context: accepted risk; NFR-2; Edge cases; Completion criteria). The requirements stay as they are. Why it needed a decision: NFR-2 asked the plan to establish what fails at every daily limit and at the total storage, and the documentation does not say (`provider-facts.md`, sections 2 and 3). The user first accepted the risk when asked only about reads and total storage, with a wrong reason (that the daily writes are the limit Tandem reaches first); the question was corrected and put again with the plan's estimates for an ordinary day: time in memory about 71% of its limit (at most 72.4% with saving), requests about 41%, writes about 20% to 41%, reads about 1%, and total storage building up over time. Also shown: Tandem already runs under the requests and in-memory limits today, and saving barely changes either; writes are the limit that saving adds and that chooses between the plan's two designs. Rejected: testing requests and time in memory in the probe, and accepting only reads and total storage (more code and probably at least one more day, since using up either limit would disturb the other tests); extending the probe to reads and total storage; deciding after the probe's results."
- **Why:** the sdd skill and this spec's practice record every answer with its date, what it changes and what was rejected.
