// Server checks against any base URL with Node's built-in WebSocket (plan D16):
// one PASS/FAIL line per FR, exit code 1 if any FAIL.
//   node tools/check-deployed.mjs http://localhost:8787
// Uses fresh random room IDs, so it never meets real participants.
// FR-25's 30 s are checked with a socket that stops answering pings, which also shows that the server's timer
// runs in memory (spec 006 D4); a real network drop is not staged. Not checked here: FR-16's "room the sender has
// not joined", which can't happen by design (a socket only reaches the room it joined, plan "Removal timing").
// Spec 002 (002 plan D12): the server's stroke FRs in a second fresh room, printed `002 FR-x`.
// FR-17 (showing received points) is the client's: measured by measure.mjs (002 NFR-1).
// Spec 003 (003 plan D10): the server's erase FRs in fresh rooms, printed `003 FR-x`.
// Spec 004 (004 plan D11): keyed joins `?tab=&conn=&seen=` in fresh rooms, printed `004 FR-x`.
// Spec 005 (005 plan D11): every join states the server's version as v: `--version <v>` (the deploy
// workflow; the first line then waits up to 60 s for the server to state it, the rollout), else
// learned from the server's answer to a join stating another (local runs). Every erase carries
// parts, "" for a whole stroke (005 FR-22). Then `005 FR-x` lines: partial removals, the line
// length cap, versions, and the page (005 plan D8, D9, Algorithm: Deploy run):
//   node tools/check-deployed.mjs <base URL> [--version <v>] [--previous <answer>] [--profile <dir>]
//     --previous: what --previous-of printed before the upload: a version (FR-35 checked), none
//       (FR-35 skipped: spec 004's build had no version check) or unknown (<reason>) (FR-35 FAILs,
//       plan Q1 (a)). --profile: the Chrome profile --browser-before loaded the page in (FR-34).
//   node tools/check-deployed.mjs --previous-of <base URL>
//     The previous deploy, before the upload (D8): prints its version, none (HTTP 400: no version
//     check) or unknown (<reason>), and always exits 0 (Q1 (a): it never stops a deploy).
//   node tools/check-deployed.mjs --browser-before <profile dir> <base URL>
//     Loads a board link in Chrome with that profile before the upload (D9); a failed load is
//     recorded in the profile folder and reported by the checks after the upload. Always exits 0.
// Spec 006 (006 plan Tools): a room drawn on, partly erased, left by everyone and joined again shows the same board
// (`006 FR-1`); so does one drawn before the upload (`006 FR-3`); and at the end, whatever failed, every room this
// run made is emptied and joined again (`006 FR-17`; otherwise their boards would stay saved for 30 days).
//   node tools/check-deployed.mjs --draw-before <file> <base URL>
//     Draws that room on the previous deploy and records it in <file>. Nothing is drawn, and the check is skipped,
//     when that build saves nothing (its welcome has no wake). A failure is recorded and reported after the upload
//     (tasks 006, Open question 2). Always exits 0.
//   ... <base URL> --board-before <file>: checks it after the upload, and empties it.
import { randomBytes } from "node:crypto";
import { mkdir, readFile, rm, writeFile } from "node:fs/promises";
import { join as joinPath } from "node:path";
import { request as httpRequest } from "node:http";
import { request as httpsRequest } from "node:https";
import { isDeepStrictEqual } from "node:util";

const TIMEOUT_MS = 10_000; // per awaited message; generous for a public address
const QUIET_MS = 1500; // how long "nothing more arrives" is watched
const SHOWN = 5; // a timeout names this many of the last messages received, cut to SHOWN_CHARS each
const SHOWN_CHARS = 120;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const newRoomId = () => randomBytes(16).toString("base64url"); // 22 well-formed characters
const made = new Set(); // spec 006 FR-17: the ID of every room this run asks for
const sockets = new Set(); // what connect() gave and is not closed yet

// Spec 005: the version every join states (main sets it before the first check).
let VERSION = null;
const withV = (url, v = VERSION) => `${url}${url.includes("?") ? "&" : "?"}v=${v}`;
// Spec 005 FR-22: whole removals, "" for each identity.
const erase = (...strokes) => ({ type: "erase", strokes, parts: strokes.map(() => "") });

// A socket that records every message except `ping`, which it answers with `pong`.
// The join states VERSION (spec 005), or `v` when given. silent: its pings are only counted.
async function connect(url, v = VERSION, silent = false) {
  const ws = new WebSocket(withV(url, v));
  ws.binaryType = "arraybuffer";
  const c = { ws, got: [], closed: false, count: 0, last: [], pings: 0 }; // count, last: not emptied with `got`
  sockets.add(c);
  ws.onmessage = (e) => {
    let m;
    try {
      m = JSON.parse(e.data);
    } catch {
      m = { unparsable: String(e.data) };
    }
    if (m.type === "ping") {
      c.pings++;
      if (!silent) ws.send('{"type":"pong"}');
    } else {
      c.got.push(m);
      c.count++;
      c.last = [...c.last, e.data].slice(-SHOWN);
    }
  };
  ws.onclose = () => {
    c.closed = true;
    sockets.delete(c);
  };
  c.until = async (done, what, ms = TIMEOUT_MS) => {
    for (const end = Date.now() + ms; !done(); await sleep(10))
      if (Date.now() > end) throw new Error(`timed out waiting for ${what}; this connection (${c.closed ? "closed" : "open"}) received ${c.count} messages, the last ${c.last.length}: ${c.last.map((m) => String(m).slice(0, SHOWN_CHARS)).join(" ")}`);
  };
  c.send = (m) => ws.send(typeof m === "string" ? m : JSON.stringify(m));
  await new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.close();
      reject(new Error(`timed out connecting to ${url}`));
    }, TIMEOUT_MS);
    ws.onopen = () => resolve(clearTimeout(timer));
    ws.onerror = () => reject(new Error(`cannot connect to ${url}`, clearTimeout(timer)));
  });
  return c;
}

// Joins and takes the welcome off `got`.
async function join(url) {
  const c = await connect(url);
  await c.until(() => c.got.length > 0, "welcome");
  const welcome = c.got.shift();
  if (welcome.type !== "welcome") throw new Error(`expected welcome, got ${JSON.stringify(welcome)}`);
  c.color = welcome.color;
  c.life = welcome.life; // spec 004: keyed joins only
  c.version = welcome.version; // spec 005 FR-36
  c.wake = welcome.wake; // spec 006 FR-31: new each time the room's board is read from storage; keyed joins only
  return c;
}

// Closes these, and waits until the room has seen it: spec 006, if they were all it had, the next join reads its storage.
async function leave(...ps) {
  for (const p of ps) p.ws.close(1000);
  await Promise.all(ps.map((p) => p.until(() => p.closed, "close")));
  await sleep(QUIET_MS);
}

// Spec 006: a new tab joins, gets the room's board, as sent between welcome and ready, and leaves.
async function boardOf(url) {
  const c = await join(`${url}?tab=${newRoomId()}&conn=0&seen=0`);
  const ready = () => c.got.findIndex((m) => m.type === "ready");
  await c.until(() => ready() >= 0, "ready");
  const board = c.got.slice(0, ready());
  await leave(c);
  return { board, color: c.color, life: c.life, wake: c.wake };
}

let failed = false;
// A check that can't run, with its reason; never a failure (005 FR-35 for none, D8).
const skip = (fr, why) => console.log(`SKIP ${fr}: ${why}`);
async function check(fr, fn) {
  try {
    const detail = await fn();
    console.log(`PASS ${fr}: ${detail}`);
  } catch (e) {
    failed = true;
    console.log(`FAIL ${fr}: ${e.message}`);
  }
}
const assert = (ok, msg) => {
  if (!ok) throw new Error(msg);
};
const show = (v) => JSON.stringify(v);

// Spec 005 D11: the server's version, from its first answer to a join in a fresh room stating a
// version no deploy has (run ids are digits): outdated names the server's, and a welcome would too.
async function learnVersion(roomUrl) {
  const c = await connect(roomUrl(newRoomId()), "check-deployed-probe");
  await c.until(() => c.got.length > 0, "outdated");
  c.ws.close(1000);
  const [m] = c.got;
  if ((m.type !== "outdated" && m.type !== "welcome") || typeof m.version !== "string") throw new Error(`the version probe got ${JSON.stringify(m)}`);
  return m.version;
}

const wsRoomUrl = (base) => {
  const ws = new URL(base);
  ws.protocol = ws.protocol === "https:" ? "wss:" : "ws:";
  return (id) => {
    if (id) made.add(id);
    return new URL(`/ws/${id}`, ws).href;
  };
};

const ROLLOUT_MS = 60_000; // 005 plan Algorithm: Deploy run
const ROLLOUT_IN_A_ROW = 3;

async function main(base, options) {
  const roomUrl = wsRoomUrl(base);
  try {
    await checks(base, roomUrl, options);
  } finally {
    await emptyRooms(roomUrl);
  }
}

async function checks(base, roomUrl, { version, previous, profile, "board-before": boardBefore }) {
  VERSION = version ?? (await learnVersion(roomUrl));
  console.log(`version ${VERSION}${version ? "" : " (learned from the server)"}`);

  // Spec 005: the server admits a join stating VERSION and states it in the welcome (FR-36). With
  // --version, a deploy may still be rolling out: waits up to 60 s for 3 such welcomes in a row.
  await check("005 rollout", async () => {
    const t0 = performance.now();
    let row = 0, last = "nothing";
    for (;;) {
      let m = null;
      try {
        const c = await connect(roomUrl(newRoomId()));
        await c.until(() => c.got.length > 0 || c.closed, "welcome or outdated");
        c.ws.close(1000);
        m = c.got[0];
        last = m ? show(m) : "a closed socket";
      } catch (e) {
        last = e.message; // e.g. a server without the version check refusing the join (HTTP 400)
      }
      row = m?.type === "welcome" && m.version === VERSION ? row + 1 : 0;
      if (row === ROLLOUT_IN_A_ROW) break;
      assert(version !== undefined || row > 0, `a join stating the learned version ${VERSION} got ${last}`);
      assert(performance.now() - t0 < ROLLOUT_MS, `no ${ROLLOUT_IN_A_ROW} welcomes stating ${VERSION} in a row within ${ROLLOUT_MS / 1000} s; the last join got ${last}`);
      if (row === 0) await sleep(2000);
    }
    return `${ROLLOUT_IN_A_ROW} joins in a row stating ${VERSION} were admitted, each welcome stating it, ${((performance.now() - t0) / 1000).toFixed(1)} s after the first`;
  });

  await acrossDeploy(roomUrl, boardBefore);

  const id = newRoomId();
  const url = roomUrl(id);
  console.log(`check-deployed ${url}`);

  const ps = [];
  let freshAtStart = "first join failed";
  await check("FR-10", async () => {
    ps.push(await join(url));
    await sleep(QUIET_MS);
    freshAtStart = ps[0].color === 0 && ps[0].got.length === 0 ? "ok" : `first join got color ${ps[0].color} and ${show(ps[0].got)}`;
    for (let i = 1; i < 10; i++) ps.push(await join(url));
    const colors = ps.map((p) => p.color);
    assert(new Set(colors).size === 10 && colors.every((c) => Number.isInteger(c) && c >= 0 && c <= 9), `colors ${show(colors)}`);
    return `10 participants got distinct colors ${show(colors)}`;
  });

  await check("FR-4", async () => {
    const eleventh = await connect(url);
    await eleventh.until(() => eleventh.closed, "the 11th socket to be closed");
    assert(isDeepStrictEqual(eleventh.got, [{ type: "full" }]), `11th got ${show(eleventh.got)}`);
    return `11th join got exactly ${show(eleventh.got)} and was closed`;
  });

  const drain = () => ps.forEach((p) => (p.got.length = 0));
  const [a, b, c, d] = ps;
  const fromA = []; // every cursor/hide from `a` seen by the others, for FR-24
  const others = (p) => ps.filter((q) => q !== p && q.ws.readyState === WebSocket.OPEN);

  await check("FR-8", async () => {
    drain();
    const sent = [{ x: 10, y: 20 }, { x: 0.5, y: 100000 }];
    for (const s of sent) a.send({ type: "cursor", ...s });
    const want = sent.map((s) => ({ type: "cursor", color: a.color, ...s }));
    for (const p of others(a)) await p.until(() => p.got.length >= 2, "forwarded cursors");
    await sleep(QUIET_MS);
    for (const p of others(a)) {
      assert(isDeepStrictEqual(p.got, want), `color ${p.color} got ${show(p.got)}`);
      fromA.push(...p.got);
    }
    assert(a.got.length === 0, `sender got ${show(a.got)}`);
    return `2 positions reached the other 9 as ${show(want)}, none echoed to the sender`;
  });

  await check("FR-16", async () => {
    drain();
    const bad = [
      "not json",
      "[]",
      '{"type":"leave"}',
      '{"type":"welcome","color":0}',
      '{"type":"cursor","x":1}',
      '{"type":"cursor","x":"1","y":2}',
      '{"type":"cursor","x":1e999,"y":0}',
      '{"type":"cursor","x":-0.0001,"y":0}',
      '{"type":"cursor","x":0,"y":100000.0001}',
      '{"type":"cursor","x":1,"y":2,"color":5}',
      '{"type":"hide","color":5}',
      '{"type":"cursor","x":1,"y":2}' + " ".repeat(1000), // valid JSON, 1029 bytes
    ];
    for (const m of bad) b.send(m);
    b.ws.send(new Uint8Array([123, 125]));
    b.send({ type: "cursor", x: 7, y: 8 });
    const want = [{ type: "cursor", color: b.color, x: 7, y: 8 }];
    // Every receiver, not just c: a late copy would land in the next check's inbox.
    for (const p of others(b)) await p.until(() => p.got.length >= 1, "the valid cursor after the invalid ones");
    await sleep(QUIET_MS);
    for (const p of others(b)) assert(isDeepStrictEqual(p.got, want), `color ${p.color} got ${show(p.got)}`);
    assert(b.got.length === 0, `sender got ${show(b.got)}`);
    assert(!b.closed && b.ws.readyState === WebSocket.OPEN, "sender's connection was closed");
    return `${bad.length + 1} invalid messages (incl. binary, 1029 bytes) not forwarded, nothing sent back, sender open, its next valid cursor forwarded`;
  });

  await check("FR-17", async () => {
    drain();
    for (let i = 1; i <= 31; i++) c.send({ type: "cursor", x: i, y: 0 });
    await d.until(() => d.got.length >= 30, "30 forwarded updates");
    await sleep(1100); // also lets the window slide
    const burst = d.got.map((m) => m.x);
    c.send({ type: "cursor", x: 999, y: 0 });
    // Every receiver, not just d: a late copy would land in FR-14's inbox (deploy run 2026-11-29).
    for (const p of others(c)) await p.until(() => p.got.at(-1)?.x === 999, "the update after the window");
    const want = Array.from({ length: 30 }, (_, i) => i + 1);
    assert(isDeepStrictEqual(burst, want), `burst of 31 forwarded ${show(burst)}`);
    assert(d.got.at(-1).x === 999, `after 1.1 s got ${show(d.got.at(-1))}`);
    assert(!c.closed, "sender's connection was closed");
    return "burst of 31: first 30 forwarded, 31st discarded; forwarded again 1.1 s later; sender open";
  });

  const leaver = ps[3];
  let closedAt = 0;
  await check("FR-14", async () => {
    drain();
    closedAt = performance.now();
    leaver.ws.close(1000);
    const rest = others(leaver);
    await Promise.all(rest.map((p) => p.until(() => p.got.length >= 1, "hide")));
    const ms = performance.now() - closedAt;
    for (const p of rest) assert(isDeepStrictEqual(p.got, [{ type: "hide", color: leaver.color }]), `color ${p.color} got ${show(p.got)}`);
    assert(ms <= 2000, `hide took ${ms.toFixed(0)} ms`);
    return `clean leave of color ${leaver.color}: hide reached the other ${rest.length} in ${ms.toFixed(0)} ms (<= 2000)`;
  });

  await check("FR-25", async () => {
    const late = await join(url);
    const ms = performance.now() - closedAt;
    ps.push(late);
    assert(late.color === leaver.color, `new join got color ${late.color}, expected the freed ${leaver.color}`);
    assert(ms <= 2000, `new join admitted ${ms.toFixed(0)} ms after the leave`);
    return `full room: a new join was admitted (freed color ${late.color}) ${ms.toFixed(0)} ms after a clean leave (<= 2000); the 30 s of a dropped one: "FR-25 silent tab"`;
  });

  await check("FR-24", async () => {
    drain();
    a.send({ type: "cursor", x: 1, y: 1 });
    a.send({ type: "hide" });
    for (const p of others(a)) await p.until(() => p.got.length >= 2, "forwarded cursor and hide");
    for (const p of others(a)) fromA.push(...p.got);
    const colors = [...new Set(fromA.map((m) => m.color))];
    assert(isDeepStrictEqual(colors, [a.color]), `updates from color ${a.color} carried colors ${show(colors)}`);
    return `${fromA.length} forwarded updates from one participant, before and after others left and joined, all color ${a.color}`;
  });

  await check("FR-22", async () => {
    assert(freshAtStart === "ok", `new room: ${freshAtStart}`);
    for (const p of ps) p.ws.close(1000);
    await Promise.all(ps.map((p) => p.until(() => p.closed, "close")));
    await sleep(QUIET_MS); // let the room process the closes
    const again = await join(url);
    await sleep(QUIET_MS);
    again.ws.close(1000);
    assert(again.color === 0 && again.got.length === 0, `rejoin got color ${again.color} and ${show(again.got)}`);
    return "a never-used ID started an empty room (color 0, nothing else received); after everyone left, a rejoin got the same";
  });

  // Spec 006 D4, F10: the server's timer runs in memory while sockets are open, and nothing in storage wakes the room.
  await check("FR-25 silent tab", async () => {
    const url = roomUrl(newRoomId());
    const b = await join(url);
    const s = await connect(url, VERSION, true);
    await s.until(() => s.got.length > 0, "welcome");
    const t0 = performance.now();
    await b.until(() => b.got.length > 0, "the silent tab's hide", 40_000);
    const ms = performance.now() - t0;
    await s.until(() => s.closed, "the silent socket to be closed");
    assert(isDeepStrictEqual(b.got, [{ type: "hide", color: s.got[0].color }]), `the other got ${show(b.got)}`);
    assert(s.pings > 0, "the silent socket was removed without a ping");
    assert(ms <= 30_000, `it was removed ${ms.toFixed(0)} ms after its welcome`);
    assert(!b.closed && b.ws.readyState === WebSocket.OPEN, "the tab that answers its pings was closed");
    b.ws.close(1000);
    return `a socket that answered none of its ${s.pings} pings was closed and its hide reached the other ${(ms / 1000).toFixed(1)} s after its welcome (<= 30), while the one that answers stayed`;
  });

  await strokes(roomUrl(newRoomId()));
  await erases(roomUrl);
  await reconnects(roomUrl);
  await partial(roomUrl);
  await check("006 FR-1", async () => {
    const { board } = await drawSaved(roomUrl(newRoomId()));
    return `a room drawn on and partly erased, left by everyone and joined again showed the same board in the same room life, read back from storage: ${summary(board)}`;
  });
  await versions(roomUrl, previous);
  await page(base, profile);
}

const start = (color, width, x, y) => ({ type: "start", color, width, points: [x, y] });
const points = (...ps) => ({ type: "points", points: ps });

// Spec 002. Each check waits for every intended receiver and starts with empty inboxes
// (spec 001 T10a: a late copy must never land in the next check's inbox).
async function strokes(url) {
  console.log(`check-deployed 002 ${url}`);
  const ps = [];
  const drain = () => ps.forEach((p) => (p.got.length = 0));
  // Each socket gets exactly `want` (waited for, then QUIET_MS of nothing more).
  const expectGot = async (pairs) => {
    for (const [p, want] of pairs) await p.until(() => p.got.length >= want.length, `${want.length} messages at color ${p.color}`);
    await sleep(QUIET_MS);
    for (const [p, want] of pairs) assert(isDeepStrictEqual(p.got, want), `color ${p.color} got ${show(p.got)}`);
  };
  let a, b, c, d;

  await check("002 FR-15", async () => {
    a = await join(url);
    b = await join(url);
    ps.push(a, b);
    a.send(start(3, 8, 10.5, 20));
    a.send(points(11, 21, 12.5, 22));
    a.send(points(13, 23));
    await expectGot([
      [a, [{ type: "accepted", stroke: 0 }]],
      [b, [{ type: "start", stroke: 0, color: 3, width: 8, points: [10.5, 20] }, { type: "points", stroke: 0, points: [11, 21, 12.5, 22] }, { type: "points", stroke: 0, points: [13, 23] }]],
    ]);
    return "a start (color 3, width 8) and 2 points messages reached the other in order as stroke 0; the drawer got only accepted(0)";
  });

  await check("002 FR-16", async () => {
    drain();
    a.send({ type: "end" });
    await expectGot([[a, []], [b, [{ type: "end", stroke: 0 }]]]);
    return "the end reached the other as end(0), nothing echoed";
  });

  await check("002 FR-18", async () => {
    drain();
    b.send(start(5, 2, 100, 100));
    await b.until(() => b.got.length >= 1, "accepted");
    a.send(start(1, 4, 200, 200));
    await expectGot([
      [b, [{ type: "accepted", stroke: 1 }, { type: "start", stroke: 2, color: 1, width: 4, points: [200, 200] }]],
      [a, [{ type: "start", stroke: 1, color: 5, width: 2, points: [100, 100] }, { type: "accepted", stroke: 2 }]],
    ]);
    return "two drawers' starts numbered 1 and 2 in acceptance order, the same numbers on both sides";
  });

  await check("002 FR-19", async () => {
    drain();
    b.send(points(101, 101));
    await a.until(() => a.got.length >= 1, "b's points");
    c = await join(url);
    ps.push(c);
    a.send(points(201, 201));
    await expectGot([
      [
        c,
        [
          { type: "start", stroke: 0, color: 3, width: 8, points: [10.5, 20, 11, 21, 12.5, 22, 13, 23] },
          { type: "end", stroke: 0 },
          { type: "start", stroke: 1, color: 5, width: 2, points: [100, 100, 101, 101] },
          { type: "start", stroke: 2, color: 1, width: 4, points: [200, 200] },
          { type: "points", stroke: 2, points: [201, 201] },
        ],
      ],
      [a, [{ type: "points", stroke: 1, points: [101, 101] }]],
      [b, [{ type: "points", stroke: 2, points: [201, 201] }]],
    ]);
    return "a joiner got the finished stroke with every point plus end, the two in progress as drawn so far, then the next points";
  });

  await check("002 FR-20", async () => {
    drain();
    b.ws.close(1000); // mid-stroke (stroke 1)
    ps.splice(ps.indexOf(b), 1);
    const left = [{ type: "end", stroke: 1 }, { type: "hide", color: b.color }];
    await expectGot([[a, left], [c, left]]);
    d = await join(url);
    ps.push(d);
    await expectGot([
      [
        d,
        [
          { type: "start", stroke: 0, color: 3, width: 8, points: [10.5, 20, 11, 21, 12.5, 22, 13, 23] },
          { type: "end", stroke: 0 },
          { type: "start", stroke: 1, color: 5, width: 2, points: [100, 100, 101, 101] },
          { type: "end", stroke: 1 },
          { type: "start", stroke: 2, color: 1, width: 4, points: [200, 200, 201, 201] },
        ],
      ],
      [a, left],
      [c, left],
    ]);
    return "a drawer's clean leave mid-stroke sent end(1) then hide to the others; a new joiner got stroke 1 finished at its last accepted point";
  });

  await check("002 FR-25", async () => {
    drain();
    const fromC = [
      "not json",
      '{"type":"start","color":10,"width":4,"points":[1,1]}',
      '{"type":"start","color":1.5,"width":4,"points":[1,1]}',
      '{"type":"start","color":1,"width":3,"points":[1,1]}',
      '{"type":"start","color":1,"width":"4","points":[1,1]}',
      '{"type":"start","color":1,"width":4,"points":[1,1,2,2]}',
      '{"type":"start","color":1,"width":4,"points":[100000.0001,1]}',
      '{"type":"start","color":1,"width":4,"points":[1,1],"stroke":0}',
      '{"type":"start","color":1,"width":4,"points":[1,1]}' + " ".repeat(1000), // valid JSON, 1052 bytes
      '{"type":"points","points":[1,1]}', // not drawing
      '{"type":"points","stroke":2,"points":[1,1]}', // someone else's stroke
      '{"type":"end"}', // not drawing
    ];
    const fromA = [
      '{"type":"start","color":1,"width":4,"points":[1,1]}', // already drawing stroke 2
      '{"type":"points","points":[-0.0001,5]}',
      '{"type":"points","points":[1]}',
      '{"type":"points","points":[]}',
      '{"type":"points","points":"1,1"}',
      '{"type":"points","points":[1,1],"color":2}',
    ];
    for (const m of fromC) c.send(m);
    for (const m of fromA) a.send(m);
    a.send(points(202, 202));
    const a202 = { type: "points", stroke: 2, points: [202, 202] };
    await expectGot([[a, []], [c, [a202]], [d, [a202]]]);
    // 500 points accepted, the 501st discarded (a stroke of 1 + 240 + 240 + 19 points).
    drain();
    const many = (n) => points(...Array(2 * n).fill(1));
    c.send(start(9, 8, 300, 300));
    for (const n of [240, 240, 19]) c.send(many(n));
    c.send(points(2, 2));
    c.send({ type: "end" });
    const want = [
      { type: "start", stroke: 3, color: 9, width: 8, points: [300, 300] },
      ...[240, 240, 19].map((n) => ({ type: "points", stroke: 3, points: Array(2 * n).fill(1) })),
      { type: "end", stroke: 3 },
    ];
    await expectGot([[c, [{ type: "accepted", stroke: 3 }]], [a, want], [d, want]]);
    for (const p of [a, c]) assert(!p.closed && p.ws.readyState === WebSocket.OPEN, `color ${p.color}'s connection was closed`);
    return `${fromC.length + fromA.length + 1} invalid stroke messages (malformed, 1052 bytes, out of range, bad color or width, not the sender's stroke, the 501st point) not forwarded, nothing sent back, senders open; their valid messages forwarded`;
  });

  await check("002 FR-27", async () => {
    drain();
    d.send(start(0, 2, 400, 400));
    for (let i = 1; i <= 30; i++) d.send(points(400 + i, 400));
    const sentAt = performance.now();
    const want = [
      { type: "start", stroke: 4, color: 0, width: 2, points: [400, 400] },
      ...Array.from({ length: 29 }, (_, i) => ({ type: "points", stroke: 4, points: [401 + i, 400] })),
      { type: "end", stroke: 4 },
      { type: "hide", color: d.color },
    ];
    await Promise.all([a, c].map((p) => p.until(() => p.got.length >= want.length, "29 points, end and hide")));
    const ms = performance.now() - sentAt;
    await d.until(() => d.closed, "the sender's connection to be closed");
    ps.splice(ps.indexOf(d), 1);
    await expectGot([[a, want], [c, want]]);
    assert(isDeepStrictEqual(d.got, [{ type: "accepted", stroke: 4 }]), `sender got ${show(d.got)}`);
    assert(ms <= 2000, `hide took ${ms.toFixed(0)} ms`);
    return `31 stroke messages in a burst: the sender's connection was closed; the others got the start, 29 points, end(4) and hide within ${ms.toFixed(0)} ms (<= 2000)`;
  });

  await check("002 FR-26", async () => {
    drain();
    a.send({ type: "end" }); // stroke 2
    await c.until(() => c.got.length >= 1, "end(2)");
    // Strokes 5..499 as start + end from 8 more sockets, one message every 50 ms each (under FR-27's 30 a second).
    const fillers = [];
    for (let k = 0; k < 8; k++) fillers.push(await join(url));
    ps.push(...fillers);
    await Promise.all(
      fillers.map(async (f, k) => {
        f.mine = 0;
        for (let i = 5 + k; i < 500; i += 8, f.mine++) {
          f.send(start(k, 2, 10, 10 + k));
          await sleep(50);
          f.send({ type: "end" });
          await sleep(50);
        }
      }),
    );
    for (const f of fillers) {
      await f.until(() => f.got.filter((m) => m.type === "accepted").length === f.mine || f.closed, "the fillers' accepted");
      assert(!f.closed && !f.got.some((m) => m.type === "refused"), `filler color ${f.color} closed or refused`);
    }
    const numbers = fillers.flatMap((f) => f.got.filter((m) => m.type === "accepted").map((m) => m.stroke));
    assert(Math.max(...numbers) === 499 && new Set(numbers).size === 495, `fillers' strokes ${numbers.length}, max ${Math.max(...numbers)}`);
    await sleep(QUIET_MS); // the fillers' last forwarded messages arrive everywhere
    drain();
    a.send(start(2, 4, 50, 50));
    await expectGot(ps.map((p) => [p, p === a ? [{ type: "refused" }] : []]));
    assert(!a.closed && a.ws.readyState === WebSocket.OPEN, "sender's connection was closed");
    return `room filled to 500 strokes; a start got exactly refused, nothing reached the other ${ps.length - 1}, sender open`;
  });

  // As spec 006 FR-1 and FR-2 replace it: what was drawn stays when everyone leaves.
  await check("002 FR-21", async () => {
    await leave(ps.pop()); // the room is full
    const before = await boardOf(url);
    await leave(...ps);
    const again = await boardOf(url);
    const strokes = Array.from({ length: 500 }, (_, i) => i);
    for (const type of ["start", "end"]) {
      const got = again.board.filter((m) => m.type === type).map((m) => m.stroke);
      assert(isDeepStrictEqual(got, strokes), `the rejoin got ${got.length} ${type} messages, not strokes 0 to 499 in order`);
    }
    assert(isDeepStrictEqual(again.board, before.board), "the rejoin's board is not the one from before everyone left");
    assert(again.color === 0 && again.wake !== before.wake, `rejoin got color ${again.color}, wake ${again.wake} (${before.wake} before everyone left)`);
    return "after everyone left the 500-stroke room, a rejoin got its 500 strokes, the same and in the same order, read back from storage (color 0)";
  });
}

// Spec 003 (003 plan D10). Fresh rooms; each check waits for every intended
// receiver and starts with empty inboxes (as the spec 001 and 002 checks do).
async function erases(roomUrl) {
  const room = () => roomUrl(newRoomId());
  const drain = (ps) => ps.forEach((p) => (p.got.length = 0));
  const others = (p, ps) => ps.filter((q) => q !== p && q.ws.readyState === WebSocket.OPEN);
  const expectGot = async (pairs) => {
    for (const [p, want] of pairs) await p.until(() => p.got.length >= want.length, `${want.length} messages at color ${p.color}`);
    await sleep(QUIET_MS);
    for (const [p, want] of pairs) assert(isDeepStrictEqual(p.got, want), `color ${p.color} got ${show(p.got)}`);
  };
  const closeAll = async (ps) => {
    for (const p of ps) p.ws.close(1000);
    await Promise.all(ps.map((p) => p.until(() => p.closed, "close")));
  };

  await check("003 FR-14", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    a.send(start(3, 4, 100, 100));
    a.send({ type: "end" });
    await expectGot([
      [a, [{ type: "accepted", stroke: 0 }]],
      [b, [{ type: "start", stroke: 0, color: 3, width: 4, points: [100, 100] }, { type: "end", stroke: 0 }]],
    ]);
    drain([a, b]);
    b.send(erase(0));
    await expectGot([[a, [erase(0)]], [b, []]]);
    const c = await join(url);
    await expectGot([[c, []]]);
    await closeAll([a, b, c]);
    return "an erase of a finished stroke reached the other tab as erase [0], nothing went back to the eraser, and a new joiner did not get the stroke";
  });

  await check("003 FR-15", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    a.send(start(5, 2, 110, 110));
    a.send({ type: "end" });
    await b.until(() => b.got.length >= 2, "start and end");
    await a.until(() => a.got.length >= 1, "accepted");
    drain([a, b]);
    b.send(erase(0));
    await a.until(() => a.got.length >= 1, "erase");
    const c = await join(url);
    await sleep(QUIET_MS);
    assert(isDeepStrictEqual(c.got, []), `a new joiner got ${show(c.got)}`);
    const d = await join(url); // the "reload" is a fresh join
    await sleep(QUIET_MS);
    assert(isDeepStrictEqual(d.got, []), `a reloading joiner got ${show(d.got)}`);
    await closeAll([a, b, c, d]);
    return "after an erase, neither a new joiner nor a reloading one got the erased stroke back";
  });

  await check("003 FR-17", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    a.send(start(1, 4, 10, 10)); // stroke 0, finished
    a.send({ type: "end" });
    // Two sockets have no order between them: a's stroke must be 0 and finished before b starts (deploy run 2026-12-12).
    await a.until(() => a.got.some((m) => m.type === "accepted" && m.stroke === 0), "a's accepted");
    await b.until(() => b.got.some((m) => m.type === "end" && m.stroke === 0), "a's end");
    b.send(start(5, 2, 200, 200)); // stroke 1, in progress
    await b.until(() => b.got.some((m) => m.type === "accepted" && m.stroke === 1), "b's accepted");
    await a.until(() => a.got.some((m) => m.type === "start" && m.stroke === 1), "b's start");
    drain([a, b]);
    b.send(erase(0, 1, 500, 9007199254740991)); // present, in progress, never given
    await expectGot([[a, [erase(0)]], [b, []]]);
    assert(!b.closed && b.ws.readyState === WebSocket.OPEN, "the eraser's connection was closed");
    const c = await join(url);
    await expectGot([[c, [{ type: "start", stroke: 1, color: 5, width: 2, points: [200, 200] }]]]);
    await closeAll([a, b, c]);
    return "an erase naming a present, an in-progress and two never-given strokes removed and forwarded only the present one, sent nothing back, kept the eraser open and left the in-progress stroke for a joiner";
  });

  await check("003 FR-20", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    const bad = [
      "not json",
      "[]",
      '{"type":"erase"}',
      '{"type":"erase","strokes":[],"parts":[]}',
      '{"type":"erase","strokes":[0]}', // spec 005 FR-22: no parts
      '{"type":"erase","strokes":[-1],"parts":[""]}',
      '{"type":"erase","strokes":[1.5],"parts":[""]}',
      '{"type":"erase","strokes":["1"],"parts":[""]}',
      '{"type":"erase","strokes":[9007199254740992],"parts":[""]}',
      '{"type":"erase","strokes":[null],"parts":[""]}',
      '{"type":"erase","strokes":[0],"parts":[""],"stroke":0}',
      '{"type":"erase","strokes":[0,1,2,3,4,5,6,7,8,9,10],"parts":["","","","","","","","","","",""]}',
      '{"type":"erase","strokes":0,"parts":[""]}',
      '{"type":"erase","strokes":[0],"parts":[""]}' + " ".repeat(1100), // valid JSON, over 1024 bytes
    ];
    for (const m of bad) a.send(m);
    a.ws.send(new Uint8Array([123, 125]));
    await sleep(QUIET_MS);
    assert(isDeepStrictEqual(b.got, []), `the other got ${show(b.got)}`);
    assert(isDeepStrictEqual(a.got, []), `the sender got ${show(a.got)}`);
    assert(!a.closed && a.ws.readyState === WebSocket.OPEN, "the sender's connection was closed");
    a.send(start(2, 2, 50, 50));
    a.send({ type: "end" });
    await expectGot([
      [a, [{ type: "accepted", stroke: 0 }]],
      [b, [{ type: "start", stroke: 0, color: 2, width: 2, points: [50, 50] }, { type: "end", stroke: 0 }]],
    ]);
    drain([a, b]);
    a.send(erase(0));
    await expectGot([[a, []], [b, [erase(0)]]]);
    await closeAll([a, b]);
    return `${bad.length + 1} invalid erase messages (malformed, empty, without parts, out of range, extra keys, 11 identities, over 1024 bytes, binary) were discarded with nothing sent back and the sender open; its next valid erase reached the other`;
  });

  await check("003 FR-21", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    a.send(start(4, 8, 300, 300));
    a.send({ type: "end" });
    await expectGot([
      [a, [{ type: "accepted", stroke: 0 }]],
      [b, [{ type: "start", stroke: 0, color: 4, width: 8, points: [300, 300] }, { type: "end", stroke: 0 }]],
    ]);
    drain([a, b]);
    await sleep(1100); // the rate window slides past the start and end
    for (let i = 0; i < 30; i++) a.send(erase(1000 + i)); // accepted, remove nothing
    await sleep(200);
    a.send(erase(0)); // the 31st within 1 s: rejected, not applied
    await a.until(() => a.closed, "the sender's connection to be closed");
    await sleep(QUIET_MS);
    const want = [{ type: "hide", color: a.color }];
    assert(isDeepStrictEqual(b.got, want), `the other got ${show(b.got)}, expected only ${show(want)} (no erase)`);
    const c = await join(url);
    await expectGot([[c, [{ type: "start", stroke: 0, color: 4, width: 8, points: [300, 300] }, { type: "end", stroke: 0 }]]]);
    await closeAll([b, c]);
    return "30 erase messages that removed nothing counted toward FR-27; the 31st (naming stroke 0) was rejected, not applied, the others kept the stroke and the sender's connection was closed";
  });

  await check("003 FR-29", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    a.send(start(1, 4, 10, 10));
    a.send({ type: "end" });
    await a.until(() => a.got.some((m) => m.type === "accepted" && m.stroke === 0), "accepted 0");
    await b.until(() => b.got.some((m) => m.type === "end" && m.stroke === 0), "end 0"); // else b's erase may meet it in progress
    drain([a, b]);
    b.send(erase(0));
    await a.until(() => a.got.length >= 1, "erase 0");
    drain([a, b]);
    a.send(start(1, 4, 20, 20));
    a.send({ type: "end" });
    await a.until(() => a.got.some((m) => m.type === "accepted"), "accepted of the next stroke");
    const next = a.got.find((m) => m.type === "accepted").stroke;
    assert(next === 1, `the next stroke got identity ${next}, expected 1 (0 was erased and must not be reused)`);
    await b.until(() => b.got.some((m) => m.type === "end" && m.stroke === 1), "end 1"); // the joiner below expects it finished
    drain([a, b]);
    b.send(erase(0)); // already erased: removes nothing, never another stroke
    await sleep(QUIET_MS);
    assert(isDeepStrictEqual(a.got, []), `the repeated erase was applied: ${show(a.got)}`);
    assert(!b.closed && b.ws.readyState === WebSocket.OPEN, "the eraser's connection was closed");
    const c = await join(url);
    await expectGot([[c, [{ type: "start", stroke: 1, color: 1, width: 4, points: [20, 20] }, { type: "end", stroke: 1 }]]]);
    await closeAll([a, b, c]);
    return "stroke 0 was erased; the next accepted stroke got the never-reused identity 1, and a repeated erase naming 0 removed nothing and left the eraser's connection open";
  });

  await check("003 FR-18", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    const fillers = [];
    for (let k = 0; k < 8; k++) fillers.push(await join(url));
    const ps = [a, b, ...fillers];
    await Promise.all(
      fillers.map(async (f, k) => {
        f.mine = 0;
        for (let i = k; i < 500; i += 8, f.mine++) {
          f.send(start(k, 2, 10, 10 + k));
          await sleep(50);
          f.send({ type: "end" });
          await sleep(50);
        }
      }),
    );
    for (const f of fillers) {
      await f.until(() => f.got.filter((m) => m.type === "accepted").length === f.mine || f.closed, "the fillers' accepted");
      assert(!f.closed && !f.got.some((m) => m.type === "refused"), `filler color ${f.color} closed or refused`);
    }
    await sleep(QUIET_MS); // the last forwarded messages arrive everywhere
    drain(ps);
    a.send(start(1, 4, 1, 1));
    await expectGot([[a, [{ type: "refused" }]], ...others(a, ps).map((p) => [p, []])]);
    drain(ps);
    b.send(erase(0));
    const gone = [erase(0)];
    await expectGot([...others(b, ps).map((p) => [p, gone]), [b, []]]);
    drain(ps);
    a.send(start(1, 4, 2, 2));
    const started = { type: "start", stroke: 500, color: 1, width: 4, points: [2, 2] };
    await expectGot([[a, [{ type: "accepted", stroke: 500 }]], ...others(a, ps).map((p) => [p, [started]])]);
    await closeAll(ps);
    return "a room filled to 500 one-point strokes refused a start; erasing one sent erase [0] to the others and freed a place, so the next start was accepted with the never-reused identity 500";
  });
}

// Spec 004 (004 plan D11). Fresh rooms and fresh tab keys; each check waits for every
// intended receiver and starts with empty inboxes (as the spec 001 to 003 checks do).
async function reconnects(roomUrl) {
  const keyed = (url, tab, conn, seen) => `${url}?tab=${tab}&conn=${conn}&seen=${seen}`;
  const drain = (ps) => ps.forEach((p) => (p.got.length = 0));
  const expectGot = async (pairs) => {
    for (const [p, want] of pairs) await p.until(() => p.got.length >= want.length, `${want.length} messages at color ${p.color}`);
    await sleep(QUIET_MS);
    for (const [p, want] of pairs) assert(isDeepStrictEqual(p.got, want), `color ${p.color} got ${show(p.got)}`);
  };
  const closeAll = async (ps) => {
    for (const p of ps) p.ws.close(1000);
    await Promise.all(ps.map((p) => p.until(() => p.closed, "close")));
  };
  const isLife = (v) => Number.isSafeInteger(v) && v >= 0;
  const open = (p) => !p.closed && p.ws.readyState === WebSocket.OPEN;
  // A join that must be answered `full` and closed (spec 001 FR-4).
  const full = async (url) => {
    const c = await connect(url);
    await c.until(() => c.closed, "the socket to be closed");
    assert(isDeepStrictEqual(c.got, [{ type: "full" }]), `got ${show(c.got)}`);
  };
  console.log(`check-deployed 004 ${roomUrl("")} (fresh rooms)`);

  await check("004 FR-22", async () => {
    const url = roomUrl(newRoomId());
    const tab = newRoomId();
    const a0 = await join(keyed(url, tab, 0, 0));
    const b = await join(url);
    await expectGot([[a0, [{ type: "ready" }]], [b, []]]);
    assert(isLife(a0.life), `a keyed welcome had life ${show(a0.life)}`);
    drain([a0, b]);
    a0.send(start(1, 4, 10, 10));
    a0.send(points(11, 11, 12, 12));
    await expectGot([
      [a0, [{ type: "accepted", stroke: 0 }]],
      [b, [{ type: "start", stroke: 0, color: 1, width: 4, points: [10, 10] }, { type: "points", stroke: 0, points: [11, 11, 12, 12] }]],
    ]);
    drain([a0, b]);
    const t0 = performance.now();
    const a1 = await join(keyed(url, tab, 1, 1));
    await b.until(() => b.got.length >= 2, "end and hide");
    const ms = performance.now() - t0;
    await expectGot([
      [a1, [{ type: "start", stroke: 0, color: 1, width: 4, points: [10, 10, 11, 11, 12, 12] }, { type: "end", stroke: 0 }, { type: "ready", stroke: 0, count: 3 }]],
      [b, [{ type: "end", stroke: 0 }, { type: "hide", color: a0.color }]],
    ]);
    assert(a0.closed, "the earlier connection was not closed");
    assert(ms <= 2000, `hide took ${ms.toFixed(0)} ms`);
    await closeAll([a1, b]);
    return `the tab's conn 1 removed its conn 0 before the board: the board had conn 0's stroke ended at its 3 applied points, ready named it {stroke 0, count 3}; the other got end(0) and hide within ${ms.toFixed(0)} ms (<= 2000); conn 0 closed`;
  });

  // One room for the next two checks: the tab's conn 0 and 9 others, then its conn 1 live.
  const url = roomUrl(newRoomId());
  const tab = newRoomId();
  let a1 = null;
  const ps = [];
  await check("004 FR-22", async () => {
    const a0 = await join(keyed(url, tab, 0, 0));
    for (let i = 0; i < 9; i++) ps.push(await join(url));
    await sleep(QUIET_MS);
    drain(ps);
    a1 = await join(keyed(url, tab, 1, 0));
    await expectGot([[a1, [{ type: "ready" }]], ...ps.map((p) => [p, [{ type: "hide", color: a0.color }]])]);
    assert(a0.closed, "the earlier connection was not closed");
    return "a room full only because of the tab's own conn 0 (with 9 others) admitted its conn 1, removing conn 0 (hide to the 9, conn 0 closed)";
  });

  await check("004 FR-4/FR-5", async () => {
    assert(a1 && open(a1), "no live conn 1 from the previous check");
    drain([a1, ...ps]);
    a1.send(start(2, 2, 20, 20)); // in progress: a removal of conn 1 would show as end + hide
    await a1.until(() => a1.got.length >= 1, "accepted");
    await Promise.all(ps.map((p) => p.until(() => p.got.length >= 1, "start")));
    drain([a1, ...ps]);
    await full(keyed(url, newRoomId(), 0, 0));
    await full(keyed(url, tab, 0, 0));
    await expectGot([[a1, []], ...ps.map((p) => [p, []])]);
    assert(open(a1), "the tab's live conn 1 was closed");
    await closeAll([a1, ...ps]);
    return "with the tab's live conn 1 and 9 others, a join with another key and the tab's late conn 0 each got exactly full and were closed; conn 1 stayed, nothing reached anyone";
  });

  await check("004 FR-22", async () => {
    const url = roomUrl(newRoomId());
    const tab = newRoomId();
    const b = await join(url);
    const a1 = await join(keyed(url, tab, 1, 0));
    a1.send(start(3, 2, 30, 30)); // in progress: a removal would show as end + hide
    await a1.until(() => a1.got.length >= 2, "ready and accepted");
    await b.until(() => b.got.length >= 1, "start");
    drain([a1, b]);
    const late = await join(keyed(url, tab, 0, 1));
    const other = await join(keyed(url, newRoomId(), 5, 0));
    const board = [{ type: "start", stroke: 0, color: 3, width: 2, points: [30, 30] }, { type: "ready" }];
    await expectGot([[a1, []], [b, []], [late, board], [other, board]]);
    assert(open(a1), "the tab's live conn 1 was closed");
    await closeAll([a1, b, late, other]);
    return "the tab's late conn 0 (after its live conn 1) and another key's conn 5 were admitted and removed nothing: conn 1 stayed open mid-stroke, nobody got end or hide";
  });

  await check("004 FR-13", async () => {
    const url = roomUrl(newRoomId());
    const tab = newRoomId();
    const a0 = await join(keyed(url, tab, 0, 0));
    for (let i = 0; i < 3; i++) {
      a0.send(start(i, 2, 40 + i, 40));
      a0.send({ type: "end" });
    }
    await expectGot([[a0, [{ type: "ready" }, ...[0, 1, 2].map((s) => ({ type: "accepted", stroke: s }))]]]);
    const board = [0, 1, 2].flatMap((s) => [{ type: "start", stroke: s, color: s, width: 2, points: [40 + s, 40] }, { type: "end", stroke: s }]);
    const a1 = await join(keyed(url, tab, 1, 1));
    await expectGot([[a1, [{ type: "accepted", stroke: 1 }, { type: "accepted", stroke: 2 }, ...board, { type: "ready" }]]]);
    const a2 = await join(keyed(url, tab, 2, 3));
    await expectGot([[a2, [...board, { type: "ready" }]]]);
    const a3 = await join(keyed(url, tab, 3, 0));
    await expectGot([[a3, [0, 1, 2].map((s) => ({ type: "accepted", stroke: s })).concat(board, [{ type: "ready" }])]]);
    await closeAll([a3]);
    return "after 3 accepted starts, readmissions with seen 1, 3 and 0 got the answers from the second, none, and all three, right after welcome and before the board";
  });

  await check("004 FR-17", async () => {
    const url = roomUrl(newRoomId());
    const tab = newRoomId();
    const a0 = await join(keyed(url, tab, 0, 0));
    const b = await join(keyed(url, newRoomId(), 0, 0));
    a0.send(start(4, 4, 50, 50));
    a0.send({ type: "end" });
    await a0.until(() => a0.got.some((m) => m.type === "accepted"), "accepted");
    const a1 = await join(keyed(url, tab, 1, 0));
    assert(isLife(a0.life) && a1.life === a0.life && b.life === a0.life, `lives ${show([a0.life, b.life, a1.life])} across a readmission`);
    assert(a1.wake === a0.wake, `wakes ${show([a0.wake, a1.wake])} across a readmission`);
    // As spec 006 FR-8 and FR-22 replace the rest: everyone leaving does not end the room life.
    await leave(a1, b);
    const a2 = await join(`${keyed(url, tab, 2, 0)}&wake=${a1.wake}`);
    await expectGot([[a2, [{ type: "start", stroke: 0, color: 4, width: 4, points: [50, 50] }, { type: "end", stroke: 0 }, { type: "ready", first: 0, saved: [0] }]]]);
    assert(a2.life === a0.life && a2.wake !== a1.wake, `life ${show(a2.life)} (${show(a0.life)} before), wake ${show(a2.wake)} (${show(a1.wake)} before)`);
    await closeAll([a2]);
    return `the same life (${a0.life}) across a readmission and, with its wake, after everyone left: the board read back from storage had the tab's stroke, and ready gave the answer it had missed (first 0, saved [0])`;
  });

  await check("004 FR-22", async () => {
    const id = newRoomId();
    const tab = newRoomId();
    const bad = [
      `?tab=${tab}&conn=0`,
      `?tab=${tab}&conn=0&seen=0&x=1`,
      `?tab=${tab}&conn=0&seen=0&seen=0`,
      `?tab=${tab.slice(1)}&conn=0&seen=0`,
      `?tab=${tab.slice(0, 21)}!&conn=0&seen=0`,
      `?tab=${tab}&conn=01&seen=0`,
      `?tab=${tab}&conn=-1&seen=0`,
      `?tab=${tab}&conn=0&seen=1e3`,
      `?tab=${tab}&conn=0&seen=9007199254740992`,
      `?tab=${tab}&conn=&seen=0`,
    ];
    const statuses = [];
    for (const q of bad) statuses.push(await upgradeStatus(withV(roomUrl(id) + q))); // spec 005: with v, so only spec 004's rule refuses them
    assert(statuses.every((s) => s === 400), `statuses ${show(statuses)}`);
    const good = await upgradeStatus(withV(keyed(roomUrl(id), tab, 9007199254740991, 9007199254740991)));
    assert(good === 101, `a well-formed keyed join got ${good}`);
    return `${bad.length} malformed or partial join queries got HTTP 400; a well-formed one (conn and seen 9007199254740991) was upgraded (101)`;
  });
}

// Spec 005 plan Protocol: the canonical "<s>:<d>" entry of non-empty runs [i0, j0, i1, j1, ...] of
// cut marks (as server/src/logic.ts encodeRuns).
const BASE64URL = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
function entry(runs) {
  const s = runs[0];
  const chars = new Array(Math.floor((runs.at(-1) - 1 - s) / 6) + 1).fill(0);
  for (let k = 0; k + 1 < runs.length; k += 2) for (let i = runs[k]; i < runs[k + 1]; i++) chars[Math.floor((i - s) / 6)] |= 32 >> (i - s) % 6;
  return `${s}:${chars.map((c) => BASE64URL[c]).join("")}`;
}
const cut = (strokes, parts) => ({ type: "erase", strokes, parts });

// Spec 005 (plan D1, D7, Testing): partial removals and the line length cap in fresh rooms;
// each check waits for every intended receiver and starts with empty inboxes.
async function partial(roomUrl) {
  const room = () => roomUrl(newRoomId());
  const drain = (ps) => ps.forEach((p) => (p.got.length = 0));
  const expectGot = async (pairs) => {
    for (const [p, want] of pairs) await p.until(() => p.got.length >= want.length, `${want.length} messages at color ${p.color}`);
    await sleep(QUIET_MS);
    for (const [p, want] of pairs) assert(isDeepStrictEqual(p.got, want), `color ${p.color} got ${show(p.got)}`);
  };
  const closeAll = async (ps) => {
    for (const p of ps) p.ws.close(1000);
    await Promise.all(ps.map((p) => p.until(() => p.closed, "close")));
  };
  const open = (p) => !p.closed && p.ws.readyState === WebSocket.OPEN;
  // A finished straight stroke from (x, y) to (x + 200, y), drawn by [p], numbered [n]; [others] get it.
  const line = async (p, n, x, y, others) => {
    p.send(start(1, 4, x, y));
    p.send(points(x + 200, y));
    p.send({ type: "end" });
    await p.until(() => p.got.some((m) => m.type === "accepted" && m.stroke === n), `accepted ${n}`);
    for (const o of others) await o.until(() => o.got.some((m) => m.type === "end" && m.stroke === n), `end ${n}`);
  };
  const board = (n, x, y) => [{ type: "start", stroke: n, color: 1, width: 4, points: [x, y, x + 200, y] }, { type: "end", stroke: n }];
  console.log(`check-deployed 005 ${roomUrl("")} (fresh rooms)`);

  await check("005 FR-8", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    await line(a, 0, 100, 100, [b]);
    drain([a, b]);
    const middle = cut([0], [entry([400, 600])]);
    b.send(middle);
    await expectGot([[a, [middle]], [b, []]]);
    const c = await join(url);
    await expectGot([[c, [...board(0, 100, 100), middle]]]);
    drain([a, b, c]);
    const near = cut([0], [entry([100, 200])]);
    b.send(near);
    await expectGot([[a, [near]], [c, [near]], [b, []]]);
    const d = await join(url);
    const both = entry([100, 200, 400, 600]);
    await expectGot([[d, [...board(0, 100, 100), cut([0], [both])]]]);
    await closeAll([a, b, c, d]);
    return `two removals of parts of a finished stroke reached the other tabs as sent, nothing back to the eraser; later joiners got the stroke with what was erased so far (${middle.parts[0]}, then ${both})`;
  });

  await check("005 FR-12", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    a.send(start(2, 2, 10, 10)); // stroke 0: one point, line length 0
    a.send({ type: "end" });
    await a.until(() => a.got.some((m) => m.type === "accepted" && m.stroke === 0), "accepted 0");
    await b.until(() => b.got.some((m) => m.type === "end" && m.stroke === 0), "end 0");
    await line(a, 1, 0, 200, [b]);
    b.send(start(3, 2, 50, 300)); // stroke 2, in progress
    await b.until(() => b.got.some((m) => m.type === "accepted" && m.stroke === 2), "accepted 2");
    await a.until(() => a.got.some((m) => m.type === "start" && m.stroke === 2), "start 2");
    drain([a, b]);
    // A part of the one-point stroke, a part of zero length (no bit), a stroke never given, one in
    // progress, a part beyond the last cut mark, and one good removal.
    b.send(cut([0, 1, 99, 2, 1, 1], ["0:g", "0:A", "0:g", "0:g", "999:_", "500:g"]));
    const good = cut([1], ["500:g"]);
    await expectGot([[a, [good]], [b, []]]);
    assert(open(b), "the eraser's connection was closed");
    const c = await join(url);
    await expectGot([
      [
        c,
        [
          { type: "start", stroke: 0, color: 2, width: 2, points: [10, 10] },
          { type: "end", stroke: 0 },
          ...board(1, 0, 200),
          good,
          { type: "start", stroke: 2, color: 3, width: 2, points: [50, 300] },
        ],
      ],
    ]);
    await closeAll([a, b, c]);
    return "of 6 removals in one message (a part of a one-point stroke, a part of zero length, a stroke never given, one in progress, a part beyond the last cut mark, one good) only the good one was applied and forwarded; nothing back, the eraser open, a joiner got the same board";
  });

  await check("005 FR-19", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    await line(a, 0, 10, 10, [b]);
    const fillers = [];
    for (let k = 0; k < 8; k++) fillers.push(await join(url));
    const ps = [a, b, ...fillers];
    await Promise.all(
      fillers.map(async (f, k) => {
        f.mine = 0;
        for (let i = 1 + k; i < 500; i += 8, f.mine++) {
          f.send(start(k, 2, 10, 20 + k));
          await sleep(50);
          f.send({ type: "end" });
          await sleep(50);
        }
      }),
    );
    for (const f of fillers) {
      await f.until(() => f.got.filter((m) => m.type === "accepted").length === f.mine || f.closed, "the fillers' accepted");
      assert(!f.closed && !f.got.some((m) => m.type === "refused"), `filler color ${f.color} closed or refused`);
    }
    await sleep(QUIET_MS); // the fillers' last forwarded messages arrive everywhere
    // [eraser] cuts a part of [n], a start is refused; [finisher] erases the rest, a start is accepted as [next].
    const round = async (n, eraser, finisher, next) => {
      drain(ps);
      const part = cut([n], [entry([0, 1])]);
      eraser.send(part);
      await expectGot(ps.map((p) => [p, p === eraser ? [] : [part]]));
      drain(ps);
      a.send(start(1, 4, 5, 5));
      await expectGot(ps.map((p) => [p, p === a ? [{ type: "refused" }] : []]));
      drain(ps);
      const rest = cut([n], [entry([1, 1000])]);
      finisher.send(rest);
      await expectGot(ps.map((p) => [p, p === finisher ? [] : [rest]]));
      drain(ps);
      a.send(start(1, 4, 30, 30));
      a.send(points(230, 30));
      a.send({ type: "end" });
      const drawn = [{ type: "start", stroke: next, color: 1, width: 4, points: [30, 30] }, { type: "points", stroke: next, points: [230, 30] }, { type: "end", stroke: next }];
      await expectGot(ps.map((p) => [p, p === a ? [{ type: "accepted", stroke: next }] : drawn]));
    };
    await round(0, a, a, 500); // the same tab erases the rest
    await round(500, a, b, 501); // another tab erases the rest
    assert(ps.every(open), "a connection was closed");
    await closeAll(ps);
    return "in a room of 500 strokes, a cut stroke still counted (a start refused); erasing the rest of it, by the same tab and then by another, freed its place (the next start accepted as 500, then 501)";
  });

  await check("005 FR-22", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    await line(a, 0, 100, 400, [b]);
    drain([a, b]);
    const bad = [
      '{"type":"erase","strokes":[0],"parts":["0:g",""]}', // parts not parallel
      '{"type":"erase","strokes":[0,0],"parts":["0:g"]}',
      '{"type":"erase","strokes":[0],"parts":[0]}',
      '{"type":"erase","strokes":[0],"parts":"0:g"}',
      '{"type":"erase","strokes":[0],"parts":["01:g"]}', // leading zero
      '{"type":"erase","strokes":[0],"parts":["1000:g"]}',
      '{"type":"erase","strokes":[0],"parts":["g"]}', // no colon
      '{"type":"erase","strokes":[0],"parts":["0:"]}',
      '{"type":"erase","strokes":[0],"parts":["0:g!"]}',
      `{"type":"erase","strokes":[0],"parts":["0:${"g".repeat(168)}"]}`, // 170 characters
      '{"type":"erase","strokes":[0,0],"parts":["0:g","01:g"]}', // one bad entry
    ];
    for (const m of bad) b.send(m);
    await sleep(QUIET_MS);
    assert(isDeepStrictEqual(a.got, []), `the other got ${show(a.got)}`);
    assert(isDeepStrictEqual(b.got, []), `the sender got ${show(b.got)}`);
    assert(open(b), "the sender's connection was closed");
    const repeated = cut([0, 0], ["0:g", "1:g"]);
    b.send(repeated);
    await expectGot([[a, [repeated]], [b, []]]);
    const c = await join(url);
    await expectGot([[c, [...board(0, 100, 400), cut([0], ["0:w"])]]]);
    await closeAll([a, b, c]);
    return `${bad.length} malformed erase messages (parts not parallel or not strings, entries with a leading zero, 1000, no colon, nothing, a bad character, 170 characters, one bad entry among good) were discarded, nothing back, sender open; one naming a stroke twice applied both removals (a joiner got 0:w)`;
  });

  await check("005 FR-28", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    for (const n of [0, 1, 2]) await line(a, n, 100, 500 + 20 * n, [b]);
    drain([a, b]);
    const sends = [cut([0], ["0:g"]), cut([0], [""]), cut([1], [""]), cut([1], ["0:g"]), cut([2, 2], ["0:g", ""])];
    for (const m of sends) b.send(m);
    await expectGot([[a, [sends[0], sends[1], sends[2], sends[4]]], [b, []]]);
    const c = await join(url);
    await expectGot([[c, []]]);
    await closeAll([a, b, c]);
    return "a whole removal after a part (stroke 0), a part after a whole removal (stroke 1, ignored, not forwarded) and a part with a whole in one message (stroke 2) left no stroke: a joiner got an empty board";
  });

  await check("005 FR-31", async () => {
    const url = room();
    const a = await join(url);
    const b = await join(url);
    a.send(start(4, 2, 0, 0));
    a.send(points(5000, 0, 10000, 0)); // the line exactly 10,000 px long: accepted
    a.send(points(10000, 0.1)); // 10,000.1 px: discarded
    a.send({ type: "end" });
    const want = [{ type: "start", stroke: 0, color: 4, width: 2, points: [0, 0] }, { type: "points", stroke: 0, points: [5000, 0, 10000, 0] }, { type: "end", stroke: 0 }];
    await expectGot([[a, [{ type: "accepted", stroke: 0 }]], [b, want]]);
    assert(open(a), "the sender's connection was closed");
    const c = await join(url);
    await expectGot([[c, [{ type: "start", stroke: 0, color: 4, width: 2, points: [0, 0, 5000, 0, 10000, 0] }, { type: "end", stroke: 0 }]]]);
    await closeAll([a, b, c]);
    return "a stroke reaching exactly 10,000 px was accepted; the points message taking it to 10,000.1 px was discarded, reached no other tab, nothing back, the sender open, its end forwarded";
  });
}

const summary = (board) => `${board.filter((m) => m.type === "start").length} strokes, ${board.filter((m) => m.type === "erase").length} of them with parts erased`;

// Spec 006 FR-1, FR-2, FR-4: in a new room, one tab draws and another erases parts of two strokes and the whole of a
// third; everyone leaves, and a tab that joins then gets the same board, read from storage. Gives that board.
async function drawSaved(url) {
  const a = await join(url);
  const b = await join(url);
  const drawn = [[1, 4], [6, 8], [3, 2], [9, 2]].map(([color, width], n) => {
    const y = 100 + 5 * n; // close enough to touch, so that their order shows
    for (const m of [start(color, width, 100, y), points(200.5, y, 300, y + 20), { type: "end" }]) a.send(m);
    return [{ type: "start", stroke: n, color, width, points: [100, y, 200.5, y, 300, y + 20] }, { type: "end", stroke: n }];
  });
  await b.until(() => b.got.some((m) => m.type === "end" && m.stroke === 3), "the 4 strokes");
  const removals = [cut([0, 1], [entry([400, 600]), entry([0, 100, 850, 1000])]), erase(2)];
  for (const m of removals) b.send(m);
  await a.until(() => a.got.filter((m) => m.type === "erase").length === 2, "the 2 removals");
  const want = [...drawn[0], cut([0], [removals[0].parts[0]]), ...drawn[1], cut([1], [removals[0].parts[1]]), ...drawn[3]];
  const before = await boardOf(url);
  assert(isDeepStrictEqual(before.board, want), `with both tabs in the room a joiner got ${show(before.board)}`);
  await leave(a, b);
  const after = await boardOf(url);
  assert(isDeepStrictEqual(after.board, want), `after everyone left, a joiner got ${show(after.board)} instead of ${show(want)}`);
  assert(after.wake !== before.wake, "the board was not read from storage: the same wake as before everyone left");
  assert(after.life === before.life, `another room life: ${after.life}, ${before.life} before`);
  return after;
}

// --draw-before (spec 006 FR-3, FR-9; tasks 006, Open question 2 (a)): a saved board on the previous deploy. What came
// of it goes to [file]: { room, version, board }, { skipped }, or { reason } with the room if one may hold strokes.
async function drawBefore(file, base) {
  const write = (record) => writeFile(file, JSON.stringify(record));
  let record = {};
  try {
    const previous = classifyPrevious(await probe(base));
    if (previous !== "none" && !isVersion(previous)) throw new Error(`the previous deploy's version is ${previous}`);
    VERSION = previous;
    const room = newRoomId();
    const url = wsRoomUrl(base)(room);
    if (previous === "none") record = { skipped: "the previous deploy saves nothing: it has no version check (spec 004's build)" };
    else if ((await boardOf(url)).wake === undefined) record = { skipped: `the previous deploy (${previous}) saves nothing: its welcome has no wake` };
    else {
      record = { room };
      await write({ room, reason: "the drawing did not finish" });
      const { board } = await drawSaved(url);
      record = { room, version: previous, board };
    }
    console.log(record.skipped ?? `drew ${summary(record.board)} in ${url} before the upload, on ${previous}`);
  } catch (e) {
    record = { ...record, reason: oneLine(e.message) };
    console.log(`could not draw a room before the upload (${record.reason}); reported by the checks after it`);
  }
  await write(record);
}

// --board-before (spec 006 FR-3, FR-9): the board drawn before the upload, after it.
async function acrossDeploy(roomUrl, file) {
  const fr = "006 FR-3";
  if (file === undefined) return skip(fr, "no --board-before given (a local run)");
  let before;
  try {
    before = JSON.parse(await readFile(file, "utf8"));
  } catch (e) {
    before = { reason: `no record of it in ${file}: ${e.code ?? e.message}` };
  }
  if (before.skipped) return skip(fr, before.skipped);
  const url = before.room && roomUrl(before.room); // from here on one of the rooms emptied at the end (FR-17)
  await check(fr, async () => {
    assert(!before.reason, `no room was drawn before the upload (${before.reason}), so a board across the deploy was not checked`);
    assert(before.version !== VERSION, `it was drawn on ${VERSION}, the version running now: no deploy in between`);
    const { board } = await boardOf(url);
    assert(isDeepStrictEqual(board, before.board), `a joiner got ${show(board)} instead of ${show(before.board)}`);
    return `a room drawn on and partly erased on ${before.version}, before the upload, shows the same board on ${VERSION}: ${summary(board)}`;
  });
}

// Spec 006 FR-17: erases everything in every room this run made, and checks that each shows an empty board once read
// from storage again. After every other check, whatever failed.
async function emptyRooms(roomUrl) {
  await check("006 FR-17", async () => {
    await Promise.allSettled([...sockets].map((c) => leave(c))); // what a failed check left open, perhaps drawing
    let strokes = 0;
    const failures = [];
    const empty = async (id) => {
      let wake = null; // the last reading's: a board still in memory does not tell what is saved
      for (let round = 0; ; round++) {
        const c = await join(`${roomUrl(id)}?tab=${newRoomId()}&conn=0&seen=0`);
        await c.until(() => c.got.some((m) => m.type === "ready"), "ready");
        const on = c.got.filter((m) => m.type === "start").map((m) => m.stroke);
        const read = c.wake !== wake;
        wake = c.wake;
        if (round === 0) strokes += on.length;
        for (let i = 0; round < 3 && i < on.length; i += 10, await sleep(50)) c.send(erase(...on.slice(i, i + 10))); // under 30 a second
        if (on.length === 0 && read) return c.ws.close(1000);
        await leave(c);
        if (round === 3) throw new Error(on.length > 0 ? `${on.length} strokes came back after 3 tries` : "never read from storage again");
      }
    };
    const rooms = [...made];
    await Promise.all(rooms.map((id) => empty(id).catch((e) => failures.push(`${id} (${oneLine(e.message)})`))));
    assert(failures.length === 0, `${failures.length} of the ${rooms.length} rooms this run made could not be emptied; a saved board goes after 30 days: ${failures.join(", ")}`);
    return `each of the ${rooms.length} rooms this run made shows an empty board to a new join (${strokes} strokes erased)`;
  });
}

// Spec 005 FR-32 and FR-35 (plan D7, D8, Q1 (a)).
async function versions(roomUrl, previous) {
  const earlier = "check-deployed-earlier"; // a version no deploy has (run ids are digits)
  // A join that must be refused for its version: exactly outdated stating VERSION, then closed.
  const outdated = async (url, v) => {
    const c = await connect(url, v);
    await c.until(() => c.closed, "the socket to be closed");
    assert(isDeepStrictEqual(c.got, [{ type: "outdated", version: VERSION }]), `a join stating ${v} got ${show(c.got)}`);
  };
  const spec004 = (url) => `${url}?tab=${newRoomId()}&conn=0&seen=0`; // spec 004's keyed join: no v

  await check("005 FR-32", async () => {
    const url = roomUrl(newRoomId());
    const ps = [await join(url)];
    ps[0].send(start(5, 4, 60, 60));
    ps[0].send({ type: "end" });
    await ps[0].until(() => ps[0].got.some((m) => m.type === "accepted"), "accepted");
    ps[0].got.length = 0;
    await outdated(url, earlier);
    const status004 = await upgradeStatus(spec004(url));
    assert(status004 === 400, `a join made as a spec 004 tab got HTTP ${status004}`);
    for (let i = 1; i < 10; i++) ps.push(await join(url));
    const colors = ps.map((p) => p.color);
    assert(isDeepStrictEqual(colors, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]), `the tabs admitted after the refusals got colors ${show(colors)}`);
    await sleep(QUIET_MS);
    ps.forEach((p) => (p.got.length = 0));
    await outdated(url, earlier); // the room full: still refused for its version, not full
    const full004 = await upgradeStatus(spec004(url));
    assert(full004 === 400, `with the room full, a join made as a spec 004 tab got HTTP ${full004}`);
    const eleventh = await connect(url);
    await eleventh.until(() => eleventh.closed, "the 11th socket to be closed");
    assert(isDeepStrictEqual(eleventh.got, [{ type: "full" }]), `an 11th join stating ${VERSION} got ${show(eleventh.got)}`);
    await sleep(QUIET_MS);
    for (const p of ps) assert(p.got.length === 0, `color ${p.color} got ${show(p.got)}`);
    for (const p of ps) p.ws.close(1000);
    return `joins stating ${earlier} got exactly outdated stating ${VERSION} and were closed, joins made as a spec 004 tab got HTTP 400, with the room empty but for one tab with a stroke and with it full; nothing of the room reached them and they took no place (the next 9 joins stating ${VERSION} got colors 1 to 9, an 11th got full); nobody in the room got anything`;
  });

  if (previous === undefined) return skip("005 FR-35", "no --previous given (a local run)");
  if (previous === "none") return skip("005 FR-35", "the previous deploy had no version check (it answered the probe with HTTP 400: spec 004's build); FR-32's line covers a join made as a spec 004 tab");
  await check("005 FR-35", async () => {
    assert(isVersion(previous), `previous deploy ${previous.startsWith("unknown") ? previous : `unknown (the probe printed ${show(previous)})`}`);
    assert(previous !== VERSION, `the deployed version ${VERSION} is the previous deploy's`);
    const url = roomUrl(newRoomId());
    await outdated(url, previous);
    const c = await join(url);
    assert(c.version === VERSION, `the welcome stated ${show(c.version)}`);
    c.ws.close(1000);
    return `the deployed version ${VERSION} differs from the previous deploy's ${previous}; a join stating ${previous} got outdated stating ${VERSION} and was closed; a join stating ${VERSION} was admitted`;
  });
}

// Spec 005 FR-34 (plan D9): the page at the base address runs the deployed version.
async function page(base, profile) {
  const at = (path) => new URL(path, base).href;
  await check("005 FR-34 headers", async () => {
    const paths = ["/", `/${newRoomId()}`, "/flutter_bootstrap.js", "/main.dart.js"];
    const seen = [];
    for (const p of paths) {
      const res = await fetch(at(p), { signal: AbortSignal.timeout(TIMEOUT_MS) });
      await res.body?.cancel();
      const cc = res.headers.get("cache-control") ?? "";
      seen.push(`${p === paths[1] ? "/<board>" : p} ${res.status} "${cc}"`);
      assert(res.status === 200 && revalidates(cc), `${seen.at(-1)} does not force revalidation`);
    }
    return `every response forces revalidation: ${seen.join(", ")}`;
  });
  await check("005 FR-34 fresh profile", async () => {
    const r = await loadAdmitted(null, roomLink(base));
    return `a board link opened in a fresh Chrome profile was admitted (Connected ${r.ms} ms after the navigation)`;
  });
  if (profile === undefined) return skip("005 FR-34 warm profile", "no --profile given (a local run)");
  await check("005 FR-34 warm profile", async () => {
    let before;
    try {
      before = JSON.parse(await readFile(joinPath(profile, BEFORE_RECORD), "utf8"));
    } catch (e) {
      throw new Error(`no record of a load before the upload in ${profile} (${e.code ?? e.message})`);
    }
    made.add(new URL(before.url).pathname.slice(1)); // spec 006 FR-17
    assert(before.ok, `the live page could not be loaded before the upload (${before.reason}), so a reload across the deploy was not checked`);
    const r = await loadAdmitted(profile, before.url);
    return `the Chrome profile that loaded ${before.url} before the upload loaded it again and was admitted (Connected ${r.ms} ms after the navigation)`;
  });
}

// Cache-Control that makes a browser revalidate before reusing a cached copy.
const revalidates = (cc) => /\bno-(cache|store)\b/i.test(cc) || (/\bmax-age=0\b/i.test(cc) && /\bmust-revalidate\b/i.test(cc));

const roomLink = (base) => {
  const id = newRoomId();
  made.add(id);
  return `${base.replace(/\/$/, "")}/${id}?measure`;
};
const BEFORE_RECORD = "check-deployed-before.json";
const PAGE_MS = 30_000;

// Loads [url] in the installed Chrome (playwright-core; a persistent profile in [dir], or a fresh
// one) and waits for the app's `?measure` line `tandem:status <t> connected`.
async function loadAdmitted(dir, url) {
  const { chromium } = await import("playwright-core");
  const options = { channel: "chrome", headless: false };
  const browser = dir === null ? await chromium.launch(options) : null;
  const context = dir === null ? await browser.newContext() : await chromium.launchPersistentContext(dir, options);
  try {
    const page = context.pages()[0] ?? (await context.newPage());
    const statuses = [];
    page.on("console", (m) => {
      const [kind, , name] = m.text().split(" ");
      if (kind === "tandem:status") statuses.push(name);
    });
    const t0 = Date.now();
    const res = await page.goto(url, { timeout: PAGE_MS });
    assert(res?.ok(), `${url} answered HTTP ${res?.status() ?? "nothing"}`);
    for (const end = t0 + PAGE_MS; !statuses.includes("connected"); await sleep(100)) {
      assert(Date.now() < end, `${url} did not show Connected within ${PAGE_MS / 1000} s (statuses ${show(statuses)})`);
    }
    return { ms: Date.now() - t0 };
  } finally {
    await context.close();
    await browser?.close();
  }
}

// --browser-before (D9, Q1 (a)): one load of a board link in the profile, before the upload. The
// outcome goes to the profile folder; a failure is reported after the upload, never here.
async function browserBefore(dir, base) {
  const url = roomLink(base);
  let record;
  try {
    await mkdir(dir, { recursive: true });
    await rm(joinPath(dir, BEFORE_RECORD), { force: true });
    const r = await loadAdmitted(dir, url);
    record = { ok: true, url };
    console.log(`loaded ${url} in the profile ${dir} before the upload (Connected ${r.ms} ms after the navigation)`);
  } catch (e) {
    record = { ok: false, url, reason: oneLine(e.message) };
    console.log(`could not load ${url} before the upload (${record.reason}); recorded in ${dir}, reported by the checks after the upload`);
  }
  try {
    await writeFile(joinPath(dir, BEFORE_RECORD), JSON.stringify(record));
  } catch (e) {
    console.log(`could not record the outcome in ${dir} (${oneLine(e.message)}); the checks after the upload will find no record`);
  }
}

const isVersion = (v) => typeof v === "string" && /^[A-Za-z0-9_-]{1,64}$/.test(v) && v !== "none";
// A reason fit for one line of output and the workflow's environment file: the first line (a
// Playwright error's call log dropped), without terminal colour codes, printable ASCII only.
const oneLine = (s) =>
  String(s)
    .replace(/\x1b\[[0-9;]*m/g, "")
    .split("\n")[0]
    .replace(/[^\x20-\x7e]+/g, " ")
    .trim()
    .slice(0, 200);

const PROBE_VERSION = "check-deployed-probe"; // a version no deploy has (run ids are digits)

/** D8: what the previous deploy's answer to the probe says about it: its version (it sent
 *  `outdated` stating one), `none` (HTTP 400: it has no version check, spec 004's build) or
 *  `unknown (<reason>)` for anything else. [answer] is `{ status, message }` (the HTTP status of
 *  the upgrade and, once upgraded, the first message, null if the socket closed first) or
 *  `{ error }`. */
export function classifyPrevious(answer) {
  const unknown = (why) => `unknown (${oneLine(why)})`;
  if (answer.error !== undefined) return unknown(answer.error);
  if (answer.status === 400) return "none";
  if (answer.status !== 101) return unknown(`HTTP ${answer.status}`);
  if (answer.message === null) return unknown("the socket closed before any message");
  let m;
  try {
    m = JSON.parse(answer.message);
  } catch {
    return unknown(`got ${answer.message.slice(0, 80)}`);
  }
  if (m?.type === "outdated" && isVersion(m.version) && m.version !== PROBE_VERSION) return m.version;
  return unknown(`got ${answer.message.slice(0, 80)}`);
}

// One upgrade request stating PROBE_VERSION in a fresh room; reads the first WebSocket frame
// (unmasked, from the server) when upgraded.
function probe(base) {
  const u = new URL(withV(wsRoomUrl(base)(newRoomId()), PROBE_VERSION));
  const request = u.protocol === "wss:" ? httpsRequest : httpRequest;
  u.protocol = u.protocol === "wss:" ? "https:" : "http:";
  return new Promise((resolve) => {
    const req = request(u, {
      headers: { Connection: "Upgrade", Upgrade: "websocket", "Sec-WebSocket-Version": "13", "Sec-WebSocket-Key": randomBytes(16).toString("base64") },
      timeout: TIMEOUT_MS,
    });
    req.on("upgrade", (res, socket, head) => {
      let buf = head;
      const timer = setTimeout(() => done({ error: `no message within ${TIMEOUT_MS / 1000} s of the upgrade` }), TIMEOUT_MS);
      const done = (answer) => {
        clearTimeout(timer);
        socket.destroy();
        resolve(answer);
      };
      const frame = () => {
        if (buf.length < 2) return;
        const opcode = buf[0] & 0x0f;
        let len = buf[1] & 0x7f, at = 2;
        if (len === 126) [len, at] = buf.length < 4 ? [Infinity, 4] : [buf.readUInt16BE(2), 4];
        else if (len === 127) return done({ error: "a first frame over 64 KB" });
        if (buf.length < at + len) return;
        if (opcode === 8) return done({ status: 101, message: null });
        if (opcode !== 1) return done({ error: `a first frame of opcode ${opcode}` });
        done({ status: 101, message: buf.subarray(at, at + len).toString("utf8") });
      };
      socket.on("data", (d) => {
        buf = Buffer.concat([buf, d]);
        frame();
      });
      socket.on("close", () => done({ status: 101, message: null }));
      socket.on("error", (e) => done({ error: e.code ?? e.message }));
      frame();
    });
    req.on("response", (res) => {
      res.resume();
      resolve({ status: res.statusCode });
    });
    req.on("timeout", () => req.destroy(new Error(`no answer within ${TIMEOUT_MS / 1000} s`)));
    req.on("error", (e) => resolve({ error: e.code ?? e.message }));
    req.end();
  });
}

// The HTTP status of a WebSocket upgrade request to [wsUrl] (101 when upgraded; the socket is then dropped).
function upgradeStatus(wsUrl) {
  const u = new URL(wsUrl);
  const request = u.protocol === "wss:" ? httpsRequest : httpRequest;
  u.protocol = u.protocol === "wss:" ? "https:" : "http:";
  return new Promise((resolve, reject) => {
    const req = request(u, {
      headers: { Connection: "Upgrade", Upgrade: "websocket", "Sec-WebSocket-Version": "13", "Sec-WebSocket-Key": randomBytes(16).toString("base64") },
      timeout: TIMEOUT_MS,
    });
    req.on("upgrade", (res, socket) => {
      socket.destroy();
      resolve(res.statusCode);
    });
    req.on("response", (res) => {
      res.resume();
      resolve(res.statusCode);
    });
    req.on("timeout", () => req.destroy(new Error(`timed out requesting ${wsUrl}`)));
    req.on("error", reject);
    req.end();
  });
}

const args = process.argv.slice(2);
const usage = () => {
  console.error(
    "usage: node tools/check-deployed.mjs <base URL> [--version <v>] [--previous <answer>] [--profile <dir>] [--board-before <file>]\n" +
      "       node tools/check-deployed.mjs --previous-of <base URL>\n" +
      "       node tools/check-deployed.mjs --browser-before <profile dir> <base URL>\n" +
      "       node tools/check-deployed.mjs --draw-before <file> <base URL>",
  );
  process.exit(2);
};
if (args[0] === "--previous-of") {
  // D8, Q1 (a): prints one line and always exits 0, whatever happens.
  if (args.length !== 2) usage();
  let line;
  try {
    line = classifyPrevious(await probe(args[1]));
  } catch (e) {
    line = `unknown (${oneLine(e.message)})`;
  }
  console.log(line);
  process.exit(0);
}
if (args[0] === "--browser-before") {
  // D9, Q1 (a): always exits 0; the outcome is in the profile folder.
  if (args.length !== 3) usage();
  try {
    await browserBefore(args[1], args[2]);
  } catch (e) {
    console.log(`--browser-before: ${oneLine(e.message)}`);
  }
  process.exit(0);
}
if (args[0] === "--draw-before") {
  // Spec 006: always exits 0; the outcome is in the file.
  if (args.length !== 3) usage();
  try {
    await drawBefore(args[1], args[2]);
  } catch (e) {
    console.log(`--draw-before: ${oneLine(e.message)}`);
  }
  process.exit(0);
}
const options = {};
for (const name of ["version", "previous", "profile", "board-before"]) {
  const at = args.indexOf(`--${name}`);
  if (at < 0) continue;
  if (at + 1 >= args.length) usage();
  options[name] = args.splice(at, 2)[1];
}
if (args.length !== 1 || args[0].startsWith("--") || (options.version !== undefined && !isVersion(options.version))) usage();
await main(args[0], options);
process.exit(failed ? 1 : 0);
