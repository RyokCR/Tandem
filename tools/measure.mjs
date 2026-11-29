// NFR-1 and NFR-2 measurements (plan D15): drives the installed Chrome with
// playwright-core (downloads no browsers) against a base URL, reading the
// app's `?measure` console lines.
//   node tools/measure.mjs http://localhost:8787
import { randomBytes } from "node:crypto";
import { pathToFileURL } from "node:url";

// `tandem:sent <t> <x> <y>`, `tandem:shown <t> <x> <y>`, `tandem:status <t> <name>`;
// t = performance.timeOrigin + performance.now() in the tab, in ms.
export function parseLine(text) {
  const [head, t, ...rest] = text.split(" ");
  const kind = head.startsWith("tandem:") ? head.slice(7) : null;
  if (!Number.isFinite(Number(t))) return null;
  if ((kind === "sent" || kind === "shown") && rest.length === 2) {
    const [x, y] = rest.map(Number);
    if (Number.isFinite(x) && Number.isFinite(y)) return { kind, t: Number(t), x, y };
  }
  if (kind === "status" && rest.length === 1) return { kind, t: Number(t), status: rest[0] };
  return null;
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

export function median(values) {
  const v = [...values].sort((a, b) => a - b);
  const m = v.length >> 1;
  return v.length % 2 ? v[m] : (v[m - 1] + v[m]) / 2;
}

const MOVES = 600; // ~2 updates per 50 ms throttle slot, so about 300 shown
const MOVE_GAP_MS = 30;
const LOADS = 5;

async function main(base) {
  const { chromium } = await import("playwright-core");
  // The installed desktop Chrome; fails if it isn't installed (never downloads one).
  const browser = await chromium.launch({ channel: "chrome", headless: false });
  try {
    await latency(browser, base);
    await loads(browser, base);
  } finally {
    await browser.close();
  }
}

const roomLink = (base) => `${base.replace(/\/$/, "")}/${randomBytes(16).toString("base64url")}?measure`;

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

async function status(lines, timeoutMs) {
  const end = Date.now() + timeoutMs;
  for (;;) {
    const s = lines.find((l) => l.kind === "status" && l.status !== "connecting");
    if (s || Date.now() > end) return s;
    await new Promise((r) => setTimeout(r, 50));
  }
}

// NFR-1: two tabs in a new room (only the measuring tabs), the sender's mouse
// moved along a line of distinct positions.
async function latency(browser, base) {
  const context = await browser.newContext();
  const url = roomLink(base);
  const a = await open(context, url);
  const b = await open(context, url);
  for (const tab of [a, b]) {
    const s = await status(tab.lines, 30_000);
    if (s?.status !== "connected") throw new Error(`tab not Connected: ${s?.status ?? "timeout"}`);
  }
  for (let i = 0; i < MOVES; i++) {
    await a.page.mouse.move(50 + i, 300);
    await a.page.waitForTimeout(MOVE_GAP_MS);
  }
  await a.page.waitForTimeout(1000); // trailing update and its display
  const ms = matchLatencies(
    a.lines.filter((l) => l.kind === "sent"),
    b.lines.filter((l) => l.kind === "shown"),
  );
  const p95 = percentile(ms, 95);
  const ok = ms.length >= 200 && p95 <= 250;
  console.log(`NFR-1 ${url}`);
  console.log(`  updates matched: ${ms.length} (sent ${a.lines.filter((l) => l.kind === "sent").length}, shown ${b.lines.filter((l) => l.kind === "shown").length})`);
  console.log(`  p50 ${percentile(ms, 50).toFixed(1)} ms, p95 ${p95.toFixed(1)} ms, max ${Math.max(...ms).toFixed(1)} ms`);
  console.log(`  ${ok ? "PASS" : "FAIL"} (target: p95 <= 250 ms over >= 200 updates)`);
  if (!ok) process.exitCode = 1;
  await context.close();
}

// NFR-2: each load in a new browser context (empty cache), timed from the
// navigation start to the first frame showing Connected.
async function loads(browser, base) {
  const times = [];
  console.log(`NFR-2 ${base}`);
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

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (!process.argv[2]) {
    console.error("usage: node tools/measure.mjs <base URL>");
    process.exit(2);
  }
  await main(process.argv[2]);
}
