// Server checks against any base URL with Node's built-in WebSocket (plan D16):
// one PASS/FAIL line per FR, exit code 1 if any FAIL.
//   node tools/check-deployed.mjs http://localhost:8787
// Uses fresh random room IDs, so it never meets real participants.
// Not checked here: FR-25's 30 s after a dropped connection (needs a real drop: T10, and
// room.test.ts for the alarm), and FR-16's "room the sender has not joined", which can't
// happen by design (a socket only reaches the room it joined, plan "Removal timing").
import { randomBytes } from "node:crypto";
import { isDeepStrictEqual } from "node:util";

const TIMEOUT_MS = 10_000; // per awaited message; generous for a public address
const QUIET_MS = 1500; // how long "nothing more arrives" is watched
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const newRoomId = () => randomBytes(16).toString("base64url"); // 22 well-formed characters

// A socket that records every message except `ping`, which it answers with `pong`.
async function connect(url) {
  const ws = new WebSocket(url);
  ws.binaryType = "arraybuffer";
  const c = { ws, got: [], closed: false };
  ws.onmessage = (e) => {
    let m;
    try {
      m = JSON.parse(e.data);
    } catch {
      m = { unparsable: String(e.data) };
    }
    if (m.type === "ping") ws.send('{"type":"pong"}');
    else c.got.push(m);
  };
  ws.onclose = () => (c.closed = true);
  c.until = async (done, what) => {
    for (const end = Date.now() + TIMEOUT_MS; !done(); await sleep(10))
      if (Date.now() > end) throw new Error(`timed out waiting for ${what}`);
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

async function main(base) {
  const ws = new URL(base);
  ws.protocol = ws.protocol === "https:" ? "wss:" : "ws:";
  const roomUrl = (id) => new URL(`/ws/${id}`, ws).href;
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
}

if (!process.argv[2]) {
  console.error("usage: node tools/check-deployed.mjs <base URL>");
  process.exit(2);
}
await main(process.argv[2]);
process.exit(failed ? 1 : 0);
