// Server checks against any base URL with Node's built-in WebSocket (plan D16):
// one PASS/FAIL line per FR, exit code 1 if any FAIL.
//   node tools/check-deployed.mjs http://localhost:8787
// Uses fresh random room IDs, so it never meets real participants.
// Not checked here: FR-25's 30 s after a dropped connection (needs a real drop: T10, and
// room.test.ts for the alarm), and FR-16's "room the sender has not joined", which can't
// happen by design (a socket only reaches the room it joined, plan "Removal timing").
// Spec 002 (002 plan D12): the server's stroke FRs in a second fresh room, printed `002 FR-x`.
// FR-17 (showing received points) is the client's: measured by measure.mjs (002 NFR-1).
// Spec 003 (003 plan D10): the server's erase FRs in fresh rooms, printed `003 FR-x`.
// Spec 004 (004 plan D11): keyed joins `?tab=&conn=&seen=` in fresh rooms, printed `004 FR-x`.
// Spec 005 (005 plan D11): every join states the server's version as v: `--version <v>` (the deploy
// workflow), else learned from the server's answer to a join stating another (local runs). Every
// erase carries parts, "" for a whole stroke (005 FR-22).
//   node tools/check-deployed.mjs http://localhost:8787 [--version <v>]
import { randomBytes } from "node:crypto";
import { request as httpRequest } from "node:http";
import { request as httpsRequest } from "node:https";
import { isDeepStrictEqual } from "node:util";

const TIMEOUT_MS = 10_000; // per awaited message; generous for a public address
const QUIET_MS = 1500; // how long "nothing more arrives" is watched
const SHOWN = 5; // a timeout names this many of the last messages received, cut to SHOWN_CHARS each
const SHOWN_CHARS = 120;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const newRoomId = () => randomBytes(16).toString("base64url"); // 22 well-formed characters

// Spec 005: the version every join states (main sets it before the first check).
let VERSION = null;
const withV = (url, v = VERSION) => `${url}${url.includes("?") ? "&" : "?"}v=${v}`;
// Spec 005 FR-22: whole removals, "" for each identity.
const erase = (...strokes) => ({ type: "erase", strokes, parts: strokes.map(() => "") });

// A socket that records every message except `ping`, which it answers with `pong`.
// The join states VERSION (spec 005), or `v` when given.
async function connect(url, v = VERSION) {
  const ws = new WebSocket(withV(url, v));
  ws.binaryType = "arraybuffer";
  const c = { ws, got: [], closed: false, count: 0, last: [] }; // count, last: not emptied with `got`
  ws.onmessage = (e) => {
    let m;
    try {
      m = JSON.parse(e.data);
    } catch {
      m = { unparsable: String(e.data) };
    }
    if (m.type === "ping") ws.send('{"type":"pong"}');
    else {
      c.got.push(m);
      c.count++;
      c.last = [...c.last, e.data].slice(-SHOWN);
    }
  };
  ws.onclose = () => (c.closed = true);
  c.until = async (done, what) => {
    for (const end = Date.now() + TIMEOUT_MS; !done(); await sleep(10))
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
  return c;
}

let failed = false;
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

async function main(base, version) {
  const ws = new URL(base);
  ws.protocol = ws.protocol === "https:" ? "wss:" : "ws:";
  const roomUrl = (id) => new URL(`/ws/${id}`, ws).href;
  VERSION = version ?? (await learnVersion(roomUrl));
  console.log(`version ${VERSION}${version ? "" : " (learned from the server)"}`);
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
    return `full room: a new join was admitted (freed color ${late.color}) ${ms.toFixed(0)} ms after a clean leave (<= 2000); 30 s after a drop not checked here`;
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

  await strokes(roomUrl(newRoomId()));
  await erases(roomUrl);
  await reconnects(roomUrl);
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

  await check("002 FR-21", async () => {
    for (const p of ps) p.ws.close(1000);
    await Promise.all(ps.map((p) => p.until(() => p.closed, "close")));
    await sleep(QUIET_MS); // let the room process the closes
    const again = await join(url);
    await sleep(QUIET_MS);
    again.ws.close(1000);
    assert(again.color === 0 && again.got.length === 0, `rejoin got color ${again.color} and ${show(again.got)}`);
    return "strokes stayed while the room existed (FR-19, FR-20 joiners); after everyone left the 500-stroke room, a rejoin got only welcome";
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
    await closeAll([a1, b]);
    await sleep(QUIET_MS); // let the room process the closes
    const a2 = await join(keyed(url, tab, 2, 0));
    await expectGot([[a2, [{ type: "ready" }]]]);
    assert(isLife(a2.life) && a2.life !== a0.life, `the next life ${show(a2.life)}, the ended one ${show(a0.life)}`);
    await closeAll([a2]);
    return `the same life (${a0.life}) across a readmission; after everyone left, the tab's next join got a new life (${a2.life}), no replay and an empty board`;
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
const versionAt = args.indexOf("--version");
const version = versionAt >= 0 ? args.splice(versionAt, 2)[1] : undefined;
if (args.length !== 1 || (versionAt >= 0 && !version)) {
  console.error("usage: node tools/check-deployed.mjs <base URL> [--version <v>]");
  process.exit(2);
}
await main(args[0], version);
process.exit(failed ? 1 : 0);
