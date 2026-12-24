Approved by the user on 2026-12-22 ("Approve the change"); applied in spec.md, whose status is approved again.

# Spec 006 — Change 1 (Q28 to Q31)
Date: 2026-12-22. Status: pending the user's approval.
Comes from: the user's answers of 2026-12-22 to the plan's questions Q6, Q7, Q2 and Q1 (recorded in the spec as Q28, Q29, Q30 and Q31). The plan's Q3, Q4, Q5 and Q8 change nothing in the spec.

Approving this file approves every change below. Until then spec.md's status is draft, and the plan can't be approved (sdd skill: Change).

Nothing else in the spec changes. Checked and left as they are:
- FR-22's last point, FR-23's "S5 with no notice" bullet, FR-31's third point, "What P4 still allows" (Q27's widening) and the edge case on a dropped record: they state rules for states that Q30 says can't arise. The user's answer keeps the rules; only how they are checked changes.
- NFR-2's bullet asking for figures for "a room in use with nobody drawing (the timer)": still answerable (zero rows with Q31).
- Out of scope, "Keeping a board longer than 30 days": it excludes a feature, not Q29's accepted risk.
- FR-25's "a stroke end or a removal applied while such a save is running" and its edge case: not covered by Q2 as asked. See the plan's new Q9; it goes to the user separately.

## Changes

### 1. Status line (line 2)
- **Old:** `Status: approved (2026-12-22)`
- **New:** `Status: draft (amended per Q28 to Q31, 2026-12-22, pending the user's approval; previously approved 2026-12-22)`
- **Why:** an approved spec that changes goes back to draft until the user approves the change (sdd skill), in the form specs 001 and 002 used for their amendments.

### 2. Context, the paragraph on the free plan (after "to notice lost connections.")
- **Old:** "…it sets a timer when a tab joins and every 10 seconds while anyone is in it, to notice lost connections. A full room's board…"
- **New:** "…it sets a timer when a tab joins and every 10 seconds while anyone is in it, to notice lost connections. This spec takes that timer out of storage: from this spec on, no room needs storage to notice lost connections (Q31). A full room's board…"
- **Why:** Q31 (plan Q1). The sentence describes today; the added one says what this spec changes, which FR-11 and FR-18 rely on.

### 3. FR-11, second point
- **Old:** "…THE SYSTEM SHALL keep nothing for it, and a visit SHALL write nothing for it beyond the timer a room in use already sets today (Context; NFR-2)."
- **New:** "…THE SYSTEM SHALL keep nothing for it, and a visit SHALL write nothing for it, not even the timer a room in use sets today (Context; NFR-2; Q31)."
- **Why:** Q31. The old text allowed, and implied, a write for the timer.

### 4. FR-12, first paragraph
- **Old:** "This holds for every board, damaged ones included, except as FR-29 says when the last visit can't be read. In particular:"
- **New:** "This holds for every board, damaged ones included, except as FR-29 says when the last visit can't be read, and as FR-30 says when writes fail. In particular:"
- **Why:** Q29. FR-12's "within 24 hours after it" no longer holds when the next step can't be arranged (change 6), with no bound.

### 5. FR-18, first paragraph
- **Old:** "The timer a room in use sets today (Context) stays."
- **New:** "It writes nothing else to storage either: like every room, it no longer keeps in storage the timer a room in use sets today (Context; Q31)."
- **Why:** Q31. "Stays" said the storage timer remains.

### 6. FR-30, second and third points, and a new last point
- **Old (second point):** "…THEN THE SYSTEM SHALL keep trying at least once every 24 hours until it succeeds, and count the 30 days…"
- **New (second point):** "…THEN THE SYSTEM SHALL keep trying at least once every 24 hours until it succeeds (except as the last point of this list says), and count the 30 days…"
- **Old (third point):** "IF deleting what is kept for a room fails, THEN THE SYSTEM SHALL try again at least once every 24 hours until it succeeds, so a board may be kept a little longer than FR-12 says."
- **New (third point):** "IF deleting what is kept for a room fails, THEN THE SYSTEM SHALL try again at least once every 24 hours until it succeeds (except as the last point of this list says), so a board may be kept a little longer than FR-12 says."
- **Old (last point):** none.
- **New (last point):** "IF, for a room that nobody is in, writes fail at the moment THE SYSTEM arranges its next step (FR-12's deletion, counting the 30 days from a restart, or a retry above), and keep failing through the hosting provider's own retries of that moment, THEN THE SYSTEM SHALL arrange that step again, at the latest, when a tab is next admitted to the room; the retries above may stop until then. Until then the board is kept longer than FR-12 says, with no bound if nobody opens its link again (or, for a damaged board, until a deploy repairs it), and is never deleted sooner. An accepted, permanent, narrow risk: it keeps storage and loses nothing (Q29)."
- **Why:** Q29 (plan Q7). "Until it succeeds" can't be kept when the provider stops retrying a step that failed through all its retries (provider facts §8). The user accepted that case.

### 7. NFR-2, second bullet
- **Old:** "Before its design is fixed, the plan SHALL establish from the hosting provider's documentation, citing it, (1) whether the timer … counts toward the daily writes, and (2) whether joins, or that timer, fail once a daily limit or the total storage is reached."
- **New:** "Before its design is fixed, the plan SHALL establish from the hosting provider's documentation, citing it, or, where the documentation does not say, by observing the hosting provider's free plan on a separate account that is not Tandem's, recording what was observed and when (Q28), (1) whether the timer … counts toward the daily writes, and (2) whether joins, or that timer, fail once a daily limit or the total storage is reached."
- **Why:** Q28 (plan Q6). The documentation doesn't say (2) (provider facts §2, §3), and the user chose a probe. Without this change the plan can't comply. (1) and (2) are otherwise unchanged.

### 8. Edge cases, "Keeping and deleting", the day's writes used up at the last leave
- **Old:** "…the leave is recorded once writes work again, and the 30 days count from then, so the board is kept a little longer (FR-30)."
- **New:** "…the leave is recorded once writes work again, and the 30 days count from then, so the board is kept a little longer (FR-30). If writes also fail at the moment the next try is arranged and through the hosting provider's retries of it, nothing more happens until someone next opens the link, and until then the board is kept (FR-30, last point; Q29)."
- **Why:** Q29. "Once writes work again" is no longer always true.

### 9. Completion criteria, the FR-7, FR-23, FR-32 to FR-34 point
- **Old:** "Among them: a stroke still being drawn; a stroke and a removal known to be applied, applied without the tab knowing, and never applied; …"
- **New:** "Among them: a stroke still being drawn; a stroke and a removal known to be applied (with the notice at the loss; without it, the last point of this list), applied without the tab knowing, and never applied; …"
- **Why:** Q30 (plan Q2). Combined with "with and without the notice at the loss", the old text asked to stage S5 and R4 for a change the tab knew was applied, without the notice, which the server's order rules out.

### 10. Completion criteria, the FR-8, FR-22 point, its last sentence
- **Old:** "A record dropped and the room brought back (Q27): a stroke the tab knew was applied and that is missing from the board is not sent again, whether it was erased or its save had failed, and one it did not know was applied is sent; while a tab that never had a record, because none of its changes was ever saved, and had no notice at the loss, sends its strokes again, those it knew were applied included (S5)."
- **New:** "A record dropped and the room brought back (Q27): a stroke the tab knew was applied and that is missing from the board is not sent again, whether it was erased or, with the notice at the loss, its save had failed, and one it did not know was applied is sent; while a tab that never had a record, because none of its changes was ever saved, and had no notice at the loss, sends again its strokes it did not know were applied (S5). A stroke such a tab knew was applied, and a save that failed without the notice, are the last point of this list."
- **Why:** Q30. "Its save had failed" without the notice, and Q27's contrast case (no record, no notice, a stroke known applied), are states the server's order rules out.

### 11. Completion criteria, the FR-12, FR-30 point
- **Old:** "…a deletion that fails and is tried again; a join during a deletion."
- **New:** "…a deletion that fails and is tried again; a join during a deletion; a next step that can't be arranged for a room nobody is in, arranged again when a tab is next admitted, the board never deleted sooner (Q29)."
- **Why:** Q29. The new last point of FR-30 needs a test.

### 12. Completion criteria, a new last point of the automated tests
- **Old:** none.
- **New:** "The states the server's order rules out (Q30), checked instead of staged: a tab without the not-saved notice that knows a change was applied although its save failed (FR-23: S5 without the notice, and FR-22's last point; FR-32: R4 without the notice; and Q27's contrast, a tab with no record, without the notice, that knew a stroke was applied). A test shows that the server tells every tab in the room that saving fails before any message from which that tab could learn that the change whose save failed, or any later one, was applied; and the random-order test (FR-1, FR-4, FR-5) checks at every step that a tab without the notice knows as applied only changes that are saved. This relies on the hosting provider holding the server's outgoing messages until the writes before them are durable, which its documentation implies without naming these messages; the plan has it observed on a separate account before the plan is approved (Q28)."
- **Why:** Q30. It says what replaces the staged cases and what the proof rests on (provider facts §7), which the probe checks.

### 13. Open questions, the introduction
- **Old:** "…and so was Q27, from the third spec review. No question is open."
- **New:** "…and so was Q27, from the third spec review. Q28 to Q31, raised by the plan after the spec was approved, were answered on 2026-12-22 and amend it. No question is open."
- **Why:** records the new round.

### 14. Open questions, Q4's precision
- **Old:** "Precision (2026-12-22): "never written" is about the board and the record; every room in use already sets a timer in storage (Context; FR-18)."
- **New:** the same, followed by "Changed by Q31 (2026-12-22): that timer no longer uses storage, so a measurement room writes nothing at all."
- **Why:** Q31 makes the second half of the precision no longer true after this spec.

### 15. Open questions, new Q28 to Q31 (after Q27)
- **Old:** none.
- **New:** a round "Raised by the plan after the spec was approved (its questions Q6, Q7, Q2 and Q1); each answered by the user on 2026-12-22, option (a)", with:
  - Q28 (plan Q6): what fails at a free plan limit is observed on a separate free account before the plan is approved; nothing deployed there without the user's separate yes.
  - Q29 (plan Q7): a retry or deletion that can't be arranged; the board may be kept longer than 30 days, never deleted sooner.
  - Q30 (plan Q2): the states the server's order rules out are checked by an order test and a check at every step of the random-order test, not staged; relies on outgoing messages being held until writes are durable, which Q28's observation checks.
  - Q31 (plan Q1): the 10-second timer no longer uses storage.
- **Why:** the sdd skill and this spec's practice record every answer with its date, what it changes and what was rejected.
