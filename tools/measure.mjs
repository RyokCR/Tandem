// Spec 001 NFR-1 and NFR-2 (001 plan D15) and spec 002 NFR-1, NFR-2 and NFR-4
// (002 plan D10, D11): drives the installed Chrome with playwright-core
// (downloads no browsers) against a base URL, reading the app's `?measure`
// console lines; seeds the full room over raw WebSockets. Exit 1 on any FAIL.
//   node tools/measure.mjs http://localhost:8787
// MEASURE_CHROME_ARGS (space-separated, e.g. "--disable-gpu") adds Chrome flags,
// to reproduce the runner's rendering locally (spec 002 T10 diagnosis).
import { randomBytes } from "node:crypto";
import { pathToFileURL } from "node:url";

// `tandem:sent <t> <x> <y>`, `tandem:shown <t> <x> <y>`, `tandem:status <t> <name>`;
// spec 002: `tandem:point <t> <x> <y>`, `tandem:point-shown <t> <x> <y>`, `tandem:board <t> <strokes> <points>`;
// NFR-2 diagnosis: `tandem:ws-open <t>`, `tandem:welcome <t>`,
// `tandem:join <t> <msgs> <first> <last> <handleMs> <frames> <frameMs>`;
// t = performance.timeOrigin + performance.now() in the tab, in ms.
export function parseLine(text) {
  const [head, t, ...rest] = text.split(" ");
  const kind = head.startsWith("tandem:") ? head.slice(7) : null;
  if (!Number.isFinite(Number(t))) return null;
  const nums = rest.map(Number);
  const numeric = (n) => rest.length === n && nums.every(Number.isFinite);
  const [x, y] = nums;
  if (["sent", "shown", "point", "point-shown"].includes(kind) && numeric(2)) return { kind, t: Number(t), x, y };
  if (kind === "board" && numeric(2)) return { kind, t: Number(t), strokes: x, points: y };
  if (kind === "status" && rest.length === 1) return { kind, t: Number(t), status: rest[0] };
  if (["ws-open", "welcome"].includes(kind) && rest.length === 0) return { kind, t: Number(t) };
  if (kind === "join" && numeric(6)) {
    const [msgs, first, last, handle, frames, frameMs] = nums;
    return { kind, t: Number(t), msgs, first, last, handle, frames, frameMs };
  }
  return null;
}

/** NFR-2 diagnosis of one join: each phase in ms since the navigation start ([origin]),
 *  the `join` totals from the frame that showed [full]; null where a line is missing. */
export function joinBreakdown(lines, origin, full) {
  const at = (l) => (l ? l.t - origin : null);
  const j = lines.find((l) => l.kind === "join" && l.t >= full.t);
  return {
    open: at(lines.find((l) => l.kind === "ws-open")),
    welcome: at(lines.find((l) => l.kind === "welcome")),
    connected: at(lines.find((l) => l.kind === "status" && l.status === "connected")),
    first: j ? j.first - origin : null,
    last: j ? j.last - origin : null,
    full: full.t - origin,
    msgs: j?.msgs ?? null,
    handle: j?.handle ?? null,
    frames: j?.frames ?? null,
    frameMs: j?.frameMs ?? null,
  };
}

export function formatBreakdown(b) {
  const f = (v) => (v === null ? "n/a" : v.toFixed(0));
  return `open ${f(b.open)}, welcome ${f(b.welcome)}, connected ${f(b.connected)}, board msgs ${f(b.first)}..${f(b.last)} (${f(b.msgs)}), full ${f(b.full)} ms after navigation; handling ${f(b.handle)} ms, ${f(b.frames)} frames ${f(b.frameMs)} ms`;
}

/** For each shown position, the time since the latest earlier `sent` line with that position (NFR-1). */
export function matchLatencies(sent, shown) {
  const out = [];
  for (const s of shown) {
    let from = null;
    for (const m of sent) if (m.t <= s.t && m.x === s.x && m.y === s.y) from = m;
    if (from) out.push(s.t - from.t);
  }
  return out; // ponytail: O(shown × sent), fine for a few hundred lines
}

/** Nearest-rank percentile. */
export function percentile(values, p) {
  const v = [...values].sort((a, b) => a - b);
  return v[Math.max(0, Math.ceil((p / 100) * v.length) - 1)];
}

const round1 = (v) => Math.round(v * 10) / 10; // the client's 0.1 px points (002 D4)

/** Client messages of seeded stroke `i` (002 D10): `start`, `points` of at most 10 points, `end`. */
export function strokeMessages(i, pointsPerStroke) {
  const ps = [];
  for (let j = 0; j < pointsPerStroke; j++) ps.push(round1(20 + ((i * 37 + j * 2.3) % 1200)), round1(20 + ((i * 13 + j * 1.7) % 600)));
  const out = [JSON.stringify({ type: "start", color: i % 10, width: [2, 4, 8][i % 3], points: ps.slice(0, 2) })];
  for (let k = 2; k < ps.length; k += 20) out.push(JSON.stringify({ type: "points", points: ps.slice(k, k + 20) }));
  out.push('{"type":"end"}');
  return out;
}

export function median(values) {
  const v = [...values].sort((a, b) => a - b);
  const m = v.length >> 1;
  return v.length % 2 ? v[m] : (v[m - 1] + v[m]) / 2;
}

const MOVES = 600; // ~2 updates per 50 ms throttle slot, so about 300 shown
const MOVE_GAP_MS = 30;
const LOADS = 5;
const STROKE_MOVES = 300; // 002 NFR-1: one stroke of ~300 points, 1 px apart (under 500)
const STROKES = 500; // 002 NFR-2, NFR-4: a full room
export const JOIN_MAX_MS = 10_000; // 002 NFR-2: median join target (5 s until Q14, 2026-12-05)
const STROKE_POINTS = 500;
const SEEDERS = 8;
const SEED_GAP_MS = 1000 / 16; // per seeder, under FR-27's 30 a second (002 D10)
const JOINS = 5;

async function main(base) {
  const { chromium } = await import("playwright-core");
  // The installed desktop Chrome; fails if it isn't installed (never downloads one).
  const args = process.env.MEASURE_CHROME_ARGS?.split(" ").filter(Boolean) ?? [];
  const browser = await chromium.launch({ channel: "chrome", headless: false, args });
  try {
    const url = roomLink(base);
    const { close, a, b } = await pair(browser, url);
    await cursorLatency("001 NFR-1", url, a, b);
    await close();
    await loads(browser, base);
    await strokeLatency(browser, base);
    await fullRoom(browser, base);
  } finally {
    await browser.close();
  }
}

// Runs in the page: what WebGL renders with (e.g. a GPU, SwiftShader, or none).
function webglRenderer() {
  const gl = document.createElement("canvas").getContext("webgl2") ?? document.createElement("canvas").getContext("webgl");
  if (!gl) return "no WebGL (CanvasKit draws on the CPU)";
  const ext = gl.getExtension("WEBGL_debug_renderer_info");
  return ext ? gl.getParameter(ext.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER);
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const roomId = () => randomBytes(16).toString("base64url");
const roomLink = (base, id = roomId()) => `${base.replace(/\/$/, "")}/${id}?measure`;

async function open(context, url) {
  const page = await context.newPage();
  const lines = [];
  page.on("console", (m) => {
    const l = parseLine(m.text());
    if (l) lines.push(l);
  });
  await page.goto(url);
  return { page, lines };
}

async function waitFor(lines, pred, timeoutMs) {
  for (const end = Date.now() + timeoutMs; ; await sleep(50)) {
    const l = lines.find(pred);
    if (l || Date.now() > end) return l;
  }
}

const status = (lines, timeoutMs) => waitFor(lines, (l) => l.kind === "status" && l.status !== "connecting", timeoutMs);

async function connected(tab) {
  const s = await status(tab.lines, 30_000);
  if (s?.status !== "connected") throw new Error(`tab not Connected: ${s?.status ?? "timeout"}`);
  return s;
}

const full = (lines, timeoutMs) =>
  waitFor(lines, (l) => l.kind === "board" && l.strokes === STROKES && l.points === STROKES * STROKE_POINTS, timeoutMs);

// Two Connected tabs on one link, each in its own context (window): with both in one
// window, bringing the sender to the front starves the receiver's frames (T9 probe).
async function pair(browser, url) {
  const contexts = [await browser.newContext(), await browser.newContext()];
  const a = await open(contexts[0], url);
  const b = await open(contexts[1], url);
  for (const tab of [a, b]) await connected(tab);
  return { close: () => Promise.all(contexts.map((c) => c.close())), a, b };
}

function latencyResult(label, url, what, sent, shown, movesMs) {
  const ms = matchLatencies(sent, shown);
  const p95 = ms.length ? percentile(ms, 95) : Infinity;
  const ok = ms.length >= 200 && p95 <= 250;
  console.log(`${label} ${url}`);
  console.log(`  ${what} matched: ${ms.length} (sent ${sent.length}, shown ${shown.length}); moves took ${(movesMs / 1000).toFixed(1)} s`);
  if (ms.length) console.log(`  p50 ${percentile(ms, 50).toFixed(1)} ms, p95 ${p95.toFixed(1)} ms, max ${Math.max(...ms).toFixed(1)} ms`);
  console.log(`  ${ok ? "PASS" : "FAIL"} (target: p95 <= 250 ms over >= 200 ${what})`);
  if (!ok) process.exitCode = 1;
}

// Spec 001 NFR-1 (and 002 NFR-4 in the full room): the sender's mouse moved
// along a line of distinct positions. The sender in front avoids the slow
// `mouse.move` seen in spec 001 T9 (002 D11).
async function cursorLatency(label, url, a, b) {
  await a.page.bringToFront();
  const t0 = performance.now();
  for (let i = 0; i < MOVES; i++) {
    await a.page.mouse.move(50 + i, 300);
    await a.page.waitForTimeout(MOVE_GAP_MS);
  }
  const movesMs = performance.now() - t0;
  await a.page.waitForTimeout(1000); // trailing update and its display
  const of = (tab, kind) => tab.lines.filter((l) => l.kind === kind);
  latencyResult(label, url, "updates", of(a, "sent"), of(b, "shown"), movesMs);
}

// Spec 001 NFR-2: each load in a new browser context (empty cache), timed from the
// navigation start to the first frame showing Connected.
async function loads(browser, base) {
  const times = [];
  console.log(`001 NFR-2 ${base}`);
  for (let i = 0; i < LOADS; i++) {
    const context = await browser.newContext();
    const tab = await open(context, roomLink(base));
    const s = await status(tab.lines, 30_000);
    const origin = await tab.page.evaluate(() => performance.timeOrigin);
    const ms = s?.status === "connected" ? s.t - origin : Infinity;
    times.push(ms);
    console.log(`  load ${i + 1}: ${s?.status === "connected" ? `${ms.toFixed(0)} ms` : `not Connected (${s?.status ?? "timeout"})`}`);
    await context.close();
  }
  const m = median(times);
  console.log(`  median ${m.toFixed(0)} ms: ${m <= 10_000 ? "PASS" : "FAIL"} (target: <= 10000 ms)`);
  if (m > 10_000) process.exitCode = 1;
}

// Spec 002 NFR-1: two tabs in a new room; one stroke drawn in the front tab,
// each recorded point matched by position to its display in the other (002 D11).
async function strokeLatency(browser, base) {
  const url = roomLink(base);
  const { close, a, b } = await pair(browser, url);
  await a.page.bringToFront();
  const t0 = performance.now();
  await a.page.mouse.move(50, 300);
  await a.page.mouse.down();
  for (let i = 1; i <= STROKE_MOVES; i++) {
    await a.page.mouse.move(50 + i, 300);
    await a.page.waitForTimeout(MOVE_GAP_MS);
  }
  await a.page.mouse.up();
  const movesMs = performance.now() - t0;
  await a.page.waitForTimeout(1000); // trailing sends and their display
  const of = (tab, kind) => tab.lines.filter((l) => l.kind === kind);
  latencyResult("002 NFR-1", url, "points", of(a, "point"), of(b, "point-shown"), movesMs);
  await close();
}

// A raw participant (Node's WebSocket, as check-deployed.mjs) that answers pings
// and counts the answers to its own starts.
async function seeder(wsUrl) {
  const ws = new WebSocket(wsUrl);
  const s = { ws, accepted: 0, refused: 0, closed: false, welcome: false, sent: 0 };
  ws.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.type === "ping") ws.send('{"type":"pong"}');
    else if (m.type === "welcome") s.welcome = true;
    else if (m.type === "accepted") s.accepted++;
    else if (m.type === "refused") s.refused++;
  };
  ws.onclose = () => (s.closed = true);
  for (const end = Date.now() + 10_000; !s.welcome; await sleep(10)) {
    if (s.closed || Date.now() > end) throw new Error(`002 seeding: no welcome on ${wsUrl}`);
  }
  return s;
}

// Fills a new room with STROKES strokes of STROKE_POINTS points over SEEDERS sockets,
// each sending at most one message every SEED_GAP_MS (never bunched: the gap follows each send).
async function seed(base, id) {
  const ws = new URL(base);
  ws.protocol = ws.protocol === "https:" ? "wss:" : "ws:";
  const wsUrl = new URL(`/ws/${id}`, ws).href;
  const seeders = [];
  for (let k = 0; k < SEEDERS; k++) seeders.push(await seeder(wsUrl));
  const t0 = performance.now();
  await Promise.all(
    seeders.map(async (s, k) => {
      const mine = [];
      for (let i = k; i < STROKES; i += SEEDERS) mine.push(...strokeMessages(i, STROKE_POINTS));
      for (const m of mine) {
        if (s.closed) break;
        s.ws.send(m);
        s.sent++;
        await sleep(SEED_GAP_MS);
      }
      s.strokes = Math.ceil((STROKES - k) / SEEDERS);
    }),
  );
  for (const end = Date.now() + 10_000; ; await sleep(50)) {
    const bad = seeders.findIndex((s) => s.closed || s.refused);
    if (bad >= 0) {
      const s = seeders[bad];
      throw new Error(`002 seeding: seeder ${bad} ${s.closed ? "was closed by the server (FR-27?)" : "got refused"} after ${s.sent} messages`);
    }
    if (seeders.every((s) => s.accepted === s.strokes)) break;
    if (Date.now() > end) throw new Error(`002 seeding: accepted ${seeders.map((s) => `${s.accepted}/${s.strokes}`).join(" ")}`);
  }
  const messages = seeders.reduce((n, s) => n + s.sent, 0);
  console.log(`002 seeding ${wsUrl}: ${STROKES} strokes of ${STROKE_POINTS} points, ${messages} messages over ${SEEDERS} sockets in ${((performance.now() - t0) / 1000).toFixed(1)} s`);
  return seeders;
}

// NFR-2 diagnosis: the same join over Node's WebSocket (no browser, nothing drawn), so
// the server and network alone: ms from open to welcome and to the last board message
// (a `start` and an `end` per stroke), and the longest gap between two board messages.
async function rawJoin(wsUrl) {
  const t0 = performance.now();
  const ws = new WebSocket(wsUrl);
  let open = null, welcome = null, last = null, msgs = 0, gap = 0;
  const done = new Promise((resolve, reject) => {
    ws.onopen = () => (open = performance.now() - t0);
    ws.onmessage = (e) => {
      const t = performance.now() - t0;
      if (e.data.startsWith('{"type":"ping"')) ws.send('{"type":"pong"}');
      else if (e.data.startsWith('{"type":"welcome"')) welcome = t;
      else if (e.data.startsWith('{"type":"start"') || e.data.startsWith('{"type":"end"')) {
        if (msgs++) gap = Math.max(gap, t - last);
        last = t;
        if (msgs === 2 * STROKES) resolve();
      }
    };
    ws.onclose = () => reject(new Error(`closed after ${msgs} board messages`));
  });
  try {
    await Promise.race([done, sleep(30_000).then(() => Promise.reject(new Error(`timeout after ${msgs} board messages`)))]);
    return `open ${open.toFixed(0)}, welcome ${welcome.toFixed(0)}, last board msg ${last.toFixed(0)} ms (${msgs}), longest gap ${gap.toFixed(0)} ms`;
  } catch (e) {
    return `failed: ${e.message}`;
  } finally {
    ws.onclose = null;
    ws.close(1000);
  }
}

// Spec 002 NFR-2 and NFR-4 in one seeded room (002 D10).
async function fullRoom(browser, base) {
  const id = roomId();
  const url = roomLink(base, id);
  const seeders = await seed(base, id);
  try {
    for (const s of seeders.slice(1)) s.ws.close(1000); // one stays, so the room exists
    // NFR-2: a tab joining the full room, from its Connected frame to the frame showing every point.
    const times = [];
    console.log(`002 NFR-2 ${url}`);
    const wsUrl = new URL(`/ws/${id}`, url.replace(/^http/, "ws")).href;
    for (let i = 0; i < JOINS; i++) {
      console.log(`  raw ${i + 1} (Node, no browser): ${await rawJoin(wsUrl)}`);
      const context = await browser.newContext();
      const tab = await open(context, url);
      const s = await status(tab.lines, 30_000);
      const f = s?.status === "connected" ? await full(tab.lines, 30_000) : null;
      const ms = f ? f.t - s.t : Infinity;
      times.push(ms);
      const last = tab.lines.findLast((l) => l.kind === "board");
      console.log(`  join ${i + 1}: ${f ? `${ms.toFixed(0)} ms` : `not shown (${s?.status ?? "timeout"}; last board line ${last ? `${last.strokes} strokes, ${last.points} points` : "none"})`}`);
      if (f) {
        await waitFor(tab.lines, (l) => l.kind === "join" && l.t >= f.t, 2000);
        const origin = await tab.page.evaluate(() => performance.timeOrigin);
        console.log(`    ${formatBreakdown(joinBreakdown(tab.lines, origin, f))}`);
      }
      if (i === 0) console.log(`    renderer: ${await tab.page.evaluate(webglRenderer)}`);
      await context.close();
    }
    const m = median(times);
    console.log(`  median ${m.toFixed(0)} ms: ${m <= JOIN_MAX_MS ? "PASS" : "FAIL"} (target: <= ${JOIN_MAX_MS} ms)`);
    if (m > JOIN_MAX_MS) process.exitCode = 1;

    // NFR-4: spec 001 NFR-1 with the full board, only the two measuring tabs in the room.
    const { close, a, b } = await pair(browser, url);
    for (const tab of [a, b]) if (!(await full(tab.lines, 30_000))) throw new Error("002 NFR-4: a tab never showed the full board");
    seeders[0].ws.close(1000);
    await sleep(1500); // the seeder's removal reaches both tabs
    await cursorLatency("002 NFR-4", url, a, b);
    await close();
  } finally {
    for (const s of seeders) s.ws.close();
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (!process.argv[2]) {
    console.error("usage: node tools/measure.mjs <base URL>");
    process.exit(2);
  }
  await main(process.argv[2]);
}
