// Same rule as isValidRoomId in lib/room_id.dart; both are checked against
// protocol/room-ids.json.
export const isValidRoomId = (s: string): boolean => /^[A-Za-z0-9_-]{22}$/.test(s);

export const MAX_MESSAGE_BYTES = 1024; // FR-16
export const MAX_POSITION = 100_000; // FR-16, range 0..MAX_POSITION inclusive
export const COLOR_COUNT = 10; // FR-4, FR-10: also the room's participant limit
export const RATE_WINDOW_MS = 1000; // FR-17
export const RATE_MAX_UPDATES = 30; // FR-17
export const PING_INTERVAL_MS = 10_000; // FR-15, FR-25: heartbeat period
export const STALE_MS = 15_000; // FR-15, FR-25
// Spec 002. Also written in Dart (quicktype emits no constants, plan P7).
export const MAX_STROKE_POINTS = 500; // FR-22, FR-25
export const MAX_STROKES = 500; // FR-26
export const STROKE_WIDTHS = [2, 4, 8]; // Definitions: stroke width, FR-25
// Spec 003. MAX_ERASE_STROKES is also written in Dart.
export const MAX_ERASE_STROKES = 10; // FR-12, FR-20
export const MAX_STROKE_ID = Number.MAX_SAFE_INTEGER; // FR-29: identities 0..MAX_STROKE_ID
// Spec 005. Also written in Dart (lib/stretches.dart), plan P7.
export const MAX_LINE_LENGTH = 10_000; // FR-30, FR-31: logical px of line per stroke
export const MAX_MARKS = 1000; // Definitions: cut marks 0..MAX_MARKS, stretch i between marks i and i + 1

export type StrokeMessage =
  | { type: "start"; color: number; width: number; points: number[] }
  | { type: "points"; points: number[] }
  | { type: "end" };
export type ClientMessage =
  | { type: "cursor"; x: number; y: number }
  | { type: "hide" }
  | { type: "pong" }
  | { type: "erase"; strokes: number[]; parts: string[] }
  | StrokeMessage;

const isPosition = (v: unknown): v is number =>
  typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= MAX_POSITION;

// Flat [x0, y0, x1, y1, ...]: at least one point, every coordinate a position.
export const isPoints = (v: unknown): v is number[] =>
  Array.isArray(v) && v.length > 0 && v.length % 2 === 0 && v.every(isPosition);

// FR-16: null for anything that is not exactly a valid client message.
export function parseClientMessage(raw: string | ArrayBuffer): ClientMessage | null {
  if (typeof raw !== "string") return null;
  if (new TextEncoder().encode(raw).length > MAX_MESSAGE_BYTES) return null;
  let v: unknown;
  try {
    v = JSON.parse(raw);
  } catch {
    return null;
  }
  if (typeof v !== "object" || v === null || Array.isArray(v)) return null;
  const m = v as Record<string, unknown>;
  const keys = Object.keys(m).sort().join(",");
  if (m.type === "cursor") {
    if (keys !== "type,x,y" || !isPosition(m.x) || !isPosition(m.y)) return null;
    return { type: "cursor", x: m.x, y: m.y };
  }
  if ((m.type === "hide" || m.type === "pong" || m.type === "end") && keys === "type") return { type: m.type };
  if (m.type === "start") {
    if (keys !== "color,points,type,width") return null;
    const { color, width, points } = m;
    if (!Number.isInteger(color) || (color as number) < 0 || (color as number) >= COLOR_COUNT) return null;
    if (!STROKE_WIDTHS.includes(width as number) || !isPoints(points) || points.length !== 2) return null;
    return { type: "start", color: color as number, width: width as number, points };
  }
  if (m.type === "points") {
    if (keys !== "points,type" || !isPoints(m.points)) return null;
    return { type: "points", points: m.points };
  }
  if (m.type === "erase") {
    // Spec 003 FR-20, spec 005 FR-22: 1..10 well-formed identities (1.0 counts as 1; one may
    // repeat), and parts of the same length, each a well-formed entry.
    const ids = m.strokes, parts = m.parts;
    if (keys !== "parts,strokes,type" || !Array.isArray(ids) || !Array.isArray(parts)) return null;
    if (ids.length < 1 || ids.length > MAX_ERASE_STROKES || parts.length !== ids.length) return null;
    if (!ids.every((n) => Number.isInteger(n) && n >= 0 && n <= MAX_STROKE_ID)) return null;
    if (!parts.every((e) => typeof e === "string" && parseParts(e) !== null)) return null;
    return { type: "erase", strokes: ids, parts };
  }
  return null;
}

// Spec 002 FR-25, FR-26: what the room does with a parsed stroke message.
// drawingPoints: points of the sender's stroke in progress, null if none; strokes: in the room.
// Spec 005 FR-31: drawingLength and drawingLast, the stroke in progress's line length so far
// and its last point; a points message taking the line past MAX_LINE_LENGTH is discarded
// (equal is accepted). Not checked when they are left out (spec 002's callers).
// Discard (FR-25) is checked before refuse (FR-26).
export function strokeDecision(
  s: { drawingPoints: number | null; strokes: number; drawingLength?: number; drawingLast?: [number, number] },
  m: StrokeMessage,
): "accept" | "discard" | "refuse" {
  if (m.type === "start") {
    if (s.drawingPoints !== null) return "discard";
    return s.strokes >= MAX_STROKES ? "refuse" : "accept";
  }
  if (s.drawingPoints === null) return "discard";
  if (m.type === "points") {
    if (s.drawingPoints + m.points.length / 2 > MAX_STROKE_POINTS) return "discard";
    if (s.drawingLength !== undefined && s.drawingLast !== undefined) {
      const [x, y] = s.drawingLast;
      if (addLength(s.drawingLength, x, y, m.points) > MAX_LINE_LENGTH) return "discard";
    }
  }
  return "accept";
}

// FR-4, FR-10: lowest free color; null when all are taken (room full).
export function pickColor(used: number[]): number | null {
  for (let c = 0; c < COLOR_COUNT; c++) if (!used.includes(c)) return c;
  return null;
}

// FR-17: sliding window of forwarded-update timestamps. Returns the new window with
// nowMs added, or null if the update must be discarded. Does not change `window`.
export function allowUpdate(window: number[], nowMs: number): number[] | null {
  const kept = window.filter((t) => t >= nowMs - RATE_WINDOW_MS);
  return kept.length >= RATE_MAX_UPDATES ? null : [...kept, nowMs];
}

// FR-15, FR-25
export const isStale = (lastSeenMs: number, nowMs: number): boolean => nowMs - lastSeenMs > STALE_MS;

// Spec 004 plan D1, spec 005 plan D7: the join query. Keyless (only v) is a 001–003 join; v is
// the tab's version, in every join. Spec 006 FR-31: wake, the one of the tab's last full connection,
// 0 when it had none.
export type Join = { tab: string; conn: number; seen: number; wake: number; v: string } | { tab: null; v: string };

// Spec 005 FR-32: 1 to 64 characters of A-Z a-z 0-9 - _.
export const isVersion = (s: string | undefined): s is string => s !== undefined && /^[A-Za-z0-9_-]{1,64}$/.test(s);

// Decimal 0..MAX_SAFE_INTEGER, no sign, no leading zero except "0" itself.
export const isCount = (s: string | undefined): s is string =>
  s !== undefined && /^(0|[1-9][0-9]*)$/.test(s) && Number(s) <= Number.MAX_SAFE_INTEGER;

// FR-22, P10: exactly v, or exactly tab, conn, seen and v, with or without wake (0 when absent: a
// spec 005 tab must get outdated, not an error; spec 006 D10), once each, undecoded; null for
// anything else, an empty query included (spec 005 FR-32).
export function parseJoin(search: string): Join | null {
  if (!search.startsWith("?")) return null;
  const q = new Map<string, string>();
  for (const pair of search.slice(1).split("&")) {
    const [k, v = "", ...rest] = pair.split("=");
    if (rest.length > 0 || q.has(k)) return null;
    q.set(k, v);
  }
  const v = q.get("v");
  if (!isVersion(v)) return null;
  if (q.size === 1) return { tab: null, v };
  const tab = q.get("tab"), conn = q.get("conn"), seen = q.get("seen"), wake = q.get("wake") ?? "0";
  if (q.size !== (q.has("wake") ? 5 : 4) || tab === undefined || !isValidRoomId(tab)) return null;
  if (!isCount(conn) || !isCount(seen) || !isCount(wake)) return null;
  return { tab, conn: Number(conn), seen: Number(seen), wake: Number(wake), v };
}

// Plan D4: per tab key and room life, the answers to its starts and the stroke a removal last cut.
export const MAX_ANSWERS = 1000;
export const MAX_DEPARTED_TABS = 100;
// answers[i]: the answer to the tab's start number first + i (an identity, or null for refused).
// Spec 006 FR-22: left, when the tab left (ms), null while it is in the room; restart, true if it left by a restart.
export type TabLog = {
  first: number;
  answers: (number | null)[];
  cut: { stroke: number; count: number } | null;
  left: number | null;
  restart: boolean;
};

// FR-13. Does not change `log`.
export function logAnswer(log: TabLog, answer: number | null): TabLog {
  const answers = [...log.answers, answer];
  // ponytail: keeps only the last MAX_ANSWERS answers (plan 004 Q1, a known limit); a tab that missed
  // more resends its unanswered starts. Upgrade path: trim the logs by ping/pong (MEMORY.md, Known challenges).
  if (answers.length > MAX_ANSWERS) return { ...log, first: log.first + 1, answers: answers.slice(1) };
  return { ...log, answers };
}

// FR-13, FR-23: the answers numbered `seen` and up that the log still holds, in order.
export const replayFrom = (log: TabLog, seen: number): (number | null)[] =>
  log.answers.slice(Math.max(seen, log.first) - log.first);

// Spec 006 FR-22, FR-31, plan Q13: the log as if logAnswer(log, null) had run until its next start is number `seen`,
// worked out directly, so a client's `seen` never makes it build more than MAX_ANSWERS entries (P10). The same log when
// it already reaches `seen`. Does not change `log`.
export function padAnswers(log: TabLog, seen: number): TabLog {
  if (seen <= log.first + log.answers.length) return log;
  const first = Math.max(log.first, seen - MAX_ANSWERS);
  const answers = log.answers.slice(first - log.first);
  return { ...log, first, answers: [...answers, ...Array<null>(seen - first - answers.length).fill(null)] };
}

// Spec 006 FR-31, for ready: under which identity each start the log holds was saved, -1 if it was not.
export const savedAnswers = (log: TabLog): { first: number; saved: number[] } => ({
  first: log.first,
  saved: log.answers.map((a) => a ?? -1),
});

// Spec 005 plan D3, FR-31: `total` plus the length of the line from (lastX, lastY) through
// `points` (flat [x0, y0, ...]), segment by segment in order, each sqrt(dx*dx + dy*dy). Never
// Math.hypot: lib/stretches.dart sums the same way, so both get the same bits
// (protocol/cases.json).
export function addLength(total: number, lastX: number, lastY: number, points: number[]): number {
  let x = lastX, y = lastY;
  for (let i = 0; i + 1 < points.length; i += 2) {
    const dx = points[i] - x, dy = points[i + 1] - y;
    total += Math.sqrt(dx * dx + dy * dy);
    x = points[i];
    y = points[i + 1];
  }
  return total;
}

// Plan Protocol: one entry of an erase message's `parts`. "" is the whole stroke; "<s>:<d>" a
// window of stretch bits (base64url, 6 bits a character, most significant first, from stretch s).
const PARTS_ENTRY = /^(|(0|[1-9][0-9]{0,2}):[A-Za-z0-9_-]{1,167})$/;
const BASE64URL = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

// Runs: sorted cut marks [i0, j0, i1, j1, ...], each run i < j the erased part from mark i to
// mark j, no two runs overlapping or meeting.

// FR-22: null if not well-formed. The runs may be empty or reach past mark MAX_MARKS; whether
// they can be a part of a stroke is partsFit's question (FR-12).
export function parseParts(entry: string): { whole: true } | { runs: number[] } | null {
  if (!PARTS_ENTRY.test(entry)) return null;
  if (entry === "") return { whole: true };
  const colon = entry.indexOf(":");
  const s = Number(entry.slice(0, colon));
  const d = entry.slice(colon + 1);
  const runs: number[] = [];
  for (let k = 0; k < d.length; k++) {
    const bits = BASE64URL.indexOf(d[k]);
    for (let b = 0; b < 6; b++) {
      if ((bits & (32 >> b)) === 0) continue;
      const stretch = s + 6 * k + b;
      if (runs.length > 0 && runs[runs.length - 1] === stretch) runs[runs.length - 1] = stretch + 1;
      else runs.push(stretch, stretch + 1);
    }
  }
  return { runs };
}

// FR-12: the runs can be a part of a stroke of line length `length`: at least one stretch, none
// beyond the last cut mark, and a line to erase.
export const partsFit = (runs: number[], length: number): boolean =>
  runs.length > 0 && runs[runs.length - 1] <= MAX_MARKS && length > 0;

// FR-9, FR-23, P3: the erased parts of both; meeting runs are one. The same in any order and
// when repeated. Does not change its arguments.
export function unionRuns(a: number[], b: number[]): number[] {
  const pairs: [number, number][] = [];
  for (const r of [a, b]) for (let k = 0; k + 1 < r.length; k += 2) pairs.push([r[k], r[k + 1]]);
  pairs.sort((x, y) => x[0] - y[0]);
  const out: number[] = [];
  for (const [i, j] of pairs) {
    if (out.length > 0 && i <= out[out.length - 1]) out[out.length - 1] = Math.max(out[out.length - 1], j);
    else out.push(i, j);
  }
  return out;
}

// FR-10: the canonical entry for non-empty runs within the marks: s is the first erased stretch
// and the last character holds the last one. ("" would mean the whole stroke, so never call it
// with no runs.)
export function encodeRuns(runs: number[]): string {
  const s = runs[0];
  const chars = new Array<number>(Math.floor((runs[runs.length - 1] - 1 - s) / 6) + 1).fill(0);
  for (let k = 0; k + 1 < runs.length; k += 2) {
    for (let stretch = runs[k]; stretch < runs[k + 1]; stretch++) {
      const o = stretch - s;
      chars[Math.floor(o / 6)] |= 32 >> o % 6;
    }
  }
  return `${s}:${chars.map((c) => BASE64URL[c]).join("")}`;
}
