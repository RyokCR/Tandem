Approved by the user on 2026-12-29 ("Approve the change"); applied in spec.md, whose status is approved again. The question put was "Do you approve spec change 3, including the six consequences above?", so the six consequences below (one client closing Tandem to others for the day; whoever leaves last not coming back that day; trying to open a board not being a visit; the message showing with no limit reached; the limit not lifting at 00:00 UTC exactly; when the not-saved notice goes) are accepted with it. The user was also offered a deploy rule (no deploy while the day's writes are used up, except to fix something worse) and decided against it: "no deploy rule added".

# Spec 006 — Change 3 (Q33 and Q34)
Date: 2026-12-29. Status: pending the user's approval.
Comes from: the user's answers of 2026-12-29 to the plan's questions Q9 and Q10, (a) for both, recorded in the spec as Q33 and Q34. Q10 rests on what the probe saw (`provider-probe-results.md`) and on what the hosting provider documents since 2026-12-23 (same file, X-1).

In short:
- **Q33 (plan Q9).** No stroke end or removal can be applied while the save that catches up is running, so the check and the edge case that ask for it are replaced. No functional requirement (FR) changes.
- **Q34 (plan Q10).** Once the day's writes are used up, a board nobody is in can't be opened until the limit lifts, new boards included, and a room that restarts lets nobody back in. The tab shows the can't-load message and gets in by itself later. The same message shows when a room can't answer for any other reason. FR-20 and FR-21 change.

Approving this file approves every change below. Until then spec.md's status is draft, and the plan can't be approved (sdd skill: Change).

Six consequences follow from the answers and were not spelled out when the questions were asked:
- **One client can close Tandem to others for the rest of the day.** The accepted risk of Q16 said that a client using up the day's writes makes saving fail in every room. It also stops anyone from opening a board nobody is in, or a new one. Protection stays in the backlog. Changes 6 and 15 state the wider risk.
- **Whoever leaves last can't come back that day.** This includes a lone participant who reloads. A restart closes the rooms in use in the same way, and so does a deploy: after reloading, every tab waits until the limit lifts. A tab that waits in Reconnecting keeps its unsent changes only while it stays open (spec 004 FR-20). Changes 6, 9, 11, 14 and 16.
- **Trying to open a board is not a visit.** A tab that waits is not in the room (FR-12), so its attempts don't make the 30 days count again. A board whose 30 days end while the limit is reached can be deleted although someone was trying to open it. Changes 9 and 16.
- **The message can show with no limit reached and nothing wrong with the board.** Any failure of the room to answer brings it up, also in a room with people in it, usually for a few seconds until the next attempt. Changes 9 and 16.
- **The limit does not lift at 00:00 UTC exactly.** The probe saw it still in force at 00:01 and lifted by 00:45. Changes 3, 6, 13, 15 and 16.
- **When the not-saved notice goes (Q33).** The answer says "with the notice up until then". The spec already fixes that moment: when everything applied so far is saved (FR-19; Definitions: saved again). For a change handled just after the save that catches up, that is normally the catch-up save itself, so the notice may already be gone when the change is applied and saved. Changes 17 and 19.

Nothing else in the spec changes. Checked and left as they are:
- FR-25's "WHEN a stroke end or a removal is applied while such a save is running": the rule stays, as the rules did with Q30. It holds without ever being needed while a save can't be interrupted, and it would bind a later design in which it can.
- FR-15's last point (no notice in a room brought back "even if a limit is still reached"): still the rule. At the daily writes it no longer arises, since no room can be brought back then. It can after a passing error that affects only saving. Whether it can when the total storage is full is not known (Q32). Its edge case and its check change (changes 14 and 19).
- FR-19 and FR-25 otherwise: they concern rooms with participants, which kept running at the limit in the probe.
- FR-20's other points: no empty or partial board, a new board waits, attempts share one reading, and another version is refused for its version. All hold for the new case.
- FR-12 and FR-30, "What P4 still allows" on a visit that could not be recorded, and the edge case on the day's writes used up when the last participant leaves: a room that is already running can still fail to record a visit or a leave. Only the edge case on day 29 assumed that a board could be opened at the limit (change 12).
- FR-22 and the edge case on a tab that comes back while the day's writes are used up: the room is in use, so the tab can come back. The 10 minutes count from when the room is brought back, so a long wait does not use them up.
- FR-27: what a waiting tab can do is the same whatever the reason.
- FR-29: a damaged board is still something that can't be read.
- Context: the point on spec 001 FR-22 ("does not start at all until it can") and the P12 point, which already names FR-19 to FR-21.
- US-3 ("nothing more than a short Reconnecting") and US-5: they are goals, and stay. US-7 already covers the new case.
- NFR-2: its second bullet says how to find out, not what was found. "A join attempt FR-20 refuses" in its third bullet now includes one that the room can't answer.
- Edge cases: the restart while the day's reads are used up; one read that fails for a passing reason; the tab that loses its network while it shows the message (nothing answers it, so only its status shows).
- The accepted risk of Q32, its last point: FR-20 and FR-21 still say what must happen, and the message might still not show at the other four limits.

## Changes

### 1. Status line (line 2)
- **Old:** `Status: approved (2026-12-24, amended per Q32; previously approved 2026-12-22, amended per Q28 to Q31)`
- **New:** `Status: draft (amended per Q33 and Q34, 2026-12-29, pending the user's approval; previously approved 2026-12-24, amended per Q32, and 2026-12-22, amended per Q28 to Q31)`
- **Why:** an approved spec that changes goes back to draft until the user approves the change (sdd skill), as in changes 1 and 2.

### 2. Context, the point on P1
- **Old:** "…but while the free plan's daily reads are used up, a new board waits too, because the server can't tell that nothing is kept for its room ID (FR-20; Q5)."
- **New:** "…but while the free plan's daily writes or reads are used up, a board nobody is in can't be opened, and a new board waits too, because its room can't start or the server can't tell that nothing is kept for its room ID (FR-20; Q5, Q34)."
- **Why:** Q34. The old text named only the daily reads.

### 3. Context, the paragraph on the free plan
- **Old:** "Over any one of these limits, the provider's documentation says only that further operations "may fail with an error", not which ones or how (`provider-facts.md`, sections 2 and 3, checked 2026-12-22); NFR-2 says what is observed and what stays unknown (Q28, Q32). The daily limits reset at 00:00 UTC."
- **New:** "Over any one of these limits, the provider's documentation says that further operations "may fail with an error", not which ones or how (`provider-facts.md`, sections 2 and 3, checked 2026-12-22). Since 2026-12-23 it also says that, once the day's rows written or read are used up, a room that is not in the server's memory can't start until the limits reset (`provider-probe-results.md`, X-1). For the daily writes, the test on a separate account (Q28) saw the same on 2026-12-28, and saw what was already running go on running, with its writes and its reads of storage failing with an error. That is what the free plan did on that date, not a guarantee. NFR-2 says what is to be observed and what stays unknown (Q28, Q32). By the documentation the daily limits reset at 00:00 UTC; in that test the limit on writes was still in force at 00:01 and had lifted by 00:45. So where this spec says that a daily limit lifts, it means some time after 00:00 UTC, not 00:00 exactly."
- **Why:** Q34. It keeps apart what is documented and what was observed, and the old text is out of date on both the documentation and the reset.

### 4. Context, the point on spec 001 NFR-4 and Q10
- **Old:** "…when what is kept for a room can't be read (FR-20, FR-21; Q5, Q7)."
- **New:** "…when what is kept for a room can't be read or the room can't answer (FR-20, FR-21; Q5, Q7, Q34)."
- **Why:** Q34. The message has a second cause.

### 5. Context, the point on spec 004 Definitions (join attempt), FR-2 and FR-5
- **Old:** "an attempt also fails when the server answers that what is kept for the room can't be read; the tab keeps its status…"
- **New:** "an attempt also fails when the server answers that what is kept for the room can't be read, or that the room can't answer; the tab keeps its status…"
- **Why:** as change 4.

### 6. Context, the accepted risk on one client using up the shared limits (Q16)
- **Old:** "…and then saving fails in every room (FR-15) until 00:00 UTC, or until enough boards are deleted."
- **New:** "…and then saving fails in every room (FR-15) until the limit lifts, after 00:00 UTC (above), or until enough boards are deleted. While the day's writes are used up, nobody can open a board that nobody is in, a new one included, and a room that restarts lets nobody back in (FR-20; Q34)."
- **Why:** Q34. The risk reaches further than when it was accepted.

### 7. Context, the accepted risk on the four limits (Q32)
- **Old (introduction):** "…what happens to rooms stays unknown until the live site reaches one:"
- **New (introduction):** "…what happens to rooms stays unknown, beyond what the documentation says, until the live site reaches one:"
- **Old (first point):** "Documented: only that further operations "may fail with an error" (`provider-facts.md`, sections 2 and 3)."
- **New (first point):** "Documented: that further operations "may fail with an error" (`provider-facts.md`, sections 2 and 3) and, for the daily reads, that a room that is not in the server's memory can't start until the limits reset (`provider-probe-results.md`, X-1)."
- **Old (second point):** "Unknown: whether, at these limits, rooms in use keep running, joins succeed, and the steps arranged for rooms nobody is in (FR-12, FR-30) run;…"
- **New (second point):** "Unknown: whether, at these limits, rooms in use keep running, joins succeed (at the daily reads, joins to a room in use), and the steps arranged for rooms nobody is in (FR-12, FR-30) run; whether, at the daily reads, a room that can't start fails in a way that lets the server answer as FR-20 says (Q34);…"
- **Why:** the documentation now says one thing about the daily reads. The rest stays unknown and accepted (Q32).

### 8. Definitions, can't-load message
- **Old:** "…while its join attempts are refused because what is kept for the room can't be read (FR-20, FR-21, FR-29; Q5, Q7)."
- **New:** "…while its join attempts are refused because what is kept for the room can't be read, or because the room can't answer them (FR-20, FR-21, FR-29; Q5, Q7, Q34)."
- **Why:** Q34. The text of the message does not change.

### 9. FR-20, first paragraph, and a new point after the one on a new board
- **Old (first paragraph):** "…because the day's reads of the free plan are used up or for any other reason, THEN THE SYSTEM SHALL not admit the tab…"
- **New (first paragraph):** "…because the day's reads or writes of the free plan are used up or for any other reason, THEN THE SYSTEM SHALL not admit the tab…"
- **Old (new point):** none.
- **New (new point):** "IF the server receives a tab's join attempt and finds that the room can't answer it, whatever the reason and whether or not the room has participants, THEN THE SYSTEM SHALL treat that attempt in the same way: not admit the tab, tell it so with the same message (FR-21), change nothing that is kept for the room, and let the tab go on trying, so that its first attempt after the room can answer goes as any other, without a reload (Q34). This is what happens while the day's writes are used up to a tab that opens a board nobody is in or a new board, or whose room restarted: the room can't start until the limit lifts (Context). An attempt refused as this FR says is not a visit (FR-12)."
- **Why:** Q34. FR-20 covered a reading that fails, not a room that can't start and so never gets to read. In the probe, reads failed too once the day's writes were used up.

### 10. FR-21, first paragraph and second point
- **Old (first paragraph):** "…within 1 second of the server finding, for that attempt, that what is kept for the room can't be read, not counting the network's delay…"
- **New (first paragraph):** "…within 1 second of the server finding, for that attempt, that what is kept for the room can't be read or that the room can't answer, not counting the network's delay…"
- **Old (second point):** "…or fails for another reason, for example because the server can't be reached (it then shows only its ordinary status)."
- **New (second point):** "…or fails without the server giving any of these answers, for example because the server can't be reached (it then shows only its ordinary status). A room that can't answer is not that case when the server finds it out: the server then answers as FR-20 says (Q34)."
- **Why:** Q34. "For another reason" would have included a room that fails to answer, for which the user chose the message.

### 11. Edge cases, "Deploys", a deploy while saving fails
- **Old:** "…and the notice is hidden when the updated message shows (FR-15, FR-26)."
- **New:** "…and the notice is hidden when the updated message shows (FR-15, FR-26). If it is the day's writes that are used up, both tabs show Connecting… and the can't-load message after reloading, and get in once the limit lifts (FR-20; Q34)."
- **Why:** Q34. A deploy is a restart, and no room can start at that limit.

### 12. Edge cases, "Keeping and deleting", a board opened on day 29
- **Old:** "If that visit could not be recorded because the day's writes were used up the whole time, and nobody returns, it is deleted on day 30 (FR-30; Q18)."
- **New:** "If that visit could not be recorded because writes failed the whole time, and nobody returns, it is deleted on day 30 (FR-30; Q18). With the day's writes already used up, the board could not have been opened at all (FR-20; Q34)."
- **Why:** Q34. The old case could not happen as written.

### 13. Edge cases, "Saving fails", the day's writes are used up while participants draw
- **Old:** "After 00:00 UTC the next finished stroke or removal…"
- **New:** "Once the limit lifts, after 00:00 UTC (Context), the next finished stroke or removal…"
- **Why:** the probe saw the limit still in force after 00:00 UTC.

### 14. Edge cases, "Saving fails", everyone leaves or the room restarts, and a room brought back
- **Old (everyone leaves):** "…and what was drawn or erased while Reconnecting is sent too (FR-7, FR-23)."
- **New (everyone leaves):** "…and what was drawn or erased while Reconnecting is sent too (FR-7, FR-23). If it is the day's writes that are used up, nobody gets back in, so none of this happens until the limit lifts (FR-20; Q34)."
- **Old (brought back):** "A room whose saving had failed is brought back while the limit is still reached: no notice shows until a save fails again (FR-15; Q12)."
- **New (brought back):** "A room whose saving had failed is brought back while saves would still fail: no notice shows until a save fails again (FR-15; Q12). This can't happen while the day's writes are used up, since no room can be brought back then (FR-20; Q34); whether it can when the total storage is full is not known (Q32)."
- **Why:** Q34. Both cases assumed that a room can be brought back at the limit.

### 15. Edge cases, "Saving fails", one client uses up the day's writes on purpose
- **Old:** "…saving fails in every room until 00:00 UTC, as above (Context: accepted risk; Q16)."
- **New:** "…saving fails in every room, and no board that nobody is in can be opened, until the limit lifts, as above and in the cases under the next heading (Context: accepted risk; FR-20; Q16, Q34)."
- **Why:** as change 6.

### 16. Edge cases, "Reading fails"
- **Old (heading):** "Reading fails:"
- **New (heading):** "Reading fails, or a room can't answer:"
- **Old (the day's reads are used up):** "…after 00:00 UTC it gets in by itself at its next attempt…"
- **New (the day's reads are used up):** "…once the limit lifts, after 00:00 UTC (Context), it gets in by itself at its next attempt…"
- **Old (the same case, its last sentence):** "Whether the hosting provider fails only reads then, and in a way that lets the server answer, is not known, here and in the next case (Context: accepted risk; Q32)."
- **New (the same case, its last sentence):** "By the documentation, a room that is not in the server's memory can't start then (Context). Whether that failure lets the server answer, and what else fails then, is not known, here and in the next case (Context: accepted risk; Q32)."
- **Old (three new cases, after the restart while the day's reads are used up):** none.
- **New (three new cases):**
  - "The day's writes are used up: a tab that opens a board nobody is in, or a new board, keeps showing Connecting… and the can't-load message, and gets in by itself at its next attempt after the limit lifts (up to about a minute later, spec 004 FR-2); it then shows the saved board, never an empty one in its place. Its attempts until then are not visits, so a board whose 30 days end meanwhile can still be deleted (FR-12). Rooms with participants go on, and a tab that joins one gets in (Saving fails, above) (FR-20, FR-21; Q34)."
  - "The hosting provider restarts a room while the day's writes are used up: every tab that was in it shows Reconnecting… and the can't-load message, keeps its board and can go on drawing and erasing. Once the limit lifts each is readmitted, and FR-23 and FR-32 say what is lost and what is sent (FR-20, FR-27; Q34)."
  - "A room can't answer one attempt for another, passing reason, with or without participants in it: the message shows until the tab's next attempt gets it in, as when one read fails (FR-20, FR-21; Q34)."
- **Why:** Q34 asks for the edge case. The documentation and the probe correct the case on the day's reads.

### 17. Edge cases, "Saving fails", a stroke finished during the save that catches up
- **Old:** "A participant finishes a stroke while the save that catches up is running: that stroke is saved right after it, and the notice goes only then (FR-25)."
- **New:** "A participant finishes a stroke at about the moment of the save that catches up: the server applies the stroke's end before that save, which then includes it, or after it, and then the stroke is saved at once by its own save; never during it (Q33). The notice goes once everything applied so far is saved (FR-19, FR-25)."
- **Why:** Q33. The old case can't arise.

### 18. Completion criteria, the introduction to the automated tests
- **Old:** "…and with saving, reading and deleting made to fail and work again on demand:"
- **New:** "…and with saving, reading, deleting and a room's answer to a join attempt made to fail and work again on demand:"
- **Why:** Q34. The new point of FR-20 needs that failure in the tests.

### 19. Completion criteria, the FR-15, FR-19, FR-25, FR-26 point
- **Old (the catch-up save):** "a stroke end and a removal applied while the catch-up save is running;"
- **New (the catch-up save):** "a stroke end and a removal handled right after the catch-up save, each saved by its own save, with the notice up until everything applied so far is saved (Q33: none can be applied while a save is running, so that is not staged);"
- **Old (its last check):** "no notice in a room brought back while the limit is still reached."
- **New (its last check):** "no notice in a room brought back while saves still fail but reading works, until a save fails in it again."
- **Why:** Q33 for the first. For the second, Q34: at the daily writes a room can't be brought back, so the check names the state it stages.

### 20. Completion criteria, the FR-20, FR-21, FR-27 point
- **Old:** "…and several tabs joining while the board is still being read, with the reading succeeding and failing."
- **New:** "…and several tabs joining while the board is still being read, with the reading succeeding and failing; and a room that can't answer, then can (Q34), with nobody in it and with participants, for a saved board and a new one, and for a tab Connecting and one Reconnecting: the message shown with the status within its time, nothing kept for the room changed, and the tab admitted without a reload."
- **Why:** Q34. The new point of FR-20 needs a test.

### 21. Completion criteria, the point on what automated tests alone check
- **Old:** "…and for the other four limits is an accepted unknown (Context; Q32)."
- **New:** "…and for the other four limits is an accepted unknown, beyond what the documentation says of the daily reads (Context; Q32)."
- **Why:** as change 7.

### 22. Open questions, the introduction
- **Old:** "…was answered on 2026-12-24 and amends it too. No question is open."
- **New:** "…was answered on 2026-12-24 and amends it too. Q33 and Q34, raised by the plan and its probe, were answered on 2026-12-29 and amend it as well. No question is open."
- **Why:** records the new round.

### 23. Open questions, notes added to Q5, Q12, Q16, Q18 and Q32
Each keeps its text; the note goes right after the words quoted.
- **Q5, after** "…(Definitions: can't-load message; FR-20, FR-21; NFR-4). Amends Q7.": "Widened by Q34 (2026-12-29): the same message shows when the room can't answer, as while the day's writes are used up."
- **Q12, after** "…shows no notice until a save fails in it again, since the board it has is the saved one (FR-15).": "Narrowed by Q34 (2026-12-29): while the day's writes are used up no room can be brought back, so this is left for other causes."
- **Q16, after** "The plan must still keep the number of writes low (Context: accepted risk; NFR-2; Out of scope).": "Widened by Q34 (2026-12-29): while the day's writes are used up, boards nobody is in can't be opened either."
- **Q18, after** "The number was 90 when this was answered (Q25).": "Narrowed by Q34 (2026-12-29): with the day's writes already used up, a room nobody is in can't be opened, so there is no visit to record; the rest stands."
- **Q32, after** "…deciding after the probe's results.": "Since 2026-12-23 the documentation also says that, once the day's reads are used up, a room that is not in the server's memory can't start (Context; noted 2026-12-29 with Q34); the rest stays unknown."
- **Why:** these records would otherwise read as if a room could still be opened at the daily limit on writes, or as if nothing were documented for the daily reads.

### 24. Open questions, new Q33 and Q34 (after Q32)
- **Old:** none.
- **New:** a round "Raised by the plan (its questions Q9 and Q10), the second by its probe's results; each answered by the user on 2026-12-29, option (a). They amend the approved spec (status line):", with:
  - "Q33 (answered 2026-12-29, option (a); plan Q9) **A change applied while the save that catches up is running.** In the plan's design a save is one uninterrupted step, so no stroke end or removal can be applied while it runs, and the completion criterion and the edge case on it can't be staged. Tested instead: a stroke end and a removal handled right after a catch-up are saved by their own save, with the notice up until everything applied so far is saved (FR-19, FR-25; Edge cases; Completion criteria). FR-25's rule does not change, and no outcome does. Rejected: (b) keeping the criterion and staging it on the plan's pure functions only."
  - "Q34 (answered 2026-12-29, option (a); plan Q10) **Opening a room nobody is in once the day's writes are used up.** The room can't start until the limit lifts, new boards and rooms that restart meanwhile included: documented since 2026-12-23, and seen by the probe on 2026-12-28 (Context). The server answers in the room's place, so the tab shows the can't-load message and gets in by itself later. When a room can't answer for another reason, the tab shows the same message until its next attempt (Definitions: can't-load message; FR-20, FR-21; Edge cases; Completion criteria). It also covers the daily limit on reads if the failure arrives in the same way, which is not known (Q32). Why it needed a decision: FR-20 already asked that the tab be told why, but the edge cases expected only saves to fail at this limit. Consequences stated with the change: the wider effect of one client using up the day's writes (Q16), nobody getting back into a room that emptied or restarted until the limit lifts, and attempts to open a board not counting as visits (FR-12). Rejected: (b) no message, only Connecting… or Reconnecting…, with an exception to FR-20."
- **Why:** the sdd skill and this spec's practice record every answer with its date, what it changes and what was rejected.
