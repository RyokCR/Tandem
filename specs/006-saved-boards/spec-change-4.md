Approved by the user on 2026-12-29 ("i approve the change, but not bring the plan yet, we will do that next session"); applied in spec.md, whose status is approved again. The question put was "Do you approve spec change 4, including the three consequences above and no test for case 2?", so the three consequences below (a tab alone in its room while saving fails losing what could not be saved; the unused connection holding one of the room's 10 places; the 30 days counting from each such attempt) and no test for case 2 are accepted with it. The user was also told that case 1's "within 30 seconds" holds only if the tab is not back by then. The plan is not approved with it: the user left that for the next session.

# Spec 006 — Change 4 (Q35)
Date: 2026-12-29. Status: pending the user's approval.
Comes from: the user's answer of 2026-12-29 ("Accept both") to the plan's question Q12, option (a), recorded in the spec as Q35.

In short: since change 3, FR-20 says that a join attempt the room can't answer changes nothing that is kept and is not a visit. Two narrow cases can't meet that, or would need more code to, and the user accepted both. One sentence in FR-20 says so. No code or task changes.
1. **A reconnecting tab whose new attempt fails** after it has removed the tab's old connection: that connection's stroke stays ended and saved, and its leaving is recorded.
2. **The room admits the tab, but its answer gets lost**, so the tab is told that the board can't be loaded: the visit counts all the same. Whether this can happen at the hosting provider is not known.

Approving this file approves every change below. None of them is applied in spec.md yet. The plan can't be approved until this change is (sdd skill: Change).

Three consequences follow from the answer and were not spelled out when the question was asked:
- **Case 1, a tab alone in its room while saving fails.** Removing its old connection leaves the room empty, so whatever could not be saved is lost (FR-15), as whenever everyone leaves. The question said that the server would have done the same within 30 seconds. That is so only if the tab is not back by then: if its attempt had not failed, or had failed before removing the old connection, the tab would normally have got back in time and kept those changes. If it is the day's writes that are used up, the tab also can't get back in until the limit lifts (FR-20; Q34). When saving works, nothing is lost.
- **Case 2, a place in the room.** The connection nobody uses counts toward the room's 10 for up to 30 seconds, or until the same tab gets in. If that makes the room full, another tab is refused meanwhile, and one that was still Connecting shows the room-full message and stops trying until it is reloaded (spec 004 FR-5, FR-6).
- **Case 2, more than once.** "Up to 30 days longer" counts from each such attempt, so a board is kept until 30 days after the last one.

Nothing else in the spec changes. Checked and left as they are:
- FR-20's first paragraph and its other points: when what is kept can't be read, nobody is in the room, so there is no old connection to remove, and nobody is admitted. Neither case arises.
- FR-29's "join attempts refused this way not being visits": the same, for a damaged board.
- FR-12 otherwise, FR-22 and FR-30: in case 1 the tab has left, and in case 2 it was in the room, however briefly. Their rules then apply as written, the order in which tabs left included.
- FR-2, FR-15, FR-23, FR-32 and "What P4 still allows": they already say what is saved and what is lost when the last participant is removed, the first consequence above included. No new exception to P4.
- FR-31 and Definitions (last full connection): an attempt of case 2 never gave the tab the board, so what becomes of the tab's changes goes by its connection before that.
- FR-11: a visit to a room with nothing kept still writes nothing.
- FR-21 and FR-27: what the tab shows and can do does not change.
- NFR-2: an attempt of case 2 costs at most what an ordinary visit does, which the plan already states.
- Edge cases: "Its attempts until then are not visits" (the day's writes used up) is about a room that can't start, so neither case arises; the case of a room that can't answer one attempt for a passing reason says only what the tab shows.
- Q18's record: it is about a visit that can't be recorded.

## Changes

### 1. Status line (line 2)
- **Old:** `Status: approved (2026-12-29, amended per Q33 and Q34; previously approved 2026-12-24, amended per Q32, and 2026-12-22, amended per Q28 to Q31)`
- **New:** `Status: draft (amended per Q35, 2026-12-29, pending the user's approval; previously approved 2026-12-29, amended per Q33 and Q34, 2026-12-24, amended per Q32, and 2026-12-22, amended per Q28 to Q31)`
- **Why:** an approved spec that changes goes back to draft until the user approves the change (sdd skill), as in changes 1 to 3. With the approval it becomes approved again, with that date.

### 2. FR-12, first point
- **Old:** "A tab showing Connecting or Reconnecting is not in the room."
- **New:** "A tab showing Connecting or Reconnecting is not in the room, with the one exception FR-20 gives (Q35)."
- **Why:** case 2. The tab shows Connecting… or Reconnecting… while the room counts it.

### 3. FR-20, the point on a room that can't answer, its last sentence
- **Old:** "An attempt refused as this FR says is not a visit (FR-12)."
- **New:** "An attempt refused as this FR says is not a visit (FR-12). Two narrow exceptions to this point are accepted (Q35): IF the attempt had already removed an earlier connection of the same tab (spec 004 FR-22), THEN THE SYSTEM SHALL let that removal stand as any other, with its stroke in progress ended and saved and its leaving recorded (spec 002 FR-20; FR-2, FR-15, FR-22); and IF the room admitted the tab but its answer was lost before the server could pass it on, so that the tab was told this message instead, THEN THE SYSTEM SHALL count the tab as in the room, which is a visit (FR-12), until that connection is removed as a dropped one (spec 001 FR-25) or by the tab's next admission (spec 004 FR-22)."
- **Why:** Q35. The point says "change nothing that is kept for the room" and "not a visit" with no exception.

### 4. Completion criteria, the FR-20, FR-21, FR-27 point
- **Old:** "the message shown with the status within its time, nothing kept for the room changed, and the tab admitted without a reload."
- **New:** "the message shown with the status within its time, nothing kept for the room changed (except, where the attempt had removed an earlier connection of the tab, that connection's stroke ended and saved and its leaving recorded: FR-20; Q35), and the tab admitted without a reload. FR-20's other exception, an answer that is lost, is not staged, since it is not known whether it can happen (Q35)."
- **Why:** Q35. The plan's tests already check the first exception. The last sentence says plainly that no test covers the second, which fits "no code or tasks change".

### 5. Open questions, the introduction
- **Old:** "Q33 and Q34, raised by the plan and its probe, were answered on 2026-12-29 and amend it as well. No question is open."
- **New:** "Q33 and Q34, raised by the plan and its probe, were answered on 2026-12-29 and amend it as well. Q35, raised by the plan after that, was answered the same day and amends it too. No question is open."
- **Why:** records the new round.

### 6. Open questions, a note added to Q34
- **Old:** "and attempts to open a board not counting as visits (FR-12)."
- **New:** "and attempts to open a board not counting as visits (FR-12). Qualified by Q35 (2026-12-29): an attempt counts if the room admitted the tab and only its answer was lost."
- **Why:** the record would otherwise read as if there were no exception.

### 7. Open questions, new Q35 (after Q34)
- **Old:** none.
- **New:** a round "Raised by the plan (its question Q12); answered by the user on 2026-12-29. It amends the approved spec (status line):", with:
  - "Q35 (answered 2026-12-29, "Accept both", option (a); plan Q12) **What an attempt the room can't answer may still change.** FR-20 says that such an attempt changes nothing that is kept and is not a visit. Two narrow cases are accepted as exceptions (FR-12, FR-20; Completion criteria). (1) A reconnecting tab whose new attempt fails after it has removed the tab's old connection: that connection's stroke stays ended and saved, and its leaving is recorded. The server would have done the same within 30 seconds if the tab had not come back, and saving each change before sending it on leaves no way to avoid it. (2) The room admits the tab, but its answer gets lost: the visit counts although the tab is told that the board can't be loaded, so the board can be kept up to 30 days longer. Whether this can happen at the hosting provider is not known. Consequences stated with the change: in (1), a tab alone in its room while saving fails loses what could not be saved, as whenever everyone leaves (FR-15); in (2), the unused connection holds one of the room's 10 places for up to 30 seconds, and the 30 days count from each such attempt. No reason of the user's is recorded. Rejected: (b) closing (2) as well, by recording the visit only once the tab is heard from: more code, and very short real visits would stop counting, against FR-12's "however briefly"; (1) would still have needed the exception."
- **Why:** the sdd skill and this spec's practice record every answer with its date, what it changes and what was rejected.
