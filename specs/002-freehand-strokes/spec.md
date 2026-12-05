# Spec 002 — Freehand strokes with colors
Status: implemented (2026-12-05; validated FR by FR, verdict APPROVED; approved 2026-12-05, amended per Q14; previously approved 2026-11-30)

## Context and objective
Spec 001 (implemented 2026-11-29) gives a shared room by link with live cursors on an empty board. This spec lets participants draw on that board: each participant draws freehand strokes in a color and width they choose, and everyone in the room sees everyone's strokes in near real time.

Why: drawing is the core of a whiteboard, and the next v1 specs (an eraser that removes whole strokes, saved boards) build on strokes. It is the first spec that touches P2 (your own drawing never waits), P3 (everyone ends up seeing the same board) and P4 (no lost work).

Spec 001's requirements stay in force unchanged unless this spec says otherwise; "spec 001 FR-x" refers to them. Its Definitions (room, participant, board area, board position, statuses, reference connection, clean leave, dropped connection) are used here with the same meaning. Two of its Out of scope items are replaced by this spec: "Drawing of any kind", for strokes, colors and widths only; and "Saving anything", only in that the server keeps a room's strokes while the room exists and shows them to every tab admitted to it, including after a reload (FR-19, FR-21). Nothing is kept after the room ends.

**Temporary exception to P4 (accepted by the user 2026-11-30).** A room ends when its last participant is removed and nothing is kept (spec 001 FR-22), and reconnecting is a later spec. So in this spec strokes can be lost in these cases:
1. When the room ends (everyone has left, including a participant alone in the room who reloads and is removed before the rejoin arrives), all its strokes are gone (FR-21). Closed by the saved-boards spec.
2. When a participant's connection ends (it is lost, or the server ends it under FR-27), every point and stroke end of theirs that the server never accepted never reaches the others, whether it was drawn before the end (still waiting for its send, or sent but not accepted) or after it, until their tab notices (up to 30 seconds, spec 001 FR-21); only the points the server accepted are kept (FR-20). Closed by the reconnecting spec.

**Permanent exception to P4 (accepted by the user 2026-11-30).** When several drawers start strokes at about the same moment as the room reaches 500 strokes, the server refuses each start that arrives once the room has 500 (FR-26). Each refused drawer loses that one stroke, even if it had already ended on their board, and sees the stroke-limit notice (FR-24); nobody else ever sees it. Scope: only the stroke the server refused, only on its drawer's board. Why: the room limit keeps a room's strokes bounded, and waiting for the server before showing a stroke would break P2.

In every other case P4 applies: a finished stroke stays on the board for as long as the room exists, including when its drawer leaves, drops or reloads.

**Temporary exception to P2 (accepted by the user 2026-11-30).** A participant can draw only while their tab shows Connected (FR-5): while it is Connecting or Disconnected, pressing on the board draws nothing. While drawing is allowed, a participant's own strokes never wait for the server (FR-2). Closed by the reconnecting spec (v1), which will include drawing while disconnected and sending it later.

## Users
- **Participant:** as in spec 001: anyone with a board link, anonymous, using a desktop web browser with a mouse. Touch and pen in mobile browsers are best effort: they should work, but they are not part of acceptance.

## User stories
- US-1. As a participant, I want to draw freehand on the board with my mouse so that I can sketch ideas.
- US-2. As a participant, I want to choose the color and width I draw with so that I can tell parts of a drawing apart.
- US-3. As a participant, I want to see the other participants' strokes appear as they draw them so that we can work on the same drawing together.
- US-4. As a participant who joins a room later (or reloads), I want to see what is already drawn on the board so that I can join in.

## Definitions
- **Stroke:** one continuous freehand line drawn by one participant, made of an ordered list of points, in one stroke color and one stroke width.
- **Point:** a board position recorded along a stroke: the position where the stroke starts (FR-1); then the pointer's position at each pointer movement over the board that comes at least 16 ms after the stroke's previous point (movements in between are not recorded); and the position where the button is released, if it differs from the previous point (FR-3). So a stroke records at most about 60 points per second, and reaching 500 points takes at least 8 seconds of continuous movement.
- **Over the board:** the pointer is inside the board area and not over a stroke color control, a stroke width control or the stroke-limit notice (these are shown inside the board area). So pressing on those never starts a stroke, and moving onto them ends a stroke in progress (FR-1, FR-3). This term is for drawing only: spec 001's live cursor rules (spec 001 FR-8, FR-12, FR-19) still use the whole board area, so a participant's live cursor keeps showing to the others while their pointer is over these controls or the notice.
- **Stroke in progress:** a stroke whose drawer has not yet ended it (FR-3). A participant has at most one stroke in progress at a time.
- **Finished stroke:** a stroke that has ended (FR-3, FR-20, FR-22).
- **Stroke colors:** the 10 cursor colors of spec 001 (each with a contrast ratio of at least 3:1 against the board background, and at least 15 ΔE00 apart), with these names: red, orange, olive, green, teal, blue, purple, magenta, black, gray. Stroke colors are not unique: several participants may draw in the same color.
- **Stroke widths:** three widths, in logical pixels: Thin (2), Medium (4), Thick (8).
- **Drawing:** pressing the primary mouse button (or touching, best effort) over the board and moving while it stays pressed.
- **Stroke-limit notice:** the text "No more strokes can be added to this board." shown in a tab when FR-23 or FR-24 applies. Once shown, it stays until the tab reloads or moves to another address; it has no dismiss control.

## Functional requirements
FR numbers are stable. Requirements added during clarification are numbered from FR-28 and placed in their section.

### Drawing
- FR-1: WHEN a participant whose tab shows Connected presses the primary mouse button over the board, THE SYSTEM SHALL start a new stroke at that board position in their selected stroke color and stroke width.
- FR-2: WHILE a participant has a stroke in progress, WHEN their pointer moves over the board, THE SYSTEM SHALL record a point (Definitions) and show the new part of the stroke on their own board without waiting for any reply from the server (P2).
- FR-3: WHEN a participant with a stroke in progress releases the button, or their pointer stops being over the board, or their tab stops showing Connected, THE SYSTEM SHALL end that stroke at its last point (on release, the release position, Definitions).
- FR-28: WHILE the primary button stays pressed after the participant's stroke has ended (FR-3, FR-22, FR-24), THE SYSTEM SHALL not start or extend any stroke for them, even if the pointer moves back over the board; a new stroke needs a new press (FR-1).
- FR-4: THE SYSTEM SHALL draw every stroke on every participant's board as a line of its stroke width through its points in order, with round ends and joins, so a stroke of one point appears as a dot of that diameter.
- FR-5: IF a tab does not show Connected (Connecting, Disconnected, the room-full message, or the invalid-link message), THEN THE SYSTEM SHALL not start a stroke when the participant presses on the board.
- FR-6: WHILE a tab shows Disconnected, THE SYSTEM SHALL keep showing the strokes already on its board, unchanged.

### Colors
- FR-7: WHILE a tab shows Connected, THE SYSTEM SHALL show a control for each stroke color and indicate which one is selected.
- FR-8: WHEN a tab receives its admission to its room (spec 001 FR-6), THE SYSTEM SHALL select the participant's own cursor color (spec 001 FR-10) as its stroke color.
- FR-9: WHEN a participant selects a stroke color, THE SYSTEM SHALL use it for every stroke they start afterwards; a stroke in progress keeps the color it was started with.
- FR-10: THE SYSTEM SHALL show each stroke on every participant's board in the color it was started with.

### Widths
- FR-11: WHILE a tab shows Connected, THE SYSTEM SHALL show a control for each stroke width and indicate which one is selected.
- FR-12: WHEN a tab receives its admission to its room (spec 001 FR-6), THE SYSTEM SHALL select Medium (4 logical pixels) as its stroke width.
- FR-13: WHEN a participant selects a stroke width, THE SYSTEM SHALL use it for every stroke they start afterwards; a stroke in progress keeps the width it was started with.
- FR-14: THE SYSTEM SHALL show each stroke on every participant's board in the width it was started with.

### Sharing strokes
- FR-15: WHILE a participant has a stroke in progress, THE SYSTEM SHALL send its recorded points not yet sent to the other participants in the room, oldest first, with at most 10 points in each send, each send at most 1024 bytes (FR-25), and at least 50 ms between any two stroke sends from that tab (at most 20 per second, FR-16's sends included); points beyond 10 wait for the next send.
- FR-16: WHEN a stroke ends while its drawer's tab shows Connected (FR-3, FR-22), THE SYSTEM SHALL send its remaining points and its end in sends bounded and spaced as in FR-15, the first no later than 50 ms after it ended, so no point is lost to the FR-15 spacing.
- FR-17: WHEN a participant receives another participant's stroke points, THE SYSTEM SHALL show them as part of that stroke on their board.
- FR-18: THE SYSTEM SHALL show the strokes stacked (which one is drawn over which where they cross) in the same order on the boards of all participants that have received the same strokes, whatever order the strokes arrived in (P3), with each stroke drawn over every stroke that had already finished on its drawer's board when it was started.
- FR-19: WHEN a tab is admitted to a room that has strokes, THE SYSTEM SHALL show it every stroke on the board, strokes in progress as drawn so far, and then their further points as they arrive (FR-17).
- FR-20: WHEN a participant with a stroke in progress is removed from the room (spec 001 FR-25), THE SYSTEM SHALL end that stroke at the last of its points the server accepted and keep it on the board as a finished stroke.
- FR-21: THE SYSTEM SHALL keep every stroke on the board for as long as the room exists, except a stroke whose start the server refused (FR-24; permanent exception to P4). A room that ends keeps nothing (spec 001 FR-22; temporary exception to P4, see Context).

### Limits
- FR-22: IF a stroke reaches 500 points, THEN THE SYSTEM SHALL end it there (FR-28).
- FR-23: IF a participant presses over the board while their board already shows 500 strokes (finished and in progress), THEN THE SYSTEM SHALL not start a stroke and SHALL show the stroke-limit notice in their tab.
- FR-24: IF the server refuses a stroke's start (FR-26), THEN THE SYSTEM SHALL remove that stroke from the drawer's board, even if it has already ended there, and show the stroke-limit notice within 1 second of the refusal reaching the tab; no other participant sees that stroke (permanent exception to P4, see Context).

### Untrusted input (P10)
- FR-25: IF the server receives a stroke message that is malformed, larger than 1024 bytes, has a point outside the range 0 to 100,000 inclusive on either axis (fractional values allowed), starts a stroke with a color that is not a stroke color or a width that is not a stroke width, starts a stroke while the sender already has one in progress, adds points to or ends a stroke that is not the sender's stroke in progress, or would make a stroke exceed 500 points, THEN THE SYSTEM SHALL discard it without forwarding it to anyone, send nothing back, and keep the sender's connection open.
- FR-26: IF the server receives a request to start a stroke when the room already has 500 strokes, THEN THE SYSTEM SHALL discard it without forwarding it, tell the sender only that the stroke was refused (FR-24), and keep the sender's connection open.
- FR-27: IF the server receives a stroke message from a participant that FR-25 does not discard and FR-26 does not refuse, when 30 of that participant's stroke messages have already been accepted in the preceding 1 second (a sliding window; a stroke message counts as accepted unless it was discarded under FR-25, refused under FR-26 or rejected under this FR; cursor updates are not counted), THEN THE SYSTEM SHALL not accept or forward that message, SHALL end that participant's room connection, and SHALL remove them from the room as for a clean leave: within 2 seconds of the server receiving that message the others no longer see their live cursor and they stop counting toward the 10 (spec 001 FR-14, FR-25), and their stroke in progress ends at its last accepted point (FR-20). Their tab treats this as a lost connection: it shows Disconnected within 30 seconds (spec 001 FR-21) and ends its own stroke in progress (FR-3). Only this limit ends a connection: cursor updates over spec 001 FR-17's limit are still discarded with the connection kept open, and spec 001 FR-16 and this spec's FR-25 and FR-26 still keep it open.

## Non-functional requirements
- NFR-1 (P5): WHEN a participant draws, the other participant's screen SHALL show each new point within 250 ms at the 95th percentile. Measured as spec 001 NFR-1: against the deployed system in desktop Chrome on a reference connection, over at least 200 points, with only the two measuring tabs in the room; each point is timestamped when the drawing tab registers the pointer movement that produced it and when the receiving tab first displays that point, both on the same machine's clock.
- NFR-2 (P5): A tab joining a room that holds 500 finished strokes of 500 points each SHALL show all of them within 10 seconds of showing Connected, as the median of 5 joins, against the deployed system in desktop Chrome on a reference connection. The 10 seconds match spec 001 NFR-2's budget for a first load, and hold on a reference computer without a graphics processor, where the browser takes far longer to draw a full board than to receive it.
- NFR-3 (P14): The stroke color controls and the stroke width controls SHALL work with a keyboard (Tab reaches each one; Enter and Space each select it), SHALL each expose to screen readers the color's or width's name (Definitions) and whether it is selected, SHALL show which one is selected by more than color alone (for example an outline or a check mark), and SHALL each show a keyboard focus indicator while focused, with a contrast ratio of at least 3:1 against the colors next to it. Each control and its selected-state indication SHALL have a contrast ratio of at least 3:1 against what surrounds it. The stroke-limit notice SHALL be exposed to screen readers and announced automatically when it appears, without moving keyboard focus, and its text SHALL have a contrast ratio of at least 4.5:1 against its background. The board area itself (drawing and live cursors) is exempt; the controls and the notice shown inside it are not. Verified by automated tests, as spec 001 NFR-3.
- NFR-4: Spec 001 NFR-1 SHALL still be met when measured as there but with the room already holding 500 finished strokes of 500 points each and nobody drawing during the run; spec 001 NFR-2 to NFR-6 SHALL still be met as stated there.

## Edge cases
- A click without movement: a stroke of one point, shown as a dot of the stroke width (FR-4).
- Two participants draw at the same time, crossing each other's strokes: both strokes appear on both boards, stacked in the same order on both once both have arrived (FR-18). The drawer's own stroke appears at once (FR-2), so its stacking against a stroke drawn at the same moment may change on their board when the other stroke arrives.
- A stroke started after another has finished: drawn over it on every board (FR-18).
- The pointer leaves the board while drawing: the stroke ends there; coming back with the button still pressed draws nothing until the next press (FR-3, FR-28).
- Pressing a color or width control, or moving onto one while drawing: no stroke starts; a stroke in progress ends there; the live cursor keeps showing to the others (Definitions: over the board, FR-1, FR-3).
- The right or middle mouse button: no stroke (FR-1, Definitions).
- A participant changes color or width in the middle of a stroke (for example with the keyboard): the stroke keeps its color and width; the new ones apply to the next stroke (FR-9, FR-13).
- Two participants draw in the same color: allowed; nothing shows who drew which stroke (Out of scope).
- A very long stroke: it ends at 500 points, after at least 8 seconds of continuous movement (FR-22, Definitions: Point); the drawer presses again to continue.
- A fast pointer: points are recorded at most every 16 ms, plus the release position, so the sends (up to 10 points each) keep up with a stroke (Definitions: Point, FR-15).
- A send delayed (for example the tab was busy) with more than 10 points waiting: they go out in several sends, 10 points at most each, at least 50 ms apart; none exceeds 1024 bytes (FR-15, FR-16).
- The room reaches 500 strokes: no new strokes can be started, and nothing removes strokes in this spec (the eraser is a later spec), so the room stays full until it ends (FR-23, FR-21).
- Two participants start the 500th stroke at the same moment: the server accepts one; the other drawer's stroke disappears from their board, even if they had already finished it, and they see the notice (FR-24, FR-26; permanent exception to P4, see Context).
- The stroke-limit notice is showing: it stays until the tab reloads or moves to another address, and is announced once, when it appears (Definitions, NFR-3).
- A tab joins while someone is drawing: it sees that stroke as drawn so far, then the rest as it arrives (FR-19).
- A tab that is Connecting, or shows the room-full or invalid-link message: no color or width controls, and pressing on the board draws nothing (FR-5, FR-7, FR-11).
- A participant reloads: a clean leave and a new join (spec 001 edge cases). Their selected color and width go back to their (possibly new) cursor color and Medium on admission (FR-8, FR-12). If others are in the room, the reloaded tab sees the board's strokes again (FR-19). If they were alone, the room may end before the rejoin arrives (spec 001 FR-25: removal within 2 seconds), and the board may come back empty (FR-21; temporary exception to P4, see Context).
- Everyone leaves and someone opens the same link later: an empty board (FR-21, spec 001 FR-22; temporary exception to P4).
- A participant's connection drops while drawing: the others see the stroke up to the last point the server accepted, as a finished stroke, once that participant is removed (FR-20, within 30 seconds per spec 001 FR-25). Until the drawer's tab notices the loss (up to 30 seconds, spec 001 FR-21), it keeps drawing locally; every point and stroke end the server did not accept, drawn before or after the loss, never reaches the others (temporary exception to P4, see Context).
- The drawer's tab notices the loss mid-stroke: the stroke ends on its board (FR-3) and nothing more is sent (FR-16 applies only while Connected); the server ends it when the drawer is removed (FR-20).
- The drawer's own tab shows Disconnected: its strokes and everyone else's stay visible (FR-6); it can't draw (FR-5), and the color and width controls are hidden (FR-7, FR-11).
- Participants with different window sizes: a stroke, or the part of it, beyond the edge of a smaller window is simply not visible there; it appears when the window grows. Strokes don't move or scale (spec 001 board position).
- Browser zoom other than 100% or a high-density screen: as for cursors in spec 001; acceptance is checked at 100% zoom.
- A participant's live cursor while drawing: it keeps following their pointer on the others' boards as in spec 001 (spec 001 FR-8, FR-9, FR-19).
- Touch (best effort): drawing with one finger works like the mouse; lifting the finger ends the stroke.
- A client that sends malformed or oversized stroke messages, points out of range, unknown colors or widths, strokes that aren't its own, or too many points (FR-25, FR-26): its connection stays open; the others keep drawing and seeing each other's strokes.
- A client that sends more than 30 stroke messages in 1 second, including a normal tab whose messages arrive bunched after a network stall: the server ends its connection; the others see its stroke in progress end at the last accepted point and its cursor disappear within 2 seconds; its tab shows Disconnected, and every point and stroke end the server did not accept is lost, including those drawn before the server ended the connection (FR-27, FR-20; temporary exception to P4, see Context). A message that is also malformed, oversized or otherwise discarded under FR-25, or a start refused under FR-26, is handled by those FRs and never ends the connection (FR-27). Cursor floods are still only discarded (spec 001 FR-17).

## Out of scope
- Erasing strokes (the eraser is a later spec), clearing the board, undo and redo.
- Saving boards: strokes are not kept after the room ends (saved boards are a later spec; temporary exception to P4, see Context).
- Automatic reconnecting, and drawing while disconnected that is sent later (the reconnecting spec, v1).
- Shapes, text, selecting or moving strokes, stroke smoothing beyond FR-4, pressure-sensitive width.
- A free color picker beyond the stroke colors; widths other than the three stroke widths.
- Keeping the selected color and width across reloads.
- Pan and zoom; a board larger than the window that can be scrolled.
- Export (PNG, SVG, PDF).
- Drawing with the keyboard or another non-pointer way (the board area is exempt from P14).
- Showing who drew a stroke.
- Android app (a later spec) and iOS; mobile browsers as acceptance targets (best effort only).
- Limits on connections or new rooms per client (still in the backlog, as in spec 001).

## Completion criteria
- Every FR and NFR has been checked, with evidence, against the deployed system, except NFR-3 (checked by its automated tests, passing in the common checks) and NFR-4 (spec 001 NFR-1 re-measured as stated in NFR-4, spec 001's other checks re-run on the deployed system, plus the hosting account and CI results as in spec 001).
- On the public address: browser A and browser B (two different desktop browsers among Chrome, Edge and Firefox) are in the same room; A selects a color and a width and draws a stroke, which B sees appear while A draws, in that color and width (FR-1, FR-2, FR-7 to FR-17); B draws a stroke crossing A's, and both boards show the same result (FR-18); a third tab C joins and sees both strokes (FR-19).
- The app has been checked in current desktop Chrome, Edge and Firefox (spec 001 NFR-5).
- The measurements for NFR-1, NFR-2 and NFR-4 have been run on the deployed system and their results recorded.
- The project's common checks pass locally and in CI.

## Open questions
Resolved 2026-11-30:
- Q1. Stroke colors: a choice among spec 001's 10 cursor colors, starting with the participant's own cursor color (Definitions, FR-7 to FR-10).
- Q2. Stroke width: a choice of 3 widths, Thin (2), Medium (4) and Thick (8) logical pixels, Medium selected on joining, with keyboard-accessible controls (Definitions, FR-11 to FR-14, FR-25, NFR-3).
- Q3. A tab that joins or reloads sees every stroke currently on the board, kept by the server while the room exists and gone when it ends; spec 001 FR-22 unchanged (FR-19, FR-21).
- Q4. Losing strokes when the room ends, and after an unnoticed connection loss, is accepted as a recorded, temporary exception to P4, closed by the saved-boards and reconnecting specs (Context, FR-20, FR-21).
- Q5. Others see a stroke while it is drawn, point by point, each point within 250 ms at the 95th percentile (FR-15, NFR-1).
- Q6. Limits confirmed: 500 points per stroke (the stroke ends there), 500 strokes per room (then the stroke-limit notice), a full room shown to a joining tab within 5 seconds, stroke messages sent at most 20 per second and accepted at 30 per second per participant, 1024 bytes per message. The plan checks them against the free-tier limits (FR-15, FR-22 to FR-27, NFR-2). (NFR-2 later changed to 10 seconds, Q14, 2026-12-05.)
- Q7. Defaults confirmed by the user: a stroke ends when the pointer leaves the board, and re-entering with the button held doesn't start a new one (FR-3, FR-28); only the primary mouse button draws (FR-1); drawing only while Connected (FR-5); strokes stay visible when Disconnected (FR-6); changing color or width mid-stroke only affects the next stroke (FR-9, FR-13); a drawer's cursor keeps showing to others while drawing (Edge cases); the same stacking order on every board, the drawer's own new stroke possibly re-stacked when a simultaneous one arrives (FR-18); the notice text "No more strokes can be added to this board." (Definitions).
- Q8. The stroke-limit notice, once shown, stays until the tab reloads or moves to another address; no dismiss control; announced once (Definitions, Edge cases).
- Q9. A start refused in a race for the 500th stroke is a permanent exception to P4: only the refused drawer loses that one stroke, even if already finished on their board, and they see the notice (Context, FR-24, FR-26).
- Q10. A participant exceeding the stroke-message limit has their connection ended by the server instead of messages being silently discarded; their stroke ends at the last accepted point; the temporary P4 exception 2 is widened to points drawn after the server stopped accepting them. Cursor updates keep spec 001 FR-17 (Context, FR-20, FR-27).
- Q11. Drawing only while Connected is a temporary exception to P2, closed by the reconnecting spec (Context, FR-5).
- Q12. The reconnecting spec (v1) closes the P2 exception and includes drawing while disconnected and sending it later; this moves MEMORY.md's after-v1 backlog item "offline drawing that merges later" into v1's reconnecting spec (Context, Out of scope).
- Q13. Precision fixes from the second review accepted without a third review: the P4 exception 2 covers every point or stroke end the server never accepted because the connection ended, drawn before or after the end (Q10's loss, worded precisely); at most 10 points and 1024 bytes per stroke send (FR-15, FR-16); FR-24 applies to every start refused under FR-26; FR-25 and FR-26 take precedence over FR-27; the controls and notice are not over the board for drawing but are for live cursors (Definitions); spec 001's "Saving anything" replaced while the room exists (Context); a 3:1 focus indicator (NFR-3).

Changed 2026-12-05 (after approval):
- Q14. NFR-2's target relaxed from 5 seconds to 10 seconds (user decision): on the reference computer without a graphics processor the browser needs about 4.7 seconds to draw a full board, while the server delivers it in about 0.25 seconds. Nothing else in NFR-2 changes; Q6's other limits stand (NFR-2).
