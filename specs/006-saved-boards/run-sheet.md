# Run sheet for task 14 (spec 006, saved boards)

Steps 2 to 16 of T14 in `tasks.md`, same numbers and order. Fill in the blanks (`____`) as you go; the last page collects the figures Claude needs.

**Filled in on 2027-01-02** by Claude, from what the user pasted or told. "Not recorded" means that nobody wrote it down; board links are left out on purpose. What turned out wrong in the sheet is marked **Corrected 2027-01-02**. Only step 16 is still to do. The results in full are in T14 of `tasks.md`.

**How to read it.** Text in `this style` is copied from the code, so it should match exactly. Parts in `<angle brackets>` vary, and `…` stands for text left out (only in `Connecting…` and `Reconnecting…` is it part of the text itself). **[yes]** marks a commit, push or workflow run: each one needs its own yes from you at that moment. **(not checked)** marks something nobody on this project has been able to confirm, mostly how a GitHub or Cloudflare page looks. These versions of the two workflows had never run on GitHub when this was written; both have now (steps 5, 8 and 11).

**If anything differs from what a step says:** stop, don't start the next step, and tell Claude. Keep the run's link, or a screenshot.

## Overview

Times marked ~ are estimates; earlier run times were not recorded.

| Step | What | Who | Time |
|---|---|---|---|
| 2 | Create the secret in GitHub | You | 3 min |
| 3 | Commit, push, CI green | You | 5 min + CI |
| 4 | Browser A on the old build | You | 5 min |
| 5 | First deploy | You start it | ~10 to 15 min |
| 6 | Look at browser A, **one try only** | You | 3 min |
| 7 | Cloudflare figures | You | 5 min, after a ~15 min wait |
| 8 | "measure", then figures again | You start it | ~30 to 45 min + 20 min |
| 9 | Board survives everyone leaving | You | 10 min |
| 10 | Browsers A and B, before the second deploy | You | 5 min |
| 11 | Second deploy, with the full rooms | You start it | ~35 to 50 min + 20 min |
| 12 | Look at A and B | You | 5 min |
| 13 | Chrome, Edge and Firefox | You | 15 min |
| 14, 15 | Compare figures, update documents | Claude | ~5 min |
| 16 | Commit and push the documents | You | 5 min + CI |

About 3.5 to 4.5 hours in all, much of it waiting.

**No gap between these:**
- **4 → 5 → 6.** Browser A stays open the whole time.
- **5 → 7.** No other run and no drawing before the figures are read. (Step 6 comes in between and is fine.)
- **10 → 11 → 12.** Browsers A and B stay open the whole time.

**Good places to pause, even until another day:** after 3, 7, 8, 9, 12 or 13.

**The 19:00 rule.** Cloudflare's daily counters reset at 00:00 UTC. This computer is on Eastern time, so that is **19:00** in winter. A run and its figures must be finished before then. Latest start: step 5 by 18:00; steps 8 and 11 by 17:15.

## Rules for the whole sheet

1. **Always choose the branch `spec/006-saved-boards`** when you run a workflow. GitHub will probably offer `main` first. `main` still has the old code: a deploy from it would put back a build that saves nothing, and nothing would stop it.
2. **Never click "Re-run" on an older run** of "deploy". It would put that older code back.
3. Never use Cloudflare's own rollback, and never deploy from this computer.
4. Don't push anything between step 5 and step 11, so that both deploys use the same code.
5. Don't change the secret after step 5. If you have to, tell Claude first.
6. The secret's value never goes in a file, a log, a screenshot or a chat.

**To start a workflow** (used in steps 5, 8 and 11): open https://github.com/RyokCR/Tandem/actions → click the workflow's name on the left ("deploy" or "measure") → **Run workflow** → under "Use workflow from" choose `spec/006-saved-boards` → check the input named in the step → the green **Run workflow** button. After a few seconds the run appears in the list. Click it to follow it. Its **summary** (the result blocks) is on the run's own page, below the diagram.

---

## Step 2. Create the secret

**Who:** you. **Skip it if you have already done it:** open https://github.com/RyokCR/Tandem/settings/secrets/actions. If `MEASURE_SECRET` is in the list of repository secrets, it is done. GitHub never shows the value, only the name.

**Do:**
1. In PowerShell, run this. It copies a random value to the clipboard and shows nothing:

   ```powershell
   $b = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); ([BitConverter]::ToString($b) -replace '-').ToLower() | Set-Clipboard
   ```
2. In GitHub: repository **Settings** → **Secrets and variables** → **Actions** → tab **Secrets** (not Variables) → **New repository secret**.
3. Name: `MEASURE_SECRET`. Secret: paste. Click **Add secret**.
4. Copy any other text, so the value leaves the clipboard. If you use clipboard history (Windows key + V), delete it there too.

Only letters, digits, `-` and `_` work; the command above gives only letters and digits. You don't create anything in Cloudflare: the deploy sends the value there.

**Expect:** the list shows `MEASURE_SECRET`, next to `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`.

**Write down:** name is in the list: yes, per the user ("steps 2 and 3 are done")

**If it differs:** if one of the two `CLOUDFLARE_` names is missing, stop and tell Claude.

## Step 3. Commit, push, CI green

**Who:** you. **[yes]** for the commit, **[yes]** for the push.

**Do:** in `C:\repos\Tandem`:

```powershell
git status -sb
git log -1 --oneline
```

- The first line should be `## spec/006-saved-boards...origin/spec/006-saved-boards`. If it also says `ahead`, there is something to push.
- Lines under it are files not committed yet. This sheet is one of them until you commit it.

Commit and push what is pending. Then open https://github.com/RyokCR/Tandem/actions → **CI** and find the run for that commit on `spec/006-saved-boards`.

**Expect:** CI green on the commit that `git log -1` shows.

**Write down:** commit `d25a8ba`; CI green: yes, per the user; link: not recorded

**If it differs:** CI red: stop, send Claude the link.

---

## Step 4. Browser A on the old build

**Who:** you. **When:** just before step 5, with time to go on to step 6.

**Before you start:** set the computer not to sleep (Windows Settings → System → Power).

**Do:**
1. In Chrome, Edge or Firefox, open a **new window with a single tab**: https://tandem.ryokwr.workers.dev. The address changes to a board link.
2. Check which build it is. The screen doesn't show it, so: press F12 → **Network** tab → filter **WS** (WebSockets) → reload the page → click the one entry → look at its address (Request URL). It ends in `v=50577049748-1`. Close F12.
3. Wait for `Connected` at the top left, then draw one clear stroke.
4. **From now on don't reload, close or leave this tab.** Keep its window visible on the screen: a browser may unload a hidden tab to save memory and load it again later, and then the test is lost.

**Expect:** `Connected`, your stroke, and the row of controls at the top left.

**Write down:** browser: not recorded; time: not recorded; build seen after `v=`: not recorded (Cloudflare's page showed spec 005's version `3bea18e9` live, and the deploy gave `50577049748-1` as the previous one); board link: left out

**If it differs:** another number after `v=`: stop, the live build isn't the expected one. If you can't find the entry, go on: the deploy states the build too ("Previous deploy", step 5).

## Step 5. First deploy

**Who:** you start it. **[yes]** for the run.

**Before you start:** it's before 18:00; browser A is ready; then take **reading 0** of the Cloudflare figures, as step 7 explains. Without it, step 7 can't tell the run from earlier use that day.

**Do:** start **deploy** on `spec/006-saved-boards`, with the box *"Also measure spec 006 NFR-1 (b), five full rooms drawn before the upload (about 20 minutes more)"* **NOT ticked**.

That box is also your check of the branch: `main` has no such box. If you don't see it, the branch is wrong, or GitHub shows `main`'s form (not checked). Don't start the run; tell Claude.

**Expect:** the run ends green. In its summary:
- **Version**: `<run number>-1`. This is the new live version.
- **Previous deploy**: `50577049748-1`.
- **Deploy**: the address, and a line with `Current Version ID`.
- **check-deployed**: 47 lines starting `PASS`, one starting `SKIP`, none `FAIL`. The ones to look for:

| Line starts with | Should say |
|---|---|
| `SKIP 006 FR-3:` | `the previous deploy (50577049748-1) saves nothing: its welcome has no wake` |
| `PASS 005 FR-35:` | `the deployed version <new> differs from the previous deploy's 50577049748-1; …` |
| `PASS 005 FR-34 warm profile:` | `the Chrome profile that loaded … before the upload loaded it again and was admitted …` |
| `PASS 002 FR-21:` | `after everyone left the 500-stroke room, a rejoin got its 500 strokes, …` |
| `PASS 006 FR-1:` | `a room drawn on and partly erased, left by everyone and joined again showed the same board …` |
| `PASS 006 FR-17:` | `each of the <number> rooms this run made shows an empty board to a new join …` |

The one SKIP is normal, this time only: that check draws a board before the upload and looks for it afterwards, and the old build doesn't save boards. Any other SKIP is not normal. Two steps of the run are also grey or skipped because the box isn't ticked: "Draw five full rooms before the upload" and "NFR-1 (b), the full rooms after the upload".

**Write down:** run link https://github.com/RyokCR/Tandem/actions/runs/53231624200 (attempt 1); Version `53231624200-1`; Current Version ID `2416a53f-75ab-4ed0-a913-b9f0e2a6dd1e`; PASS 47, SKIP 1 (`006 FR-3`, as expected), FAIL 0. Deployment created 2027-01-02 01:49:09 UTC, 20:49 on January 1 here. 30 rooms emptied (1520 strokes).

**If the run ends red**, open it and see where the step named **Deploy** is:

| What you see | What it means | What to do |
|---|---|---|
| Red before "Deploy" (for example `GitHub has no MEASURE_SECRET …`) | Nothing was uploaded. The old build is still live | Browser A is still good: leave it open. Tell Claude. Another run needs another yes |
| "Deploy" itself is red | It may or may not have been uploaded | Don't run anything. Look at browser A (step 6) and tell Claude what it shows |
| "Deploy" green, something later red | The new build **is** live | Do step 6 now, it is the only chance. Then send Claude the `FAIL` lines. Don't run it again, and don't put the old build back |

## Step 6. Look at browser A (one try only)

**Who:** you. **When:** as soon as "Deploy" is green; no need to wait for the whole run. **Before reloading the tab.**

**Expect, before reloading:**
- At the top left: `Tandem has been updated. Reload the page to keep working.`
- Your stroke is still there.
- The controls (colors, widths, erasers) are gone, and pressing on the board draws nothing.

It may show `Reconnecting…` first. Give it up to 2 minutes.

**Corrected 2027-01-02:** 2 minutes can be too short. The tab may go on showing `Connected`, with the controls, for longer, and the message comes later. Keep the tab open and wait. Probable reason, not confirmed: Cloudflare doesn't restart every running room at once, and a tab stays on the old version until its room restarts.

**Do:** take a screenshot (Windows key + Shift + S). Then reload. If the browser asks whether to leave or reload the page, confirm.

**Expect, after reloading:** `Connected`, the controls are back, and the board is **empty**. That is right: the old build saved nothing.

**Write down:** time: not recorded; text shown: `Connected` at first, and the updated message later, not within the 2 minutes; stroke kept: yes; controls gone: yes; pressing draws nothing: not recorded; after reloading: Connected: not recorded; empty: yes. In the user's words: "stroke kept, controls gone, after reloading the board is empty"

**If it differs, or you missed it:** write down what you saw, or "missed". Both are valid results. **It is never repeated by deploying the old build again.** If it still says `Connected` 5 minutes after "Deploy" went green, take a screenshot and tell Claude before reloading.

## Step 7. Cloudflare figures after the first deploy

**Who:** you. **When:** before any other run and before drawing anything else. Close browser A first. Wait about 15 minutes after the run ends: how late the figures arrive is not documented.

**Do:**
1. https://dash.cloudflare.com → **Tandem's account**, not the one used for the probe.
2. **Durable Objects** → the namespace of the `tandem` Worker → **Metrics** tab → a range that covers today.
3. For each of the four figures, add up the points **from 19:00 yesterday until now** (that is "today" in UTC). If you read them after 19:00, count from 19:00 today.

**Corrected 2027-01-02:** the path is right, and the namespace is `Room`. Choose "Last 24 hours", reload the page before each reading (one left open can be old), and use the totals it shows; nothing was added up point by point. Each run is the difference between two readings.

You found this path on the probe account on 2026-12-29: one point an hour, in this computer's time, values read off the chart. **Not checked:** the path and the namespace's name on Tandem's account; whether rows read and requests have their own chart; where the stored size is; whether the page has changed since. If a figure isn't there, write "not shown". (Checked since: see the correction above. Rows read, rows written, requests and total storage are all shown.)

**Expect**, as the difference between this reading and reading 0:

| Figure | First deploy, about | Daily free limit | 25% line (stop if over) |
|---|---|---|---|
| Rows written | 3,300 | 100,000 | 25,000 |
| Rows read | under 5,000 | 5,000,000 | 1,250,000 |
| Requests | under 2,000 | 100,000 | 25,000 |
| Time in memory (GB-s) | under 455 | 13,000 | 3,250 |
| Stored | no estimate to compare | 5 GB in total | none |

These are the plan's estimates; this run was never counted by itself.

**About requests:** Cloudflare bills 20 messages as 1 request. Whether the chart shows messages or billed requests is not known. If it shows about 20 times the expected number, that is probably why: write it down as shown and tell Claude, it isn't a failure yet.

**Corrected 2027-01-02:** it shows neither. "Requests" there counts connections. Messages are a figure of their own ("incoming WebSocket messages"), so note both: what Cloudflare bills is about requests + messages ÷ 20. "Errors" also counts connections that ended, such as a closed tab, so it isn't a count of failures.

**Write down:** done, on the last page: readings 0 and 1, each with its time. (Readings 0, 3 and 4 are not in `tasks.md`; they are added here so that each run can be told apart.)

**If it differs:** lower than expected: read again 15 minutes later and keep both. Over a 25% line: stop and tell Claude.

---

## Step 8. "measure", then the figures again

**Who:** you start it. **[yes]** for the run.

**Before you start:** step 7 is written down; it's before 17:15; nobody draws on the site until the last reading. If it is another day, take a new reading just before, and use it as "before".

**Do:** start **measure** on `spec/006-saved-boards`. **Leave `address` as it is**, `https://tandem.ryokwr.workers.dev`: the secret is sent to whatever address is there. This form looks the same on `main` and on the branch (not checked), so look twice at the branch. On the run's page, check that it shows the branch `spec/006-saved-boards`.

It took about 30 minutes on this computer; GitHub may be slower.

**Expect:** the run ends green. Its summary has **Network figures** and **measure.mjs**. The second starts with `version <the version of step 5> (learned from the server)` and has 14 results with `PASS`:

| Result | Target | Spec 005's live run, to compare |
|---|---|---|
| `001 NFR-1` | p95 up to 250 ms | 68.9 ms |
| `001 NFR-2` | median up to 10000 ms | 760 ms |
| `002 NFR-1` | p95 up to 250 ms | 93.5 ms |
| `002 NFR-2` | median up to 10000 ms | 2421 ms |
| `002 NFR-4` | p95 up to 250 ms | 69.6 ms |
| `003 NFR-1 (005 NFR-5, Stroke eraser)` | p95 up to 250 ms | 75.0 ms |
| `003 NFR-4 (005 NFR-5, Stroke eraser)` | p95 up to 100 ms | 17.3 ms |
| `005 NFR-1` | p95 up to 250 ms | 86.1 ms |
| `005 NFR-2` | p95 up to 100 ms | 30.6 ms |
| `004 NFR-1` | each of 5 up to 15000 ms | 865 to 892 ms |
| `004 NFR-2 (Stroke eraser, 005 NFR-4)` | each of 5 up to 3000 ms | 707 to 720 ms |
| `005 NFR-6` | each of 5 up to 3000 ms | 125 to 158 ms |
| `006 NFR-1 (a)` | median up to 10000 ms | new; 1,294 ms on this computer |
| `PASS 006 FR-17: each of the 21 rooms this run made shows an empty board …` | all emptied | new |

Most results say `PASS (target: …)` on a line below their name. Also look for:
- After each of the 5 joins of `006 NFR-1 (a)`, a line ending `read from storage`.
- In the `001` and `002 NFR-2`/`NFR-4` results, `measurement room: measure and the same room life in all <number> welcomes of the run`.
- **The worst case. A green run does not prove it**, because this part is recorded only and never turns the run red. Find `006 worst case … (record only)` and under it:
  - `first tab: <number> ms from Connected to the last board change …`. This is the figure. It was 2,802 ms on this computer.
  - a line ending `read from storage`.
  - `raw join, read again: <bytes> bytes in <number> messages from welcome to ready (500 strokes, 500 erase), …`.
  - If instead it says `006 worst case: not recorded (<reason>)` or `first tab: not shown`, stop and tell Claude, even if the run is green.

`real pointer events blocked while the button was held: <number>` and `unexpected losses: none` are only information.

**Then:** wait about 15 minutes and take reading 2, as in step 7. Expect, as the difference from the reading before the run:

| Figure | "measure", about | 25% line (stop if over) |
|---|---|---|
| Rows written | 3,951 (the plan allows up to 10,000) | 25,000 |
| Rows read | 5,531 | 1,250,000 |
| Requests | 5,525 | 25,000 |
| Time in memory (GB-s) | 225 | 3,250 |

These were counted on this computer; the live ones may differ somewhat.

**Write down:** run link: not recorded, by the user's choice ("forget about the link, i will give you the cloudflare data now"). The run was green, on `53231624200-1`, on the evening of January 1. Figures: last page.

**If it differs:** any `FAIL`, or the run red: stop and send the link and those lines. Lines that say `MEASURE_SECRET is not in the environment` or `the server has another MEASURE_SECRET or none …` point to the secret of step 2. If the line `006 FR-17` is `FAIL`, it lists the rooms it couldn't empty: keep it.

## Step 9. A board survives everyone leaving

**Who:** you. **When:** after reading 2.

**Before you start:** pick A and B, two different browsers among Chrome, Edge and Firefox. C can be the third one. Make the windows about the same size: a small window hides what lies further right or down.

**The controls have no text or labels.** From left to right: 10 color dots (red, orange, olive, green, teal, blue, purple, magenta, black, gray), 3 lines (Thin, Medium, Thick), the **Eraser** (a slanted rectangle, partly filled) and the **Stroke eraser** (a wavy line crossed by a slash). While an eraser is selected, three dots for its size appear to the right (Small, Medium, Large). Clicking the selected eraser again, or any color, goes back to drawing.

**Do:**
1. A: open https://tandem.ryokwr.workers.dev, wait for `Connected`, copy the link from the address bar. B: open that link.
2. Draw in this order, all with the Thick line unless it says otherwise:

   | | Browser | Stroke |
   |---|---|---|
   | 1 | A | **Blue**, a long horizontal line near the top |
   | 2 | B | **Red**, a long vertical line that crosses the blue one near its top end |
   | 3 | A | **Green**, a diagonal that crosses the blue line somewhere else, away from the red one |
   | 4 | B | **Orange**, Medium, a short line at the bottom left, touching nothing |
   | 5 | B | **Black**, Thin, a wavy line at the bottom right, touching nothing |
3. A: select the **Eraser**, size Medium (already selected), and click once on the middle of the **red** line, where nothing else is. It splits in two.
4. A: select the **Stroke eraser** and click once on the **orange** line. All of it goes.
5. Check that A and B look the same. Take a screenshot.
6. Close both tabs. **Wait at least 2 minutes.** Nobody opens the link meanwhile.
7. C: open the link.

**Expect in C:** `Connected`, and the same board as the screenshot: 4 strokes; red in two pieces with the same gap; no orange; at the crossings, red over blue and green over blue.

**Expect in all three, all the time:** neither of these texts ever shows:
- `This board isn't being saved right now. New changes may be lost.`
- `This board can't be loaded right now. Tandem will keep trying.`

**Write down:** A and B: Chrome and Firefox; C: not recorded; closed at: not recorded; opened at: not recorded; same board, pieces and stacking: "it worked"; no message about saving: none in the screenshot taken before closing, and none reported; link: left out

**If it differs:** screenshot of C next to the one before, and tell Claude. Keep the link.

---

## Step 10. Browsers A and B before the second deploy

**Who:** you. **When:** just before step 11, with time to go on to step 12 (about an hour).

**Before you start:** the computer doesn't sleep. Two different browsers, each in its own window with one tab, **both visible side by side**, so that no browser unloads them.

**Do:**
1. A: open https://tandem.ryokwr.workers.dev (a new board). B: open A's link.
2. A and B: draw two strokes each. A: cut the middle of one of B's with the Eraser, and remove another stroke with the Stroke eraser.
3. Check that both look the same. Take a screenshot: it is what must come back.
4. Don't reload or close either tab. Go to step 11.

**While step 11 runs, if you can:** have one browser drawing at the moment of the deploy.
- The upload does **not** come at the start. It comes after the app is built and the five rooms are drawn, so 20 minutes or more after the run starts.
- Open the run → the **deploy** job, and watch its list of steps. When **"Draw five full rooms before the upload"** is done, get ready in browser A.
- The next step, **"Draw a board before the upload"**, is short. When it ends and **"Deploy"** starts, draw slow strokes in A, one after another (a stroke ends by itself after some seconds of drawing; press again). Stop when the text at the top is no longer `Connected`.
- Whether GitHub's page shows the steps in time is not checked. To be safe, start drawing as soon as the five rooms are done.
- **Missing that moment is fine.** Write "missed" and go on with step 12. What isn't optional is looking at both tabs before reloading them: in spec 005 that was missed.

**Write down:** A: Chrome; B: Firefox; link: left out; drawing as it landed: no, the user was not drawing at that moment

**If it differs:** if A and B don't look the same before the deploy, stop and tell Claude before starting step 11.

## Step 11. Second deploy, with the full rooms

**Who:** you start it. **[yes]** for the run.

**Before you start:** it's before 17:15; nothing was pushed since step 5; A and B are ready; take reading 3 of the Cloudflare figures.

**Do:** start **deploy** on `spec/006-saved-boards`, this time with the box *"Also measure spec 006 NFR-1 (b), five full rooms …"* **ticked**.

**Expect:** the run ends green. In its summary:
- **Version**: a new one. **Previous deploy**: the Version of step 5.
- **check-deployed**: 48 lines starting `PASS`, **no `SKIP`**, no `FAIL`. Look for:
  - `PASS 006 FR-3: a room drawn on and partly erased on <version of step 5>, before the upload, shows the same board on <new version>: 3 strokes, 2 of them with parts erased`
  - `PASS 005 FR-35: the deployed version <new version> differs from the previous deploy's <version of step 5>; …`
- **Spec 006 NFR-1 (b)**:
  - `006 NFR-1 (b): 5 rooms drawn on <version of step 5>, joined first on <new version>`
  - `join 1: <number> ms` to `join 5: …`, each followed by a line ending `read from storage`
  - `006 NFR-1 (b): median <number> ms of 5 joins read from storage: PASS (target: <= 10000 ms, the median of 5 that count)`
  - `PASS 006 FR-17: each of the 5 rooms this run made shows an empty board to a new join (2500 strokes erased)`

**Green is not enough here either:** a check that was skipped doesn't turn the run red. If you see `SKIP 006 FR-3` or `SKIP 006 NFR-1 (b)`, stop and tell Claude.

**Write down:** run link https://github.com/RyokCR/Tandem/actions/runs/53318572751 (attempt 1); Version `53318572751-1`, **now live**; Current Version ID `c9903cad-bf64-4a1f-a881-7d7236adc6bf`; PASS 48, SKIP 0, FAIL 0. Deployment created 2027-01-02 15:55:10 UTC, 10:55 here. 31 rooms emptied (1523 strokes). The (b) figures are on the last page.

**Then do step 12 at once.** About 15 minutes after the run ends, take reading 4. Expect, as the difference from reading 3: rows written about 8,400, rows read under about 10,300, requests about 8,600 or less, time in memory about 605 GB-s or less. The 25% lines are the same as in step 7.

**If the run ends red:** the table of step 5 applies, with these differences: the build before this one is now the first deploy's, which does save boards, and the looking is step 12. In the five-rooms part, `the full rooms were not drawn before the upload (<reason>)` means the drawing failed, not the deploy. Tell Claude; don't run it again.

## Step 12. Look at A and B

**Who:** you. **When:** as soon as "Deploy" is green in step 11. **Before reloading either tab.**

**Expect, in both, before reloading:** `Tandem has been updated. Reload the page to keep working.`, the board still there, no controls. It may show `Reconnecting…` first; give it up to 2 minutes. (**Corrected 2027-01-02:** it can take longer, as in step 6.)

**Do:** take a screenshot of both. Then reload A and B. If a browser asks whether to leave or reload the page, confirm: it asks when a stroke had not been sent.

**Corrected 2027-01-02:** that is too narrow. After a deploy, the browser asks if the board still shows a stroke of your own, not erased completely, that the tab can't be sure the server got in full. The server confirms only the start of a stroke, and the tab learns that the rest arrived only when a later stroke of yours is answered. So the last stroke you drew normally counts, and you will usually be asked even though everything was saved. This is by design, and nothing is lost by it.

**Expect, in both, after reloading:** `Connected`, and the board **as it was before the deploy**: the screenshot of step 10, plus whatever you finished drawing while it still said `Connected`.

**What may be missing, and that is right:** the stroke you were drawing at that moment, and anything drawn after the text stopped being `Connected`.

**Write down:** A showed the message: yes; B: yes ("point 2 happened as expected"); after reloading, A same board: yes; B same board: yes ("both boards came back the same after reloading"); what was missing: nothing reported; the browser asked before reloading: both A and B

**If it differs:** anything else missing: don't draw on that board again, take screenshots, tell Claude. Keep the link.

## Step 13. Chrome, Edge and Firefox

**Who:** you. Same list in each, on the live site, on a new board:

| Check | Chrome | Edge | Firefox |
|---|---|---|---|
| Browser version (Help → About) | not recorded | not recorded | not recorded |
| https://tandem.ryokwr.workers.dev opens and shows `Connected` | passed | passed | passed |
| Draw with two colors and the three widths | passed | passed | passed |
| Eraser: cuts a piece out of a stroke; try the three sizes | passed | passed | passed |
| Stroke eraser: removes a whole stroke | passed | passed | passed |
| The same link in another browser shows the same, and each sees the other's pointer as a colored dot | passed | passed | passed |
| Reload: the same board comes back | passed | passed | passed |
| Close every tab of that board, open the link again 2 minutes later: the same board | passed | passed | passed |
| No message about saving at any time | passed | passed | passed |

**Result (2027-01-02):** "step 13 passed in all three browsers". The user answered for the whole list at once, not line by line.

**If it differs:** browser, which row, screenshot; tell Claude.

---

## Step 14. Compare the figures

**Who:** Claude. Give it the last page and the three summaries. It compares them with the plan: each run up to 25% of each daily limit, NFR-1 (a) and (b) up to 10 seconds, and the worst case's join time against the 10 seconds and the server's 15-second limit. If one is at risk or over, it stops and tells you.

The plan's figure for a full room saved again after a failure, at most 1,422 rows, stays an estimate: no run makes saving fail.

**Result (2027-01-02):** nothing is at risk or over. The largest run, the second deploy, used about 9% of the day's rows written, 0.2% of the rows read, 7.0% of the requests and 3.0% of the time in memory, each against 25%. NFR-1 (a) 2177 ms and (b) 2366 ms, and the worst case 3299 ms, against 10 seconds. More rows were read than estimated, which doesn't matter at 0.2%. Full comparison: T14 in `tasks.md`.

## Step 15. Documents

**Who:** Claude. `MEMORY.md`, `AGENTS.md` and T14's Done line in `tasks.md`, with the results above, what was missed included. Then it runs the common check and stops. **Done 2027-01-02**, this sheet included.

## Step 16. Commit and push the documents

**Who:** you. **[yes]** for the commit, **[yes]** for the push.

**Do:** read the changes (`git diff`), then commit and push on `spec/006-saved-boards`. This sheet, filled in, can go in the same commit: check first that it contains nothing you don't want in the repository, board links included.

**Expect:** CI green on that commit. **No new deploy.**

**Write down:** commit ____________ CI green ____

Validation (`/spec-verify 006`) and the merge to `main` come afterwards, each with its own yes.

---

# Last page: the figures for steps 14 and 15

**Runs**

| | Link | Commit shown | Version | Current Version ID | PASS / SKIP / FAIL |
|---|---|---|---|---|---|
| First deploy (5) | https://github.com/RyokCR/Tandem/actions/runs/53231624200 | not recorded | `53231624200-1` | `2416a53f-75ab-4ed0-a913-b9f0e2a6dd1e` | 47 / 1 / 0 |
| measure (8) | not recorded | not recorded | `53231624200-1` | — | 14 results PASS |
| Second deploy (11) | https://github.com/RyokCR/Tandem/actions/runs/53318572751 | not recorded | `53318572751-1` | `c9903cad-bf64-4a1f-a881-7d7236adc6bf` | 48 / 0 / 0 |

CI of step 3: commit `d25a8ba`, green per the user

**Cloudflare, "Last 24 hours"** (corrected 2027-01-02: not added up since 19:00). Time as shown on this computer. ~ marks a value read off a chart; "Requests" counts connections, and the messages column was added for that reason:

| Reading | Date and time | Rows written | Rows read | Written + read, exact | Requests | Messages | GB-s | Stored |
|---|---|---|---|---|---|---|---|---|
| 0, before the first deploy | January 1, time not recorded | 0 | 0 | 0 | 47 | not recorded | 53.5 | 3.35 MB |
| 1, after the first deploy (7) | January 1, about 13 minutes after it | ~3,280 | ~3,650 | 6,931 | 287 | not recorded | 158.1 | 3.37 MB |
| 2, after "measure" (8) | time not recorded | ~7k | ~11k | 17,814 | 426 | 112k | 369.8 | 3.37 MB |
| 3, before the second deploy | January 2, time not recorded | ~7k | ~11k | 17,866 | 429 | 113k | 425.6 | 3.69 MB (line ends ~3.95) |
| 4, after the second deploy | January 2, time not recorded | ~16k | ~22k | 37,466 | 682 | 248k | 815.6 | 4.63 MB (dashed end ~25) |

First deploy = 1 minus 0. "measure" = 2 minus 1. Second deploy = 4 minus 3. If 19:00 came in between, take a new "before" reading. Path in the dashboard: as in step 7; the namespace is `Room`, of the Worker `tandem`.

**Still open:** the stored size ended at about 25 MB in an hour that was not finished, probably the five full boards before they were emptied. To be read again; no conclusion yet.

**Step 8**

| Result | Figure | PASS? |
|---|---|---|
| `006 NFR-1 (a)`, the 5 joins | 2180, 2070, 2181, 2177, 2164 ms | |
| `006 NFR-1 (a)`, median | 2177 ms | PASS |
| All 5 `read from storage` | yes | |
| Worst case, `first tab` | 3299 ms | record only |
| Worst case, `read from storage` | yes | |
| Worst case, `raw join` | 3,046,405 bytes, 1,502 messages, ready 418 ms | record only |
| The other 12 time results | all PASS | PASS |
| `006 FR-17`, rooms emptied | 21 (1391 strokes) | PASS |

**Step 11**

| Result | Figure | PASS? |
|---|---|---|
| `006 NFR-1 (b)`, the 5 joins | 2366, 2097, 2320, 2564, 2538 ms | |
| `006 NFR-1 (b)`, median | 2366 ms | PASS |
| All 5 `read from storage` | yes | |
| `006 FR-3`, the board across the deploy | the same board: 3 strokes, 2 with parts erased | PASS |
| `006 FR-17`, in both blocks | 31 rooms (1523 strokes) and 5 rooms (2500 strokes) emptied | PASS |

**What you saw**

| Step | Result, or "missed" |
|---|---|
| 6, browser A after the first deploy | As expected, but the message took longer than 2 minutes; pressing not reported |
| 9, browsers A, B and C | "it worked" |
| 10, drawing as the deploy landed | Not done: nobody was drawing |
| 12, browsers A and B after the second deploy | The message, board kept, controls gone; the same board after reloading |
| 13, Chrome, Edge and Firefox | Passed in all three |

Anything that differed or went wrong: nothing failed. What differed: the updated message took longer than 2 minutes in step 6, and both browsers asked to confirm in step 12 although nothing was lost (see the corrections there).
