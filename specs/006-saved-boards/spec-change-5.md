# Spec 006 — Change 5 (Q36)
Date: 2026-12-30. Status: approved by the user 2026-12-30 ("Approve, hold task 3" / "Planner updates the documents, decisions go in MEMORY.md; no code or commit"); applied in spec.md, whose status is approved again. The question put was "Do you approve spec change 5, task 10 in two sittings, the rare late-deletion case, and these corrections to the documents?". Where the texts below say "<date of the approval>", spec.md has 2026-12-30.
Comes from: the review of the plan and tasks after task 2 (its finding 1), and the plan's question Q14, option (a). One of the corrections approved with it is in the explanation below: a fourth case, which the reviewer's second check found, was missing. The texts under "Changes" are as proposed.

In short: a tab loses its connection, gets back in for a moment, and loses the new connection before the room's board has arrived. In that moment it can receive the answer to a stroke start it had sent before. The spec already says that such a moment "never changes what becomes of a change". It does not say whether that answer also counts as knowing that the tab's earlier changes were applied, which the answer implies because the server handles a tab's messages in order. This change says that it does not. It is one sentence in Definitions, with the record of the question.

Why it is needed: the spec has two rules that disagree in this one case.
- Definitions (last full connection) and the completion criterion on a second loss say that every outcome is the one the first loss gives.
- FR-22, FR-23 and FR-34 use what the tab "knows was applied". Read literally, the answer changes that, and so changes some outcomes.
- Read literally, it also makes Q30's reasoning wrong. The tab can have had no notice at the first loss and then learn, from such an answer, that a change was applied whose save had failed.

An example. Tab T finishes stroke A and starts stroke B; both reach the server. T loses its connection, showing no not-saved notice. It gets back in, is told that B was accepted, and loses that connection too before the board arrives. B's answer implies that A's end was applied. A's save may have worked or failed; T can't tell which.

What the user should know before approving. In four cases the literal reading would do something else. All but the third arise only if T had no notice at the first loss. Each outcome is the one T would have had without the short readmission. The first three are what this change costs; the fourth speaks for it:
- **The board was deleted after 30 days while T was away.** T sends A into the new, empty board. By the literal reading A would be gone with the old board.
- **T's record was dropped (100 others that drew or erased left meanwhile), the room was brought back, and someone had erased A.** A shows again, which is already an accepted exception for a stroke whose tab did not know it was applied (FR-22; Q15, Q24). By the literal reading A would be assumed erased.
- **T still shows Reconnecting, or the updated message, and the participant leaves the page.** The browser asks to confirm because of A. By the literal reading it would not. Without the notice at the first loss, asking is also the safe side: A may still have to be sent again.
- **T's record was dropped, the room was brought back, and A's save had failed.** T sends A again, so nothing is lost. By the literal reading A would be assumed erased and lost (Q27).

In every other case nothing changes. If A's save had failed and the room restarted, and T's record was not dropped, T sends A again in either reading, as S5 says.

Rejected, with the reasons:
- **(b) The literal reading.** What the answer implies counts as known. T would then have to be told more: whether something was ever kept for the room, and whether its record was dropped or never existed. The user rejected the option with those flags on 2026-12-22 (Q30; plan Q2 (b)), when the plan said that they made a difference only in states the server can't produce. Q30, the criterion on a second loss and FR-31's test would change too.
- **(c) It counts only if that short readmission also said that saving works.** T needs no further information, since then A was saved. But the outcome depends on the second loss, against Definitions and the criterion, which would both have to change. It helps only in the first three cases above.

Checked and left as they are:
- FR-22, FR-23, FR-31, FR-32 and FR-34: their words hold, with "knows" as Definitions then say.
- What the answer says of its own stroke still counts, as today: a refused start drops the stroke (spec 004 FR-16), and an accepted one gives it its identity.
- FR-32 and removals: no rule there depends on what the tab knows, only on the notice at the loss and on the board brought back.
- Completion criteria: the one on a second loss already asks for the outcome of the first; the one on the states the server's order rules out (Q30) stays true. The plan names the test cases for the example above.
- Spec 004's Definitions (unsent change): a change sent on a lost connection stays unsent until the tab learns, after readmission, that it was applied. This change says when it learns that.
- What P4 still allows: no new exception.

## Changes

### 1. Status line (line 2)
- **Old:** `Status: approved (2026-12-29, amended per Q35; previously approved 2026-12-29, amended per Q33 and Q34, 2026-12-24, amended per Q32, and 2026-12-22, amended per Q28 to Q31)`
- **New:** `Status: draft (amended per Q36, 2026-12-30, pending the user's approval; previously approved 2026-12-29, amended per Q35, 2026-12-29, amended per Q33 and Q34, 2026-12-24, amended per Q32, and 2026-12-22, amended per Q28 to Q31)`
- **Why:** as in changes 1 to 4. With the approval it becomes approved again, with that date.

### 2. Definitions, "Last full connection", its last sentence
- **Old:** "So a second loss before the board has arrived never changes what becomes of a change."
- **New:** "So a second loss before the board has arrived never changes what becomes of a change. An answer to a stroke start got there tells the tab only whether that start was accepted or refused: the tab does not count any other change as known to have been applied because of it, neither for what becomes of that change (FR-22, FR-23, FR-31) nor for the leave-page confirmation (FR-34) (Q36)."
- **Why:** Q36. It removes the disagreement in favour of what this definition and the criterion already say.

### 3. Open questions, the introduction
- **Old:** "Q35, raised by the plan after that, was answered the same day and amends it too. No question is open."
- **New:** "Q35, raised by the plan after that, was answered the same day and amends it too. Q36, raised by a review of the plan, was answered on <date of the approval> and amends it as well. No question is open."
- **Why:** records the new round.

### 4. Open questions, a note added to Q30
- **Old:** "and Q27's contrast case (a tab with no record, without the notice, that knew a stroke was applied) cannot arise."
- **New:** "and Q27's contrast case (a tab with no record, without the notice, that knew a stroke was applied) cannot arise. This includes a tab whose readmission was cut off before the room's board arrived, because of what it counts as known then (Q36)."
- **Why:** the reasoning had not considered that case.

### 5. Open questions, new Q36 (after Q35)
- **Old:** none.
- **New:** a round "Raised by a review of the plan (its question Q14); answered by the user on <date of the approval>. It amends the approved spec (status line):", with:
  - "Q36 (answered <date of the approval>, option (a); plan Q14) **What an answer received in a readmission cut off before the board tells the tab.** Only whether that one stroke start was accepted or refused. The server handles a tab's messages in order, so the answer also implies that what the tab had sent before was applied, but the tab does not count that as known (Definitions: last full connection). So every outcome is the one the first loss gives, and Q30 stays true. Why it needed a decision: FR-22, FR-23 and FR-34 use what the tab knows was applied, and such an answer could come after a failed save the tab had not been told about when it noticed the first loss. Accepted consequences: for a tab without the notice at the first loss, a stroke that was saved and deleted with its board after 30 days is sent into the new board, and one that someone erased shows again if the tab's record was dropped; and for any tab, the browser asks to confirm leaving because of a change that was applied. Rejected: (b) counting it as known, which needs the server to tell the tab whether something was kept and whether its record was dropped; (c) counting it only when that readmission also said that saving works, which makes the outcome depend on the second loss."
- **Why:** the sdd skill and this spec's practice record every answer with its date, what it changes and what was rejected.
