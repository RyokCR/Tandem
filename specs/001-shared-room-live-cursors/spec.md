# Spec 001 — Shared room with live cursors
Status: implemented (2026-11-29; validated FR by FR, verdict APPROVED; approved 2026-11-29, amended per Q19; previously approved 2026-11-25)

## Context and objective
Tandem has no code yet. This spec is the walking skeleton: the thinnest slice that goes end to end through the real, publicly deployed system. Two people open the same board link in their browsers, land in the same room, and each sees the other's pointer move on an empty board in near real time.

Why: it proves the whole path (public address, app loading in a browser, joining a room, sending messages both ways through the server, showing other people's activity) before any drawing logic exists. Every later spec (strokes, saved boards, reconnecting) builds on this path.

## Users
- **Participant:** anyone with a board link, using a desktop web browser. Anonymous, no account (P1). Mobile browsers are best effort: they should work, but they are not part of acceptance.

## User stories
- US-1. As a participant, I want to open the app and get a new empty board with its own link so that I can invite someone by sharing that link.
- US-2. As a participant, I want to open a board link someone sent me and land in their room so that we are on the same board.
- US-3. As a participant, I want to see where the other people in the room are pointing, live, so that I know they are there and what they are looking at.
- US-4. As a participant, I want to know whether I am connected so that I understand why I might not see others.

## Definitions
- **Room:** one shared board, identified by a room ID that appears in the board link. Every tab admitted (FR-4) through the same link while the room exists is in the same room.
- **Room ID (well-formed):** exactly 22 characters, each one of `A`–`Z`, `a`–`z`, `0`–`9`, `-` or `_`. Case matters: two IDs that differ only in letter case are different rooms. Anything else (shorter, longer, other characters, empty) is not well-formed.
- **Board link:** the public web address of the app plus a room ID.
- **Tab:** one open browser tab showing the app.
- **Participant:** a tab admitted to a room, from its admission until the system removes it (FR-25), even if the tab has already left. Each participant counts toward the 10 of FR-4. Two tabs of the same person are two participants. A tab still trying to join is not a participant.
- **Clean leave:** the participant's tab ends its own room connection while the browser and network keep working: closing the tab, reloading, or navigating away (moving the tab to any other address, including through "Start a new board" or Back).
- **Dropped connection:** the room connection ends without a clean leave, for example the network goes down, the computer sleeps, or the browser crashes.
- **Live cursor:** a colored marker on the board showing where another participant's pointer is. It has no label or name.
- **Cursor colors:** a fixed set of 10 colors, each with a contrast ratio of at least 3:1 against the board background, and every two of them at least 15 apart in CIEDE2000 color difference (ΔE00).
- **Board position:** a point measured from the top-left corner of the board area, in the browser's logical pixels (CSS pixels), with no scaling. A cursor at board position (100, 200) appears 100 logical px right and 200 logical px down from the board's top-left corner on every participant's screen, whatever their window size. (No pan or zoom in this spec.)
- **Status:** what a tab shows about its room connection. Once the app has loaded in the tab, it is always exactly one of these, with this exact text:
  - Connecting: "Connecting…"
  - Connected: "Connected"
  - Disconnected: "Disconnected. Reload the page to try again."
  - Invalid-link message: "This board link is not valid." with a "Start a new board" control.
  - Room-full message: "This board is full. Reload the page later to try again, or start a new board." with a "Start a new board" control.
- **Reference connection:** a desktop computer on a network with at least 10 Mbit/s download, at least 2 Mbit/s upload, and a round trip of at most 100 ms to the public address.

## Functional requirements
FR numbers are stable. Requirements added during clarification are numbered from FR-19 and placed in their section. FR-26 to FR-28 were removed on 2026-11-24 (capacity message dropped), and FR-13 on 2026-11-24 (a joiner is not shown existing cursors until they move); their numbers are not reused.

### Joining a room
- FR-1: WHEN a tab opens the app's address without a room ID, THE SYSTEM SHALL pick a new room ID uniformly at random from all well-formed room IDs, put its board link in the browser's address bar without adding a browser history entry (so the browser's Back button skips the address without a room ID and goes to whatever was shown before it), and then handle that board link as in FR-2.
- FR-2: WHEN a tab opens a board link with a well-formed room ID, THE SYSTEM SHALL show that room's board and join the tab to that room.
- FR-22: WHEN a tab joins a room that has no participants (an ID never used before, or one whose last participant has been removed, FR-25), THE SYSTEM SHALL start a new room with that ID and an empty board, keeping nothing from any earlier room with that ID (there is no "board not found").
- FR-3: IF a tab opens a board link whose room ID is not well-formed, THEN THE SYSTEM SHALL not try to join any room and SHALL show the invalid-link message.
- FR-4: IF a tab tries to join a room that already has 10 participants, THEN THE SYSTEM SHALL refuse it and, if the tab is still Connecting when the refusal arrives, show the room-full message.
- FR-29: WHEN a tab's "Start a new board" control is activated, THE SYSTEM SHALL open the app's address without a room ID in the same tab as a new browser history entry, so the tab proceeds as in FR-1 (new room ID, Connecting) and the browser's Back button returns to the board link that showed the message.
- FR-25: WHEN a participant makes a clean leave or their connection drops, THE SYSTEM SHALL stop counting them toward the 10 of FR-4 within 2 seconds of a clean leave or within 30 seconds of a dropped connection.

### Connection status
- FR-20: THE SYSTEM SHALL show exactly one status in each tab at a time once the app has loaded, changing only as follows: a tab joining a room (FR-1, FR-2) starts at Connecting; Connecting changes to Connected, the room-full message or Disconnected; Connected changes to Disconnected. The invalid-link message is shown directly, without Connecting. The invalid-link message, the room-full message and Disconnected stay until the page is reloaded or the tab moves to another address. Every address a tab moves to, including through reloading, "Start a new board" (FR-29) or Back, is handled as newly opened, and its status starts again from these rules.
- FR-5: WHILE a tab that has loaded the app is trying to join its room, THE SYSTEM SHALL show Connecting.
- FR-6: WHEN a tab that is still Connecting receives its admission to its room, THE SYSTEM SHALL show Connected.
- FR-7: IF a tab's attempt to join fails for any reason other than a full room (FR-4) (for example the server is unreachable), or the tab is still Connecting 10 seconds after it opened the app's address or the board link (the 10 seconds include loading the app), THEN THE SYSTEM SHALL at once stop trying to join, without retrying, end any room connection the tab has, and show Disconnected. (Automatic reconnecting is out of scope.)
- FR-21: IF a participant's room connection is lost, THEN THE SYSTEM SHALL, within 30 seconds of the loss, show Disconnected on that tab and, at the same moment, hide all other participants' live cursors on its board. The 30-second limit applies to a tab in the foreground on a computer that stays awake; for a background tab or a sleeping computer it is best effort, and the tab shows Disconnected when it notices the loss.

### Live cursors
- FR-8: WHEN a participant's pointer moves over the board, THE SYSTEM SHALL send its latest board position to the other participants in the room, with at least 50 ms between any two sends from that tab (at most 20 per second, FR-19's sends included). While the pointer does not move, nothing is sent.
- FR-19: WHEN a participant's pointer stops moving or leaves the board, THE SYSTEM SHALL send its last board position (or its leaving) no later than 50 ms after that last movement or the leaving, so the final position is never lost to the FR-8 spacing.
- FR-9: WHEN a participant receives another participant's cursor position, THE SYSTEM SHALL show that participant's live cursor at that board position.
- FR-10: THE SYSTEM SHALL give each participant one of the cursor colors that no other participant in the same room has at the same time.
- FR-23: THE SYSTEM SHALL show each other participant's live cursor in that participant's color.
- FR-24: THE SYSTEM SHALL keep a participant's color unchanged for as long as they stay in the room.
- FR-11: THE SYSTEM SHALL NOT show a participant their own live cursor (their normal system pointer is enough).
- FR-12: WHEN a participant's pointer leaves the board area, THE SYSTEM SHALL hide that participant's live cursor on the others' boards within 1 second.
- FR-14: WHEN a participant makes a clean leave, THE SYSTEM SHALL remove their live cursor from the others' boards within 2 seconds.
- FR-15: IF a participant's connection drops, THEN THE SYSTEM SHALL remove their live cursor from the others' boards within 30 seconds.

### Untrusted input (P10)
- FR-16: IF the server receives a message that is malformed (including an unknown message type or a position that is not a finite number), larger than 1024 bytes, has a position outside the range 0 to 100,000 inclusive on either axis (fractional values allowed), or is for a room the sender has not joined, THEN THE SYSTEM SHALL discard it without forwarding it to anyone, send nothing back, and keep the sender's connection open.
- FR-17: IF the server receives a cursor update from a participant when 30 of that participant's updates have already been forwarded in the preceding 1 second (a sliding window), THEN THE SYSTEM SHALL discard that update without forwarding it. (No limit on connections or rooms per client in this spec; see Out of scope.)

### Deployment
- FR-18: THE SYSTEM SHALL be reachable by participants at a public HTTPS address, and board links SHALL use that address.

## Non-functional requirements
- NFR-1 (P5): WHEN a participant moves their pointer, the other participant's screen SHALL show the live cursor at the new position within 250 ms at the 95th percentile. Measured against the deployed system in desktop Chrome on a reference connection, over at least 200 updates, with only the two measuring tabs in the room. Each update is timestamped when the sending tab registers the pointer movement and when the receiving tab first displays the cursor at that position, both on the same machine's clock.
- NFR-2 (P1): A first-time visitor (empty browser cache) on a reference connection SHALL see the empty board and Connected within 10 seconds of opening a board link, as the median of 5 loads.
- NFR-3 (P14): Every status (Definitions) SHALL be exposed to screen readers, and every status change SHALL be announced automatically without moving keyboard focus. Statuses SHALL meet WCAG AA contrast. The "Start a new board" control SHALL work with a keyboard. The board area itself is exempt. Verified by automated tests that check: each status's exact text is exposed to assistive technology; each status change is sent as an announcement while keyboard focus stays where it was; Tab reaches "Start a new board", and Enter and Space each activate it; each status text has a contrast ratio of at least 4.5:1 against its background. These tests verify what the app exposes to assistive technology, not the behaviour of a specific screen reader (see Out of scope).
- NFR-4 (P12): Running the system SHALL cost $0 a month, using only free tiers with no paid add-ons. Reaching a free-tier limit SHALL never cause a charge; it may only refuse or stop service, and participants then see the ordinary statuses (for example Disconnected) or the page does not load.
- NFR-5 (P13): The app SHALL work in current desktop Chrome, Edge and Firefox; these three are the acceptance targets. Mobile browsers are best effort and not checked for acceptance.
- NFR-6: The project's common checks SHALL run automatically on every push to the repository and every pull request, with the result visible in the repository.

## Edge cases
- Two tabs of the same browser on the same board link: they are two participants and see each other's cursors.
- Participants with different window sizes: a cursor positioned beyond the edge of a smaller window is simply not visible there; it reappears when it moves back into view.
- Browser zoom other than 100% or a high-density screen: the cursor is the same number of logical pixels from the board's corner, which may be a different physical distance. Acceptance is checked at 100% zoom.
- A participant joins and never moves their pointer: others see no cursor for them (there is nothing to show yet). They still count toward the 10 until removed (FR-25).
- A participant's pointer stays still: nothing is sent (FR-8); those who already see their cursor keep seeing it where it is, without fading, while they are connected. A tab that joins meanwhile sees no cursor for them until their pointer next moves.
- A fast movement that stops right after an update was sent: the final position still arrives (FR-19).
- Touch screens (best effort): there is no hover, so a touch participant's cursor is shown only while their finger is on the board, and hidden when it lifts (same as FR-12).
- The 11th tab tries to join a full room: it gets the room-full message (FR-4). A new tab can join once someone stops counting: at most 2 seconds after a clean leave, at most 30 seconds after a drop (FR-25).
- A well-formed room ID with no participants in it (FR-22): an empty room starts with that ID.
- Everyone leaves a room and someone opens the same link later: a new empty room starts with that ID; nothing (including cursor colors) carries over (FR-22).
- A board link with extra characters, wrong length, forbidden characters, or an empty room ID (FR-3).
- Room IDs that differ only in letter case: different rooms (Definitions).
- Pressing Back right after FR-1 put a new board link in the address bar: the browser goes to whatever was shown before the app's address (another site, or the board link that showed a message, FR-29), not to the app's address without a room ID (FR-1).
- Pressing Back after "Start a new board": the browser returns to the board link that showed the message, which is handled again like any newly opened link, and the new board's connection ends as a clean leave (FR-29, FR-20, FR-2, FR-3).
- A tab that gets the room-full message shows Connecting first, then the room-full message, and never Disconnected afterwards (FR-20).
- An admission or refusal that would arrive more than 10 seconds after opening: the tab has already stopped trying and shows Disconnected; it never shows Connected or the room-full message afterwards and sends no cursor positions (FR-7, FR-20).
- A client that sends malformed or oversized messages, positions outside the range, or a flood of updates (FR-16, FR-17): its connection stays open; the other participants stay connected and keep seeing each other's cursors.
- One client opening many connections or creating many rooms: not limited in this spec beyond FR-4 and FR-17 (Out of scope).
- The server is unreachable when the page loads: the tab shows Disconnected at once, without retrying (FR-7).
- The network goes down while connected: the tab shows Disconnected and hides all other cursors within 30 seconds (FR-21); the others lose its cursor within 30 seconds (FR-15).
- A background tab or a sleeping computer loses its connection: best effort; the tab shows Disconnected when it notices (FR-21).
- Closing a tab while the network is down: this is a dropped connection, not a clean leave (FR-15).
- Reloading the page: a clean leave followed by a new join of the same room (FR-14, FR-2); the cursor color may change, and the rejoined tab sees others' cursors only once they move. In a full room the rejoin may be refused while the old tab still counts, up to 2 seconds (FR-25, FR-4).
- A free-tier limit is reached: there is no specific message; participants see the ordinary statuses (for example Disconnected) or the page does not load (NFR-4).
- Running out of colors: not possible, since a room holds at most 10 participants (FR-4) and there are 10 cursor colors.

## Out of scope
- Drawing of any kind: strokes, colors, eraser, shapes.
- Saving anything: the board is empty and nothing is stored about it between visits.
- Accounts, login, names, labels or avatars for participants or their cursors.
- Automatic reconnecting after a dropped connection (the user reloads).
- Pan and zoom.
- A list of participants or a participant count.
- A "copy link" button (the address bar holds the board link).
- Android app (a later spec) and iOS.
- Mobile browsers as acceptance targets (best effort only).
- Automatic deployment from CI (a later spec). A manual deploy to the public address is enough; CI only runs the common checks (NFR-6).
- Custom domain.
- Limits on connections or new rooms per client, beyond the per-room limit (FR-4) and the cursor rate limit (FR-17). For the backlog.
- A specific capacity message when free-tier limits are reached. For the backlog.
- A manual check with a real screen reader (NVDA in desktop Chrome on Windows). For the backlog.

## Completion criteria
- Every FR and NFR has been checked, with evidence, against the deployed system, except NFR-6 (checked in the repository's CI results), NFR-4 (checked in the hosting account: free tiers only, no paid add-ons) and NFR-3 (checked by its automated tests, passing in the common checks).
- On the public address: browser A opens the app and gets a new board link (FR-1); browser B (a different desktop browser among Chrome, Edge and Firefox) opens that link (FR-2); both show Connected (FR-6); each sees the other's live cursor follow the pointer in its own color (FR-8 to FR-10, FR-23); closing B removes its cursor from A within 2 seconds (FR-14).
- The app has been checked in current desktop Chrome, Edge and Firefox (NFR-5).
- The latency measurement for NFR-1 and the load measurement for NFR-2 have been run and their results recorded.
- The project's common checks pass locally and in CI (NFR-6).

## Open questions
Resolved 2026-11-24:
- Q1. Unknown well-formed room ID: starts a new empty room with that ID (FR-2, FR-22).
- Q2. Platforms: desktop web only (Chrome, Edge, Firefox) for acceptance; mobile browsers best effort; Android app in a later spec (NFR-5, Out of scope).
- Q3. Cursor identity: color only, system-assigned; no labels or names (FR-10).
- Q4. Numbers confirmed: 10 participants, 250 ms p95 over 200+ updates on the deployed system, 2 s / 30 s removal, 20/s sent, 30/s accepted (FR-4, FR-8, FR-14, FR-15, FR-17, NFR-1).
- Q5. A real deploy to the public address is required for acceptance; a manual deploy is enough; CI runs only the common checks; auto-deploy in a later spec (FR-18, NFR-6, Out of scope).
- Q6. Everyone counts toward the 10 until removed: up to 2 s after a clean leave, up to 30 s after a drop. A reload in a full room may occasionally be refused (FR-25, Edge cases).
- Q7. When the last participant leaves, the room ends; opening the same link later starts a new empty room with that ID (FR-22).
- Q8. After a tab's own connection is lost, all other participants' cursors on its board are hidden (FR-21).
- Q9. The room-full message offers a "start a new board" control, as on the invalid-link message, plus a hint to reload later (Definitions, FR-4).
- Q10. Reversed on 2026-11-24: the capacity message is dropped to simplify the walking skeleton. When a free-tier limit is reached, participants see the ordinary statuses or the page does not load (NFR-4); a specific message goes to the backlog (Out of scope).
- Q11. The new board link replaces the current history entry; Back goes to the page before the app (FR-1).
- Q12. No per-client connection or room limits in this spec; they go to the backlog (Out of scope).
- Q13. No longer applies (the capacity message it qualified was dropped, see Q10).
- Q14. A join that clearly fails before 10 seconds (for example the server is unreachable) shows Disconnected at once, with no retry (FR-7).
- Q15. "Start a new board" does the same as opening the app's address in the same tab: new room ID, Connecting. Back returns to the link that showed the message (FR-29).
- Q16. The FR-21 30-second limit applies to acceptance only for a foreground tab on a computer that stays awake; background tabs and sleeping computers are best effort, and the tab shows Disconnected when it notices (FR-21).
- Q17. NFR-1 is measured with only the 2 measuring tabs in the room (NFR-1).
- Q18. Cut: a new joiner sees each existing cursor the next time that participant moves; last positions are not kept or sent on join. FR-13 removed, number not reused (Edge cases).

Changed 2026-11-29 (after approval):
- Q19. NFR-3's verification changed from a manual NVDA check to automated tests (user decision); the requirement itself is unchanged. A manual screen-reader check moved to the backlog (NFR-3, Out of scope, Completion criteria).
