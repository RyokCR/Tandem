// Spec 001 NFR-1 and NFR-2 (001 plan D15), spec 002 NFR-1, NFR-2 and NFR-4
// (002 plan D10, D11), spec 003 NFR-1 and NFR-4 (003 plan D9, D11) and spec
// 004 NFR-1 and NFR-2 (004 plan D10, tab A's room sockets routed): drives
// the installed Chrome with playwright-core (downloads no browsers) against a
// base URL, reading the app's `?measure` console lines; seeds the full rooms
// over raw WebSockets. Exit 1 on any FAIL.
//   node tools/measure.mjs http://localhost:8787
// MEASURE_CHROME_ARGS (space-separated, e.g. "--disable-gpu") adds Chrome flags,
// to reproduce the runner's rendering locally (spec 002 T10 diagnosis).
// Spec 005 (005 plan D11): the raw sockets' joins state the server's version as v, learned from
// its answer to a join stating another. Spec 005 plan D14: NFR-1 and NFR-2 on a serpentine grid
// pressed with the Eraser; spec 003's run (NFR-5) and spec 004's trials (NFR-4) with the Stroke
// eraser; 5 more trials with the Eraser (NFR-6); the worst case of FR-23, recorded only.
// Spec 006 (006 plan Tools): spec 001 NFR-1 and NFR-2 and spec 002 NFR-2 and NFR-4 run in measurement rooms, which are
// never saved (FR-18): every join carries the secret of the environment's MEASURE_SECRET as a cookie, and a measurement
// whose room is not one, or ended meanwhile, FAILs and counts for nothing. Every other run uses saved rooms. Spec 006
// NFR-1 (a): a full saved room, joined 5 times after everyone left, then cut into the worst case, brought back and timed
// (that one recorded only). At the end, whatever failed, every room the run made is emptied (FR-17).
//   node tools/measure.mjs http://localhost:8787 [--runs 003,005] [--trials 2]   (local runs)
//   node tools/measure.mjs --full-before <file> <base URL>
//     NFR-1 (b), before a deploy's upload: draws 5 full rooms on the previous deploy and records them in <file>. Skipped
//     when that build saves nothing (its welcome has no wake). A failure is recorded and reported after the upload
//     (tasks 006, Open question 2). Always exits 0.
//   node tools/measure.mjs --full-after <file> <base URL>
//     NFR-1 (b), after it: times the first join of each, and empties them, whatever failed.
import { randomBytes } from "node:crypto";
import { readFile, writeFile } from "node:fs/promises";
import { pathToFileURL } from "node:url";

// `tandem:sent <t> <x> <y>`, `tandem:shown <t> <x> <y>`, `tandem:status <t> <name>`;
// spec 002: `tandem:point <t> <x> <y>`, `tandem:point-shown <t> <x> <y>`, `tandem:board <t> <strokes> <points>`;
// spec 003: `tandem:erase <t> <identity>`, `tandem:erased-shown <t> <identity>`;
// spec 005: `tandem:cut <t> <identity>`, `tandem:cut-shown <t> <identity>`, `tandem:status <t> updated`;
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
  if (["erase", "erased-shown", "cut", "cut-shown"].includes(kind) && rest.length === 1 && Number.isSafeInteger(nums[0]) && nums[0] >= 0) {
    return { kind, t: Number(t), identity: nums[0] };
  }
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

/** For each `erase` line, the time to the first `erased-shown` line with the same
 *  identity at or after it (003 NFR-1, NFR-4, D9); identities never shown are skipped. */
export function matchByStroke(from, to) {
  const out = [];
  for (const f of from) {
    const m = to.find((s) => s.t >= f.t && s.identity === f.identity);
    if (m) out.push(m.t - f.t);
  }
  return out; // ponytail: O(from × to), fine for a few hundred lines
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

const GRID_COLUMNS = 25;
const GRID_LEFT = 20;
const GRID_TOP = 20;
const GRID_CELL_W = 48;
const GRID_CELL_H = 32;

/** Centre of seeded grid stroke `i`'s cell: 25 x 20 cells of 48 x 32 px from
 *  board position (20, 20) (003 D9, D11). */
export function gridCenter(i) {
  return {
    x: GRID_LEFT + (i % GRID_COLUMNS) * GRID_CELL_W + GRID_CELL_W / 2,
    y: GRID_TOP + Math.floor(i / GRID_COLUMNS) * GRID_CELL_H + GRID_CELL_H / 2,
  };
}

/** Client messages of seeded grid stroke `i` (003 D9, D11): a 500-point
 *  elliptical spiral of 5 laps inside its 32 x 16 px box, so a Medium press at
 *  `gridCenter(i)` removes only this stroke. Same shape as 002's seeding:
 *  `start` with the first point, `points` of at most 10 points, `end`. */
export function gridStrokeMessages(i) {
  const { x: cx, y: cy } = gridCenter(i);
  const ps = [];
  for (let j = 0; j < STROKE_POINTS; j++) {
    const s = j / (STROKE_POINTS - 1);
    const theta = (2 * Math.PI * j) / 100;
    ps.push(
      round1(cx + (16 - 8 * s) * Math.cos(theta)),
      round1(cy + (8 - 4 * s) * Math.sin(theta)),
    );
  }
  const out = [JSON.stringify({ type: "start", color: i % 10, width: [2, 4, 8][i % 3], points: ps.slice(0, 2) })];
  for (let k = 2; k < ps.length; k += 20) out.push(JSON.stringify({ type: "points", points: ps.slice(k, k + 20) }));
  out.push('{"type":"end"}');
  return out;
}

// `start` with the first point, `points` of at most 10 points, `end`.
function strokeOf(i, ps) {
  const out = [JSON.stringify({ type: "start", color: i % 10, width: [2, 4, 8][i % 3], points: ps.slice(0, 2) })];
  for (let k = 2; k < ps.length; k += 20) out.push(JSON.stringify({ type: "points", points: ps.slice(k, k + 20) }));
  out.push('{"type":"end"}');
  return out;
}

const PASS_HALF = 22; // a serpentine pass runs from x - 22 to x + 22
const TURN_RADIUS = 2; // half-circles joining the passes, 4 px apart

/** Client messages of seeded serpentine stroke `i` (005 plan D14): in its grid
 *  cell (`gridCenter(i)`), 5 horizontal passes from x - 22 to x + 22 at
 *  y - 8, - 4, 0, 4, 8, alternately left to right and right to left, joined by
 *  half-circles of radius 2 px (about 245 px of line), 500 points evenly
 *  spaced along it, one decimal; colors 0..9 and widths 2, 4, 8 in turn. A
 *  Medium press at the centre cuts every pass, leaving 6 pieces. */
export function serpentineStrokeMessages(i) {
  const { x: cx, y: cy } = gridCenter(i);
  const passLength = 2 * PASS_HALF;
  const turnLength = Math.PI * TURN_RADIUS;
  const total = 5 * passLength + 4 * turnLength;
  const at = (s) => {
    for (let k = 0; ; k++) {
      const y = cy - 8 + 4 * k;
      const rightward = k % 2 === 0;
      if (s <= passLength || k === 4) {
        const d = Math.min(s, passLength);
        return [rightward ? cx - PASS_HALF + d : cx + PASS_HALF - d, y];
      }
      s -= passLength;
      if (s <= turnLength) {
        // From the top of the turn (angle -90 degrees) to its bottom (90), bulging outward.
        const a = s / TURN_RADIUS;
        const x0 = rightward ? cx + PASS_HALF : cx - PASS_HALF;
        return [x0 + (rightward ? 1 : -1) * TURN_RADIUS * Math.sin(a), y + TURN_RADIUS - TURN_RADIUS * Math.cos(a)];
      }
      s -= turnLength;
    }
  };
  const ps = [];
  for (let j = 0; j < STROKE_POINTS; j++) {
    const [x, y] = at((total * j) / (STROKE_POINTS - 1));
    ps.push(round1(x), round1(y));
  }
  return strokeOf(i, ps);
}

/** A stroke's line length (005 plan D3): from 0, segment by segment in point
 *  order, `sqrt(dx * dx + dy * dy)`, over flat [x, y, ...] points. */
export function lineLengthOf(points) {
  let total = 0;
  for (let k = 2; k + 1 < points.length; k += 2) {
    const dx = points[k] - points[k - 2], dy = points[k + 1] - points[k - 1];
    total += Math.sqrt(dx * dx + dy * dy);
  }
  return total;
}

// Every odd stretch (1, 3, ..., 999) erased: the canonical entry from stretch 1,
// bits 101010 in each character and 1010 in the last (005 plan Protocol).
const ODD_STRETCHES = `1:${"q".repeat(166)}o`;

/** The worst case's erase messages (005 FR-23, plan: Worst case): a removal of
 *  every odd stretch of each identity in [ids], so each stroke keeps 500
 *  pieces; 5 removals per message, each within 1024 bytes. */
export function worstCaseRemovals(ids) {
  const out = [];
  for (let k = 0; k < ids.length; k += 5) {
    const strokes = ids.slice(k, k + 5);
    out.push(JSON.stringify({ type: "erase", strokes, parts: strokes.map(() => ODD_STRETCHES) }));
  }
  return out;
}

/** Spec 004 NFR-1, NFR-2 (plan D10): one sample per trial, each within [limit]
 *  (a missing sample is Infinity). */
export function trialVerdict(samples, limit, trials) {
  return samples.length === trials && samples.every((s) => s <= limit);
}

export function median(values) {
  const v = [...values].sort((a, b) => a - b);
  const m = v.length >> 1;
  return v.length % 2 ? v[m] : (v[m - 1] + v[m]) / 2;
}

/** The cookie that makes a new room a measurement room (006 FR-18, D12), or null without a [secret]. Throws for a value
 *  that a cookie can't carry as it is, never showing it (P11). */
export function measureCookie(secret) {
  if (!secret) return null;
  if (!/^[A-Za-z0-9_-]{1,1024}$/.test(secret)) throw new Error("MEASURE_SECRET can only have letters, digits, - and _, at most 1024");
  return `measure=${secret}`;
}

/** Why a measurement in a measurement room fails, or null (006 FR-18, G7). [joins]: what each join of the run to that
 *  room found, in order: its welcome, or null when it got none. */
export function measurementRoomProblem(joins) {
  if (joins.length === 0) return "no join of the run reached the room";
  for (const [i, j] of joins.entries()) {
    if (j === null) return `join ${i + 1} of the run got no welcome: the room is gone`;
    if (j.measure !== true) return `join ${i + 1} of the run got a welcome without measure: it is not a measurement room`;
    if (j.life !== joins[0].life) return `join ${i + 1} of the run found another room life: the room had ended`;
  }
  return null;
}

/** 006 NFR-1: whether a join's board was read from storage. Its welcome's [wake] is another than the one [before]
 *  everyone left, or before the deploy: the server makes a new one only when it reads what is kept. */
export function readFromStorage(before, wake) {
  return Number.isFinite(before) && Number.isFinite(wake) && wake !== before;
}

/** 006 NFR-1: the median of 5 joins that count, those with evidence (`readFromStorage`). [joins]: { ms, before, wake };
 *  ms is Infinity when the board was never shown. */
export function savedJoinsVerdict(joins) {
  const ms = joins.filter((j) => readFromStorage(j.before, j.wake)).map((j) => j.ms);
  const m = ms.length === 0 ? Infinity : median(ms);
  return { counted: ms.length, median: m, ok: ms.length === JOINS && m <= JOIN_MAX_MS };
}

/** 006 NFR-1 (b): why the rooms that --full-before recorded can't be measured on [version], or null. */
export function fullRoomsProblem(before, version) {
  if (before.reason) return `the full rooms were not drawn before the upload (${before.reason})`;
  if (before.version === version) return `they were drawn on ${version}, the version running now: no deploy in between`;
  const rooms = before.rooms?.length ?? 0;
  return rooms === JOINS ? null : `${rooms} rooms were drawn before the upload, not ${JOINS}`;
}

/** Runs in every page before the app (002 D11, 2027-01-01). Chrome also gives a window the computer's real pointer, with no
 *  button held: between the tool's press and its release the app would take such a move, or the pointer leaving the
 *  window, as the release, and end the stroke there. Those don't reach the app; each logs [blocked]. Anything else passes,
 *  a real click in the window included. A new press or a reload starts again, if a release was never seen. */
export function blockStrayEvents(blocked, target = window) {
  let held = false;
  const on = (type, listener) => target.addEventListener(type, listener, true);
  on("pointerdown", (e) => (held = (e.buttons & 1) === 1));
  for (const type of ["pointerup", "pointercancel"]) on(type, () => (held = false));
  for (const type of ["pointermove", "pointerleave"]) {
    on(type, (e) => {
      if (!held || e.buttons & 1) return;
      e.stopImmediatePropagation();
      console.log(blocked);
    });
  }
}
const BLOCKED = "measure:blocked"; // counted here, not in the page, so a reload doesn't lose it

const MOVES = 600; // ~2 updates per 50 ms throttle slot, so about 300 shown
const MOVE_GAP_MS = 30;
const LOADS = 5;
const STROKE_MOVES = 300; // 002 NFR-1: one stroke of ~300 points, 1 px apart (under 500)
const STROKES = 500; // 002 NFR-2, NFR-4: a full room
export const JOIN_MAX_MS = 10_000; // 002 NFR-2: median join target (5 s until Q14, 2026-12-05)
const STROKE_POINTS = 500;
const SEEDERS = 8;
const SEED_GAP_MS = 1000 / 16; // per seeder, under FR-27's 30 a second (002 D10)
const JOINS = 5; // 002 NFR-2, 006 NFR-1
const LEFT_MS = 3000; // after the last one's close: the room has seen it (001 FR-14: within 2 s), so the next join reads storage

// Spec 005 D11: the version raw joins state (main learns it before the first run).
let VERSION = null;
const withV = (wsUrl, v = VERSION) => `${wsUrl}${wsUrl.includes("?") ? "&" : "?"}v=${v}`;

// Spec 006: every room the run makes, with what each of its joins found (G7). measure: it is to be a measurement room, so
// every join to it carries the secret; any other is a saved one.
const rooms = [];
const sockets = new Set(); // the raw ones still open
let COOKIE = null; // the secret's, or null without one
function newRoom(base, measure = false, id = roomId()) {
  const ws = new URL(`/ws/${id}`, base);
  ws.protocol = ws.protocol === "https:" ? "wss:" : "ws:";
  const room = { id, page: `${base.replace(/\/$/, "")}/${id}?measure`, ws: ws.href, measure, joins: [] };
  rooms.push(room);
  return room;
}

// A join over Node's WebSocket (no browser), which answers its pings. Keyed (spec 004), its welcome has the room life and
// the wake; the seeders of saved rooms are keyless, so a filled stroke writes one row (006 plan, Estimates).
// onMessage gets each message but the pings, as sent. Waits for the welcome.
async function rawJoin(room, { keyed = true, onMessage = () => {} } = {}) {
  const ws = new WebSocket(
    withV(keyed ? `${room.ws}?tab=${roomId()}&conn=0&seen=0` : room.ws),
    room.measure && COOKIE !== null ? { headers: { Cookie: COOKIE } } : undefined,
  );
  const t0 = performance.now();
  const c = { ws, welcome: null, closed: false, since: () => performance.now() - t0 };
  sockets.add(ws);
  let last = "nothing";
  ws.onmessage = (e) => {
    const data = String(e.data);
    if (data.startsWith('{"type":"ping"')) return ws.send('{"type":"pong"}');
    last = data.slice(0, 200);
    if (data.startsWith('{"type":"welcome"')) room.joins.push((c.welcome = JSON.parse(data)));
    onMessage(data, c);
  };
  ws.onclose = () => {
    c.closed = true;
    sockets.delete(ws);
  };
  for (const end = Date.now() + 10_000; c.welcome === null; await sleep(10)) {
    if (!c.closed && Date.now() < end) continue;
    ws.close();
    room.joins.push(null);
    throw new Error(`no welcome on ${room.ws} (${c.closed ? "closed" : "10 s"}; received ${last})`);
  }
  return c;
}

// A keyed raw join that has received the whole board, from welcome to ready, and is still in the room: how much came and
// when, in ms from the request.
async function rawBoard(room) {
  const b = { starts: [], msgs: 0, erases: 0, messages: 0, bytes: 0, welcomed: null, last: null, gap: 0, ready: null };
  const c = await rawJoin(room, {
    onMessage: (data, c) => {
      if (b.ready !== null) return;
      const t = c.since();
      b.messages++;
      b.bytes += Buffer.byteLength(data);
      if (data.startsWith('{"type":"start"') || data.startsWith('{"type":"end"')) {
        if (b.msgs++) b.gap = Math.max(b.gap, t - b.last);
        b.last = t;
        if (data.startsWith('{"type":"start"')) b.starts.push(data);
      } else if (data.startsWith('{"type":"erase"')) b.erases++;
      else if (data.startsWith('{"type":"welcome"')) b.welcomed = t;
      else if (data.startsWith('{"type":"ready"')) b.ready = t;
    },
  });
  for (const end = Date.now() + 60_000; b.ready === null; await sleep(10)) {
    if (!c.closed && Date.now() < end) continue;
    c.ws.close(1000);
    throw new Error(`${c.closed ? "closed" : "timeout"} after ${b.messages} messages of the board of ${room.ws}`);
  }
  return Object.assign(c, b, { ids: b.starts.map((m) => JSON.parse(m).stroke) });
}

// 006 FR-18: throws unless [room], if it is to be a measurement room, is one and has not ended; nothing measured in it
// counts otherwise. again: first joins it once more, since a room that ended shows only to a later join. Gives the
// evidence, for the results.
async function checkRoom(room, again = false) {
  if (!room.measure) return;
  if (again) await rawJoin(room).then((c) => c.ws.close(1000), () => {}); // no welcome is in room.joins too
  const problem = measurementRoomProblem(room.joins);
  if (problem === null) return `measurement room: measure and the same room life in all ${room.joins.length} welcomes of the run`;
  const ordinary = room.joins.some((j) => j !== null && j.measure !== true);
  const why = COOKIE === null ? "MEASURE_SECRET is not in the environment" : "the server has another MEASURE_SECRET or none, or someone else was there first";
  throw new Error(`${room.page}: ${problem}${ordinary ? ` (${why})` : ""}. None of its results count`);
}

// One measurement: what stops it is its FAIL, and the next ones still run.
async function attempt(browser, label, run) {
  try {
    await run();
  } catch (e) {
    report(label, e.message);
  } finally {
    closeRaw();
    for (const context of browser.contexts()) await quiet(context.close());
  }
}
const closeRaw = () => sockets.forEach((ws) => ws.close(1000));
function report(label, why) {
  console.log(`FAIL ${label}: ${String(why).split("\n")[0]}`);
  process.exitCode = 1;
}

// Spec 006 FR-17: erases everything in every room the run made, and checks that each shows an empty board once read from
// storage again (as check-deployed.mjs). After everything else, whatever failed.
async function emptyRooms() {
  if (rooms.length === 0) return;
  closeRaw();
  await sleep(LEFT_MS);
  let strokes = 0;
  const failures = [];
  const empty = async (room) => {
    let wake = null; // the last reading's: a board still in memory does not tell what is saved
    let found = null;
    for (let round = 0; ; round++) {
      const c = await rawBoard(room).catch((e) => e);
      if (c instanceof Error) {
        if (round === 3) throw c;
        await sleep(LEFT_MS); // one failed join doesn't leave a board behind
        continue;
      }
      const read = c.welcome.wake !== wake;
      wake = c.welcome.wake;
      found ??= c.ids.length;
      for (let i = 0; round < 3 && !c.closed && i < c.ids.length; i += 10, await sleep(SEED_GAP_MS)) {
        const some = c.ids.slice(i, i + 10); // 10 a message, under 30 messages a second
        c.ws.send(JSON.stringify({ type: "erase", strokes: some, parts: some.map(() => "") }));
      }
      c.ws.close(1000);
      if (c.welcome.measure === true || (c.ids.length === 0 && read)) return (strokes += found); // a measurement room is never saved
      if (round === 3) throw new Error(c.ids.length > 0 ? `${c.ids.length} strokes came back after 3 tries` : "never read from storage again");
      await sleep(LEFT_MS);
    }
  };
  await Promise.all(rooms.map((room) => empty(room).catch((e) => failures.push(`${room.id} (${e.message})`))));
  if (failures.length > 0) return report("006 FR-17", `${failures.length} of the ${rooms.length} rooms this run made could not be emptied; a saved board goes after 30 days: ${failures.join(", ")}`);
  console.log(`PASS 006 FR-17: each of the ${rooms.length} rooms this run made shows an empty board to a new join (${strokes} strokes erased)`);
}

// The server's version, from its answer to a join in a fresh room stating a version no deploy
// has (run ids are digits): outdated names it (a welcome would too).
async function learnVersion(base) {
  const ws = new URL(base);
  ws.protocol = ws.protocol === "https:" ? "wss:" : "ws:";
  const socket = new WebSocket(withV(new URL(`/ws/${roomId()}`, ws).href, "measure-probe"));
  try {
    const m = await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("version probe: no answer in 10 s")), 10_000);
      socket.onmessage = (e) => resolve(JSON.parse(e.data), clearTimeout(timer));
      socket.onerror = () => reject(new Error("version probe: cannot connect"), clearTimeout(timer));
    });
    if ((m.type !== "outdated" && m.type !== "welcome") || typeof m.version !== "string") throw new Error(`version probe got ${JSON.stringify(m)}`);
    return m.version;
  } finally {
    socket.close(1000);
  }
}

// The runs, in order; `--runs` picks some of them (local runs, 005 T9). 006: NFR-1 (a) and the worst case, in one room.
export const RUNS = ["001", "002", "003", "005", "004", "005-trials", "006"];

async function main(base, { runs = RUNS, trials = RECONNECT_TRIALS } = {}) {
  COOKIE = measureCookie(process.env.MEASURE_SECRET);
  VERSION = await learnVersion(base);
  console.log(`version ${VERSION} (learned from the server)`);
  try {
    await withBrowser(async (browser) => {
      const run = (label, measure) => attempt(browser, label, measure);
      if (runs.includes("001")) {
        await run("001 NFR-1", async () => {
          const room = newRoom(base, true);
          const { close, a, b } = await pair(browser, room);
          await checkRoom(room);
          await cursorLatency("001 NFR-1", room, a, b);
          await close();
        });
        await run("001 NFR-2", () => loads(browser, base));
      }
      if (runs.includes("002")) {
        await run("002 NFR-1", () => strokeLatency(browser, base));
        await run("002 NFR-2, NFR-4", () => fullRoom(browser, base));
      }
      if (runs.includes("003")) await run("003", () => eraseRun(browser, base, STROKE_ERASE_RUN));
      if (runs.includes("005")) await run("005", () => eraseRun(browser, base, CUT_RUN));
      if (runs.includes("004")) await run("004", () => reconnectRun(browser, base, "stroke", trials));
      if (runs.includes("005-trials")) await run("005 NFR-6", () => reconnectRun(browser, base, "eraser", trials));
      if (runs.includes("006")) await run("006 NFR-1 (a)", () => savedRoom(browser, base));
    });
  } finally {
    await emptyRooms(); // 006 FR-17
  }
}

// Runs [measure] in the installed desktop Chrome; fails if it isn't installed (never downloads one).
async function withBrowser(measure) {
  const { chromium } = await import("playwright-core");
  const args = process.env.MEASURE_CHROME_ARGS?.split(" ").filter(Boolean) ?? [];
  const browser = await chromium.launch({ channel: "chrome", headless: false, args });
  try {
    await measure(browser);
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

// A tab of [room] in [context]: with the secret's cookie in a measurement room, and what its joins found in room.joins.
async function open(context, room) {
  if (room.measure && COOKIE !== null) {
    const [name, value] = COOKIE.split("=");
    await context.addCookies([{ name, value, url: new URL(room.page).origin }]);
  }
  const page = await context.newPage();
  await page.addInitScript(blockStrayEvents, BLOCKED);
  const lines = [];
  const welcomes = []; // this tab's; more than one after a loss
  const tab = { page, lines, welcomes, blocked: 0 };
  page.on("websocket", (ws) =>
    ws.on("framereceived", ({ payload }) => {
      if (!String(payload).startsWith('{"type":"welcome"')) return;
      const welcome = JSON.parse(String(payload));
      welcomes.push(welcome);
      room.joins.push(welcome);
    }),
  );
  page.on("console", (m) => {
    if (m.text() === BLOCKED) tab.blocked++;
    const l = parseLine(m.text());
    if (l) lines.push(l);
  });
  await page.goto(room.page);
  return tab;
}

// How much the real pointer interfered while the tool drew or erased in [tabs]; only for information, never a verdict.
const printBlocked = (tabs) => console.log(`  real pointer events blocked while the button was held: ${tabs.reduce((n, t) => n + t.blocked, 0)}`);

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

// Spec 006: the welcome of a Connected tab's first join, which may reach this tool a little after its line; null in the
// room's joins if it never does.
async function welcomed(tab, room) {
  const welcome = await waitFor(tab.welcomes, () => true, 2000);
  if (!welcome) room.joins.push(null);
  return welcome;
}

// Two Connected tabs on one link, each in its own context (window): with both in one
// window, bringing the sender to the front starves the receiver's frames (T9 probe).
async function pair(browser, room) {
  const contexts = [await browser.newContext(), await browser.newContext()];
  const a = await open(contexts[0], room);
  const b = await open(contexts[1], room);
  for (const tab of [a, b]) {
    await connected(tab);
    await welcomed(tab, room);
  }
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
async function cursorLatency(label, room, a, b) {
  await a.page.bringToFront();
  const t0 = performance.now();
  for (let i = 0; i < MOVES; i++) {
    await a.page.mouse.move(50 + i, 300);
    await a.page.waitForTimeout(MOVE_GAP_MS);
  }
  const movesMs = performance.now() - t0;
  await a.page.waitForTimeout(1000); // trailing update and its display
  const evidence = await checkRoom(room, true);
  const of = (tab, kind) => tab.lines.filter((l) => l.kind === kind);
  latencyResult(label, room.page, "updates", of(a, "sent"), of(b, "shown"), movesMs);
  console.log(`  ${evidence}`);
}

// Spec 001 NFR-2: each load in a new browser context (empty cache), timed from the
// navigation start to the first frame showing Connected.
async function loads(browser, base) {
  const times = [];
  console.log(`001 NFR-2 ${base}`);
  for (let i = 0; i < LOADS; i++) {
    const context = await browser.newContext();
    const room = newRoom(base, true);
    const tab = await open(context, room);
    const s = await status(tab.lines, 30_000);
    let evidence;
    if (s?.status === "connected") {
      await welcomed(tab, room);
      evidence = await checkRoom(room, true);
    }
    const origin = await tab.page.evaluate(() => performance.timeOrigin);
    const ms = s?.status === "connected" ? s.t - origin : Infinity;
    times.push(ms);
    console.log(`  load ${i + 1}: ${s?.status === "connected" ? `${ms.toFixed(0)} ms; ${evidence}` : `not Connected (${s?.status ?? "timeout"})`}`);
    await context.close();
  }
  const m = median(times);
  console.log(`  median ${m.toFixed(0)} ms: ${m <= 10_000 ? "PASS" : "FAIL"} (target: <= 10000 ms)`);
  if (m > 10_000) process.exitCode = 1;
}

// Spec 002 NFR-1: two tabs in a new room; one stroke drawn in the front tab,
// each recorded point matched by position to its display in the other (002 D11).
async function strokeLatency(browser, base) {
  const room = newRoom(base);
  const { close, a, b } = await pair(browser, room);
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
  latencyResult("002 NFR-1", room.page, "points", of(a, "point"), of(b, "point-shown"), movesMs);
  printBlocked([a, b]);
  await close();
}

// A raw participant that counts the answers to its own starts. Keyless in a saved room (a row less for each stroke), keyed
// in a measurement room, where nothing is written and its welcome's room life is checked (006 FR-18).
async function seeder(room) {
  const s = await rawJoin(room, {
    keyed: room.measure,
    onMessage: (data) => {
      if (data.startsWith('{"type":"accepted"')) {
        s.accepted++;
        s.ids.push(JSON.parse(data).stroke);
      } else if (data.startsWith('{"type":"refused"')) s.refused++;
    },
  });
  return Object.assign(s, { accepted: 0, refused: 0, sent: 0, ids: [] });
}

// Fills a new room with STROKES strokes over SEEDERS sockets, each stroke's
// messages from [generator] (002's `strokeMessages` or 003's `gridStrokeMessages`),
// each socket sending at most one message every SEED_GAP_MS (never bunched: the
// gap follows each send). [label] starts the log line.
async function seed(room, label, generator) {
  const seeders = [];
  for (let k = 0; k < SEEDERS; k++) seeders.push(await seeder(room));
  await checkRoom(room); // before anything is drawn
  const t0 = performance.now();
  await Promise.all(
    seeders.map(async (s, k) => {
      const mine = [];
      for (let i = k; i < STROKES; i += SEEDERS) mine.push(...generator(i));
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
      throw new Error(`${label} seeding: seeder ${bad} ${s.closed ? "was closed by the server (FR-27?)" : "got refused"} after ${s.sent} messages`);
    }
    if (seeders.every((s) => s.accepted === s.strokes)) break;
    if (Date.now() > end) throw new Error(`${label} seeding: accepted ${seeders.map((s) => `${s.accepted}/${s.strokes}`).join(" ")}`);
  }
  const messages = seeders.reduce((n, s) => n + s.sent, 0);
  console.log(`${label} seeding ${room.ws}: ${STROKES} strokes of ${STROKE_POINTS} points, ${messages} messages over ${SEEDERS} sockets in ${((performance.now() - t0) / 1000).toFixed(1)} s`);
  return seeders;
}

// One join as spec 002 NFR-2 times it, and spec 006 NFR-1: a new context (empty cache), from its Connected frame to the
// frame showing every point, Infinity when that never came. Also the tab's welcome.
async function timedJoin(browser, room, n) {
  const context = await browser.newContext();
  const tab = await open(context, room);
  const s = await status(tab.lines, 30_000);
  const f = s?.status === "connected" ? await full(tab.lines, 30_000) : null;
  const ms = f ? f.t - s.t : Infinity;
  const last = tab.lines.findLast((l) => l.kind === "board");
  console.log(`  join ${n}: ${f ? `${ms.toFixed(0)} ms` : `not shown (${s?.status ?? "timeout"}; last board line ${last ? `${last.strokes} strokes, ${last.points} points` : "none"})`}`);
  if (f) await printBreakdown(tab, f);
  if (n === 1) console.log(`    renderer: ${await tab.page.evaluate(webglRenderer)}`);
  const welcome = s?.status === "connected" ? await welcomed(tab, room) : undefined;
  await context.close();
  return { ms, welcome };
}

async function printBreakdown(tab, f) {
  await waitFor(tab.lines, (l) => l.kind === "join" && l.t >= f.t, 2000);
  const origin = await tab.page.evaluate(() => performance.timeOrigin);
  console.log(`    ${formatBreakdown(joinBreakdown(tab.lines, origin, f))}`);
}

// Spec 002 NFR-2 and NFR-4 in one seeded room (002 D10), a measurement room (006 FR-18).
async function fullRoom(browser, base) {
  const room = newRoom(base, true);
  const seeders = await seed(room, "002", (i) => strokeMessages(i, STROKE_POINTS));
  for (const s of seeders.slice(1)) s.ws.close(1000); // one stays, so the room exists
  // NFR-2: a tab joining the full room, from its Connected frame to the frame showing every point.
  const times = [];
  console.log(`002 NFR-2 ${room.page}`);
  for (let i = 1; i <= JOINS; i++) {
    // NFR-2 diagnosis: the same join with no browser and nothing drawn, so the server and network alone.
    const raw = await rawBoard(room);
    raw.ws.close(1000);
    await checkRoom(room);
    console.log(`  raw ${i} (Node, no browser): welcome ${raw.welcomed.toFixed(0)}, last board msg ${raw.last.toFixed(0)} ms (${raw.msgs}), longest gap ${raw.gap.toFixed(0)} ms`);
    times.push((await timedJoin(browser, room, i)).ms);
  }
  console.log(`  ${await checkRoom(room, true)}`);
  const m = median(times);
  console.log(`  median ${m.toFixed(0)} ms: ${m <= JOIN_MAX_MS ? "PASS" : "FAIL"} (target: <= ${JOIN_MAX_MS} ms)`);
  if (m > JOIN_MAX_MS) process.exitCode = 1;

  // NFR-4: spec 001 NFR-1 with the full board, only the two measuring tabs in the room.
  const { close, a, b } = await pair(browser, room);
  for (const tab of [a, b]) if (!(await full(tab.lines, 30_000))) throw new Error("002 NFR-4: a tab never showed the full board");
  seeders[0].ws.close(1000);
  await sleep(1500); // the seeder's removal reaches both tabs
  await cursorLatency("002 NFR-4", room, a, b);
  await close();
}

// Spec 006 NFR-1: one join to a full saved room that nobody is in, with its evidence. [before]: the wake before everyone
// left, or before the deploy.
async function savedJoin(browser, room, n, before) {
  const { ms, welcome } = await timedJoin(browser, room, n);
  const wake = welcome?.wake;
  console.log(`    wake ${before} before, ${wake ?? "none"} now, on version ${welcome?.version ?? "unknown"}: ${readFromStorage(before, wake) ? "read from storage" : "no evidence of a reading, so it does not count"}`);
  return { ms, before, wake };
}

function savedJoinsResult(label, joins) {
  const { counted, median, ok } = savedJoinsVerdict(joins);
  console.log(`${label}: median ${median.toFixed(0)} ms of ${counted} joins read from storage: ${ok ? "PASS" : "FAIL"} (target: <= ${JOIN_MAX_MS} ms, the median of ${JOINS} that count)`);
  if (!ok) process.exitCode = 1;
}

// Fills a saved room (spec 002's shape) and checks that it is full; its wake, by which a later join shows that it read it.
async function drawFull(room, label) {
  await seed(room, label, (i) => strokeMessages(i, STROKE_POINTS));
  const c = await rawBoard(room);
  if (c.ids.length !== STROKES) throw new Error(`${label}: ${c.ids.length} strokes drawn, not ${STROKES}`);
  return c.welcome.wake;
}

// Spec 006 NFR-1 (a), then the worst case saved and brought back, in the same room (plan Tools).
async function savedRoom(browser, base) {
  const room = newRoom(base);
  let before = await drawFull(room, "006 NFR-1 (a)");
  closeRaw();
  console.log(`006 NFR-1 (a) ${room.page}`);
  const joins = [];
  for (let i = 1; i <= JOINS; i++) {
    await sleep(LEFT_MS);
    joins.push(await savedJoin(browser, room, i, before));
    before = joins.at(-1).wake ?? before;
  }
  savedJoinsResult("006 NFR-1 (a)", joins);
  await worstCase(browser, room).catch((e) => console.log(`006 worst case: not recorded (${e.message.split("\n")[0]})`));
}

// Spec 006 D13, before the upload: [file] gets { version, rooms: [{ id, wake }] }, { skipped }, or also a reason when they
// could not be drawn. The ids go in first, so that the rooms are emptied after the upload whatever happens here.
async function fullBefore(file, base) {
  let record = {};
  try {
    VERSION = await learnVersion(base);
    const full = Array.from({ length: JOINS }, () => newRoom(base));
    const first = await rawJoin(full[0]);
    first.ws.close(1000);
    if (first.welcome.wake === undefined) record = { skipped: `the previous deploy (${VERSION}) saves nothing: its welcome has no wake` };
    else {
      record = { version: VERSION, rooms: full.map(({ id }) => ({ id })) };
      await writeFile(file, JSON.stringify({ ...record, reason: "the drawing did not finish" }));
      // One after another: drawn all at once on a local server, seeders went over the 30 messages a second (002 FR-27).
      for (const [i, room] of full.entries()) {
        record.rooms[i].wake = await drawFull(room, `006 NFR-1 (b) room ${i + 1}`);
        closeRaw();
      }
    }
    console.log(record.skipped ?? `drew ${JOINS} full rooms before the upload, on ${VERSION}`);
  } catch (e) {
    record.reason = String(e.message).split("\n")[0];
    console.log(`could not draw the full rooms before the upload (${record.reason}); reported after it`);
  }
  closeRaw();
  await writeFile(file, JSON.stringify(record));
}

// Spec 006 D13, after the upload: NFR-1 (b), the first join of each room since the deploy, then every one is emptied.
async function fullAfter(file, base) {
  const label = "006 NFR-1 (b)";
  let before;
  try {
    before = JSON.parse(await readFile(file, "utf8"));
  } catch (e) {
    before = { reason: `no record of them in ${file}: ${e.code ?? e.message}` };
  }
  if (before.skipped) return console.log(`SKIP ${label}: ${before.skipped}`);
  const full = (before.rooms ?? []).map(({ id }) => newRoom(base, false, id));
  try {
    VERSION = await learnVersion(base);
    const problem = fullRoomsProblem(before, VERSION);
    if (problem !== null) return report(label, problem);
    console.log(`${label}: ${JOINS} rooms drawn on ${before.version}, joined first on ${VERSION}`);
    await withBrowser((browser) =>
      attempt(browser, label, async () => {
        const joins = [];
        for (const [i, room] of full.entries()) joins.push(await savedJoin(browser, room, i + 1, before.rooms[i].wake));
        savedJoinsResult(label, joins);
      }),
    );
  } catch (e) {
    report(label, e.message);
  } finally {
    await emptyRooms(); // FR-17
  }
}

const ERASE_PRESSES = 120; // 003 NFR-1, NFR-4: over at least 100 erased strokes (Q19)
const ERASE_GAP_MS = 150; // at least 100 ms between presses (NFR-1), plus log time
// The eraser control's centre in board coordinates: the 14th 40 px control of
// the toolbar at its 8 px inset (003 D8, Interface; T8). Spec 005 FR-25: the
// Stroke eraser control is the 15th, right after it.
export const ERASER_CONTROL = { x: 8 + 13 * 40 + 20, y: 8 + 20 };
export const STROKE_ERASER_CONTROL = { x: 8 + 14 * 40 + 20, y: 8 + 20 };

function eraseLatency(label, url, what, from, to, limit, [fromKind, toKind] = ["erase", "erased-shown"]) {
  const ms = matchByStroke(from, to);
  const p95 = ms.length ? percentile(ms, 95) : Infinity;
  const ok = ms.length >= 100 && p95 <= limit;
  console.log(`${label} ${url}`);
  console.log(`  ${what} matched: ${ms.length} (${fromKind} ${from.length}, ${toKind} ${to.length})`);
  if (ms.length) console.log(`  p50 ${percentile(ms, 50).toFixed(1)} ms, p95 ${p95.toFixed(1)} ms, max ${Math.max(...ms).toFixed(1)} ms`);
  console.log(`  ${ok ? "PASS" : "FAIL"} (target: p95 <= ${limit} ms over >= 100 ${what})`);
  if (!ok) process.exitCode = 1;
}

// Spec 003 NFR-1 and NFR-4 (plan D9, D11), kept for the Stroke eraser (spec 005
// NFR-5, plan D14): the spiral grid, each press removing one whole stroke.
const STROKE_ERASE_RUN = {
  label: "003",
  generator: gridStrokeMessages,
  control: STROKE_ERASER_CONTROL,
  controlName: "the Stroke eraser",
  logged: "erase",
  shown: "erased-shown",
  results: [
    ["003 NFR-1 (005 NFR-5, Stroke eraser)", "removals", 250],
    ["003 NFR-4 (005 NFR-5, Stroke eraser)", "own-board removals", 100],
  ],
};
// Spec 005 NFR-1 and NFR-2 (plan D14, Algorithm: measure 005): the serpentine
// grid, each Eraser press at Medium cutting one stroke into 6 pieces.
const CUT_RUN = {
  label: "005",
  generator: serpentineStrokeMessages,
  control: ERASER_CONTROL,
  controlName: "the Eraser",
  logged: "cut",
  shown: "cut-shown",
  results: [
    ["005 NFR-1", "cuts", 250],
    ["005 NFR-2", "own-board cuts", 100],
  ],
};

// A second 500 x 500 room whose strokes are separate grid cells (003 plan D9,
// D11, Q2(a); 005 plan D14). Joining the full grid room took 9.0 s here against
// 002's 1.5 s median (003 D11's twice-002 limit) on 2026-12-06, so by 003 Q2's
// answer the two tabs (their own windows) join the empty room first and receive
// the strokes as they are seeded; the seeders leave, then A selects [run]'s
// control and presses Medium at 120 cell centres in grid rows 3-7, at least
// 150 ms apart. Each press must log exactly one [run.logged] line (and no other
// erase or cut); the first result is the other tab's [run.shown], the second
// the erasing tab's.
async function eraseRun(browser, base, run) {
  const room = newRoom(base);
  const contexts = [await browser.newContext(), await browser.newContext()];
  let seeders = []; // the room's seeders; closed in the finally too on an early return
  const tabs = [];
  const fail = (msg) => {
    console.log(`FAIL ${run.label}: ${msg}`);
    process.exitCode = 1;
  };
  try {
    for (const name of ["A", "B"]) {
      const tab = await open(contexts[tabs.length], room);
      tabs.push(tab);
      const s = await status(tab.lines, 30_000);
      if (s?.status !== "connected") {
        fail(`tab ${name} ${s?.status ?? "timeout"} while joining the empty grid room`);
        return;
      }
    }
    seeders = await seed(room, run.label, run.generator);
    for (const s of seeders) s.ws.close(1000);
    await sleep(1500); // the seeders' leaves reach both tabs; only A and B remain
    for (const [name, tab] of [["A", tabs[0]], ["B", tabs[1]]]) {
      const f = await full(tab.lines, 30_000);
      if (!f) {
        const last = tab.lines.findLast((l) => l.kind === "board");
        fail(
          `tab ${name} did not show the seeded grid board within 30 s ` +
            `(last board line ${last ? `${last.strokes} strokes, ${last.points} points` : "none"})`,
        );
        return;
      }
    }
    const [a, b] = tabs;
    await a.page.bringToFront();

    // The board's offset from the window, from a known screen position's `sent` line.
    const before = a.lines.length;
    await a.page.mouse.move(300, 300);
    const sent = await waitFor(a.lines, (l, i) => i >= before && l.kind === "sent", 5000);
    if (!sent) {
      fail("no sent line after moving the mouse over the board, so the board offset is unknown");
      return;
    }
    const ox = 300 - sent.x;
    const oy = 300 - sent.y;

    await a.page.mouse.click(run.control.x + ox, run.control.y + oy); // selects the tool, Medium as on admission
    await sleep(200);
    const of = (kind) => a.lines.filter((l) => l.kind === kind);
    const targets = Array.from({ length: ERASE_PRESSES }, (_, k) => 3 * GRID_COLUMNS + k); // rows 3-7
    for (const i of targets) {
      const c = gridCenter(i);
      const n = { erase: of("erase").length, cut: of("cut").length };
      await a.page.mouse.click(c.x + ox, c.y + oy);
      await sleep(ERASE_GAP_MS);
      const got = { erase: of("erase").length - n.erase, cut: of("cut").length - n.cut };
      if (got[run.logged] !== 1 || got.erase + got.cut !== 1) {
        fail(`the press of ${run.controlName} on grid stroke ${i} (row ${Math.floor(i / GRID_COLUMNS)}) logged ${got.erase} erase and ${got.cut} cut lines, expected exactly 1 ${run.logged}`);
        return;
      }
    }
    await sleep(1500); // trailing shown lines
    const from = of(run.logged);
    for (const [[label, what, limit], tab] of [[run.results[0], b], [run.results[1], a]]) {
      eraseLatency(label, room.page, what, from, tab.lines.filter((l) => l.kind === run.shown), limit, [run.logged, run.shown]);
    }
  } finally {
    printBlocked(tabs);
    for (const s of seeders) s.ws.close();
    await Promise.all(contexts.map((c) => c.close()));
  }
}

export const RECONNECT_TRIALS = 5; // 004 NFR-1, NFR-2: each of 5 trials
export const CUT_MS = 60_000; // A's room connection cut for 60 s
export const RECONNECTED_MAX_MS = 15_000; // 004 NFR-1: Connected within 15 s of the restore
export const SYNCED_MAX_MS = 3000; // 004 NFR-2: shown on B within 3 s of A's Connected
const B_MOVES = 19; // B's stroke: the press and 19 moves, up to 20 points along y = 300
const A_MOVES = 99; // A's stroke while Reconnecting: the press and 99 moves, at most 100 points along y = 500
const RECONNECT_MOVE_GAP_MS = 25; // moves at least 20 ms apart (plan: measure 004)

// Spec 004 NFR-1 and NFR-2 (plan D10, Q22): per trial a fresh room; B draws one
// stroke; A, whose context routes its room sockets through this tool, joins at
// its first attempt; A's socket is closed both ways (the cut) and every new A
// socket is closed at once until the restore 60 s later; meanwhile A (in front)
// draws one stroke and erases B's with the Stroke eraser (spec 005 NFR-4).
// NFR-1 = A's Connected after the restore; NFR-2 = B's first frame with only
// A's stroke, all its points, after that.
// Spec 005 NFR-6 ([tool] "eraser", plan D14): the same trial, except that A,
// while cut, draws nothing and presses the middle of B's 190 px stroke with the
// Eraser (Medium), leaving two pieces; NFR-6 = B's first `cut-shown` of that
// stroke after A's Connected (A's Connected after the restore recorded only).
// Any other Reconnecting (A after the restore, B at any time) is printed as an
// unexpected loss with A's join addresses and the routed pings and pongs.
// [trials] below 5 (a local run) prints the figures without judging them.
async function reconnectRun(browser, base, tool, trials) {
  const nfr1 = [];
  const nfr2 = [];
  const losses = [];
  for (let k = 1; k <= trials; k++) {
    const r = await reconnectTrial(browser, base, k, tool).catch((e) => ({ error: e.message, nfr1: Infinity, nfr2: Infinity, losses: [] }));
    if (r.error) console.log(`  trial ${k}: FAIL setup: ${r.error}`);
    nfr1.push(r.nfr1);
    nfr2.push(r.nfr2);
    losses.push(...r.losses.map((l) => `trial ${k}: ${l}`));
  }
  const f = (v) => (Number.isFinite(v) ? v.toFixed(0) : "none");
  const results =
    tool === "stroke"
      ? [
          ["004 NFR-1", nfr1, RECONNECTED_MAX_MS, "Connected after the restore"],
          ["004 NFR-2 (Stroke eraser, 005 NFR-4)", nfr2, SYNCED_MAX_MS, "the other tab showing the stroke and the erase after Connected"],
        ]
      : [
          ["005 NFR-6 reconnect (record only)", nfr1, null, "Connected after the restore"],
          ["005 NFR-6", nfr2, SYNCED_MAX_MS, "the other tab showing the Eraser's cut after Connected"],
        ];
  for (const [label, samples, limit, what] of results) {
    console.log(`${label} ${base}`);
    console.log(`  ${what}: ${samples.map(f).join(", ")} ms`);
    if (limit === null) continue;
    if (trials !== RECONNECT_TRIALS) {
      console.log(`  not judged: ${trials} trials (the target needs ${RECONNECT_TRIALS}, each <= ${limit} ms)`);
      continue;
    }
    const ok = trialVerdict(samples, limit, RECONNECT_TRIALS);
    console.log(`  ${ok ? "PASS" : "FAIL"} (target: each of ${RECONNECT_TRIALS} trials <= ${limit} ms)`);
    if (!ok) process.exitCode = 1;
  }
  console.log(`  unexpected losses: ${losses.length === 0 ? "none" : losses.length}`);
  for (const l of losses) console.log(`    ${l}`);
}

const QUIET_BOARD_MS = 3000; // no board change for this long: the join has shown everything

// Spec 005 FR-23's worst case (005 plan: Worst case), saved and brought back (spec 006), record only: in the full room of
// NFR-1 (a), a removal of every odd stretch of each stroke (500 pieces each, 100 erase messages of 5); everyone leaves;
// the first tab to join again is timed from Connected to its last board change (none for 3 s), then a raw join counts
// the board's bytes. Never fails the run.
async function worstCase(browser, room) {
  await sleep(LEFT_MS);
  const eraser = await rawBoard(room);
  const removals = worstCaseRemovals(eraser.ids.sort((x, y) => x - y));
  for (const m of removals) {
    eraser.ws.send(m);
    await sleep(SEED_GAP_MS);
  }
  await sleep(1500); // the last removals are applied
  if (eraser.closed) throw new Error("the eraser was closed while sending the removals");
  eraser.ws.close(1000);
  await sleep(LEFT_MS);
  console.log(`006 worst case ${room.page} (record only)`);
  console.log(`  ${removals.length} erase messages of up to 5 removals, largest ${Math.max(...removals.map((m) => Buffer.byteLength(m)))} bytes`);
  const context = await browser.newContext();
  const tab = await open(context, room);
  const s = await status(tab.lines, 30_000);
  const f = s?.status === "connected" ? await full(tab.lines, 60_000) : null;
  let last = f;
  for (const end = Date.now() + 60_000; f && Date.now() < end; await sleep(200)) {
    last = tab.lines.findLast((l) => l.kind === "board");
    if (performance.timeOrigin + performance.now() - last.t > QUIET_BOARD_MS) break;
  }
  const wake = tab.welcomes[0]?.wake;
  console.log(`  first tab: ${f ? `${(last.t - s.t).toFixed(0)} ms from Connected to the last board change` : `not shown (${s?.status ?? "timeout"})`} (record only; the server answers a joining tab within 15 s)`);
  console.log(`    wake ${eraser.welcome.wake} before, ${wake ?? "none"} now: ${readFromStorage(eraser.welcome.wake, wake) ? "read from storage" : "no evidence of a reading"}`);
  if (f) await printBreakdown(tab, f);
  await context.close();
  await sleep(LEFT_MS);
  const raw = await rawBoard(room);
  raw.ws.close(1000);
  console.log(`  raw join, read again: ${raw.bytes} bytes in ${raw.messages} messages from welcome to ready (${raw.ids.length} strokes, ${raw.erases} erase), welcome ${raw.welcomed.toFixed(0)}, ready ${raw.ready.toFixed(0)} ms after the request`);
}

// A route's close() is a promise that may reject once the other side is gone.
const quiet = (p) => Promise.resolve(p).catch(() => {});

async function reconnectTrial(browser, base, k, tool) {
  const room = newRoom(base);
  const now = () => performance.timeOrigin + performance.now(); // the tabs' clock (Q22)
  const contexts = [];
  const tabs = [];
  try {
    console.log(`${tool === "stroke" ? "004" : "005 NFR-6"} trial ${k} ${room.page}`);
    contexts.push(await browser.newContext());
    const b = await open(contexts[0], room);
    tabs.push(b);
    await connected(b);
    await b.page.bringToFront();
    await b.page.mouse.move(100, 300);
    await b.page.mouse.down();
    for (let i = 1; i <= B_MOVES; i++) {
      await b.page.mouse.move(100 + 10 * i, 300);
      await b.page.waitForTimeout(RECONNECT_MOVE_GAP_MS);
    }
    await b.page.mouse.up();
    await sleep(300); // the last point's console line
    const bPoints = b.lines.filter((l) => l.kind === "point");
    // The app may record one point fewer than the moves (the first move after a press, seen since spec 002).
    if (bPoints.length < 2) throw new Error(`B's stroke has ${bPoints.length} points`);
    const ox = 100 - bPoints[0].x; // the board's offset in the window (same layout in both tabs)
    const oy = 300 - bPoints[0].y;

    // A's room sockets, proxied while not cut; their pings and pongs kept for the loss log.
    const sockets = [];
    let cut = false;
    contexts.push(await browser.newContext());
    await contexts[1].routeWebSocket(/\/ws\//, (ws) => {
      const q = new URL(ws.url()).searchParams;
      const s = { conn: q.get("conn"), seen: q.get("seen"), at: now(), cut, pings: [], pongs: [], closed: null };
      sockets.push(s);
      if (cut) return quiet(ws.close()); // as if the server could not be reached
      const server = ws.connectToServer();
      ws.onMessage((m) => {
        if (String(m).startsWith('{"type":"pong"')) s.pongs.push(now());
        server.send(m);
      });
      server.onMessage((m) => {
        if (String(m).startsWith('{"type":"ping"')) s.pings.push(now());
        ws.send(m);
      });
      ws.onClose(() => {
        s.closed ??= { by: "page", at: now() };
        quiet(server.close());
      });
      server.onClose(() => {
        s.closed ??= { by: "server", at: now() };
        quiet(ws.close());
      });
      s.close = () => {
        s.closed ??= { by: "cut", at: now() };
        quiet(ws.close());
        quiet(server.close());
      };
    });
    const a = await open(contexts[1], room);
    tabs.push(a);
    await connected(a);
    if (sockets.length !== 1 || sockets[0].conn !== "0") throw new Error(`A was not admitted at its first attempt (${sockets.length} attempts)`);
    if (!(await waitFor(a.lines, (l) => l.kind === "board" && l.strokes === 1 && l.points === bPoints.length, 10_000)))
      throw new Error("A does not show B's stroke");

    await a.page.bringToFront();
    cut = true;
    const cutAt = now();
    sockets[0].close();
    const rec = await waitFor(a.lines, (l) => l.kind === "status" && l.status === "reconnecting" && l.t >= cutAt, 5000);
    if (!rec) throw new Error("A did not show Reconnecting within 5 s of the cut");
    let aPoints = 0;
    if (tool === "stroke") {
      await a.page.mouse.move(100, 500);
      await a.page.mouse.down();
      for (let i = 1; i <= A_MOVES; i++) {
        await a.page.mouse.move(100 + 8 * i, 500);
        await a.page.waitForTimeout(RECONNECT_MOVE_GAP_MS);
      }
      await a.page.mouse.up();
      aPoints = a.lines.filter((l) => l.kind === "point" && l.t >= cutAt).length;
    }
    const control = tool === "stroke" ? STROKE_ERASER_CONTROL : ERASER_CONTROL;
    await a.page.mouse.click(control.x + ox, control.y + oy); // the Stroke eraser, or the Eraser (Medium)
    await sleep(200);
    await a.page.mouse.click(tool === "stroke" ? 150 : 100 + (10 * B_MOVES) / 2, 300); // on B's stroke; the Eraser at its middle
    await sleep(200);
    await a.page.mouse.click(control.x + ox, control.y + oy); // back to drawing
    await sleep(200);
    const removed = (kind) => a.lines.filter((l) => l.kind === kind && l.t >= cutAt).map((l) => l.identity);
    const erased = removed(tool === "stroke" ? "erase" : "cut");
    const other = removed(tool === "stroke" ? "cut" : "erase");
    const stillCut = a.lines.filter((l) => l.kind === "status" && l.t >= cutAt).every((l) => l.status === "reconnecting");
    if (tool === "stroke" && (aPoints < 2 || aPoints > A_MOVES + 1))
      throw new Error(`while cut A drew ${aPoints} points (expected 2 to ${A_MOVES + 1})`);
    if (erased.length !== 1 || other.length !== 0 || !stillCut)
      throw new Error(`while cut A's press logged ${tool === "stroke" ? "erase" : "cut"} ${JSON.stringify(erased)} and ${tool === "stroke" ? "cut" : "erase"} ${JSON.stringify(other)} (expected B's stroke once), statuses ${stillCut ? "Reconnecting" : "not only Reconnecting"}`);

    await sleep(cutAt + CUT_MS - now());
    cut = false;
    const restoreAt = now();
    const back = await waitFor(a.lines, (l) => l.kind === "status" && l.status === "connected" && l.t >= restoreAt, 60_000);
    const nfr1 = back ? back.t - restoreAt : Infinity;
    const synced =
      tool === "stroke"
        ? (l) => l.kind === "board" && l.strokes === 1 && l.points === aPoints && l.t >= back.t
        : (l) => l.kind === "cut-shown" && l.identity === erased[0] && l.t >= back.t;
    const shown = back ? await waitFor(b.lines, synced, 30_000) : null;
    const nfr2 = shown ? shown.t - back.t : Infinity;
    await sleep(1000); // a loss right after is still seen
    const attempts = sockets.filter((s) => s.cut).length;
    const f = (v) => (Number.isFinite(v) ? `${v.toFixed(0)} ms` : "never");
    console.log(
      `  A Reconnecting ${(rec.t - cutAt).toFixed(0)} ms after the cut; ${tool === "stroke" ? `drew ${aPoints} points and erased stroke ${erased[0]}` : `cut stroke ${erased[0]} with the Eraser`}; ${attempts} attempts closed while cut; ` +
        (tool === "stroke" ? `NFR-1 ${f(nfr1)}, NFR-2 ${f(nfr2)}` : `Connected ${f(nfr1)} after the restore, NFR-6 ${f(nfr2)}`),
    );

    // Unexpected losses: A Reconnecting after the restore, B Reconnecting at all.
    const rel = (t) => `${((t - restoreAt) / 1000).toFixed(1)} s`;
    const losses = [];
    for (const l of a.lines.filter((l) => l.kind === "status" && l.status === "reconnecting" && l !== rec)) {
      const before = sockets.filter((s) => !s.cut && s.at <= l.t).at(-1);
      const after = sockets.filter((s) => s.at > l.t).map((s) => `conn ${s.conn} seen ${s.seen}`);
      const ps = (ts) => (ts.length ? ts.slice(-2).map(rel).join(", ") : "none");
      losses.push(
        `A Reconnecting at ${rel(l.t)} from the restore` +
          (before ? ` on conn ${before.conn} (closed by ${before.closed?.by ?? "nobody"}${before.closed ? ` at ${rel(before.closed.at)}` : ""}; last pings ${ps(before.pings)}, last pongs ${ps(before.pongs)})` : "") +
          `; next joins ${after.join(", ") || "none"}`,
      );
    }
    for (const l of b.lines.filter((l) => l.kind === "status" && l.status === "reconnecting")) losses.push(`B Reconnecting at ${rel(l.t)} from the restore`);
    return { nfr1, nfr2, losses };
  } finally {
    printBlocked(tabs);
    await Promise.all(contexts.map((c) => c.close()));
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  // Local runs (005 T9): --runs picks runs from RUNS, --trials sets the trials of each kind.
  // --full-before and --full-after: spec 006 NFR-1 (b), from the deploy workflow.
  const args = process.argv.slice(2);
  const usage = () => {
    console.error(
      `usage: node tools/measure.mjs <base URL> [--runs ${RUNS.join(",")}] [--trials <n>]\n` +
        "       node tools/measure.mjs --full-before <file> <base URL>\n" +
        "       node tools/measure.mjs --full-after <file> <base URL>",
    );
    process.exit(2);
  };
  if (args[0] === "--full-before" || args[0] === "--full-after") {
    if (args.length !== 3) usage();
    if (args[0] === "--full-after") await fullAfter(args[1], args[2]);
    else await fullBefore(args[1], args[2]).catch((e) => console.log(`--full-before: ${e.message}`)); // it never stops a deploy
    process.exit();
  }
  const option = (name) => {
    const at = args.indexOf(name);
    return at < 0 ? undefined : args.splice(at, 2)[1] ?? "";
  };
  const runs = option("--runs")?.split(",");
  const trials = option("--trials");
  if (args.length !== 1 || runs?.some((r) => !RUNS.includes(r)) || (trials !== undefined && !/^[1-9][0-9]*$/.test(trials))) usage();
  await main(args[0], { runs, trials: trials === undefined ? undefined : Number(trials) });
}
