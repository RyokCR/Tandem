// Same rule as isValidRoomId in lib/room_id.dart; both are checked against
// protocol/room-ids.json.
export const isValidRoomId = (s: string): boolean => /^[A-Za-z0-9_-]{22}$/.test(s);

export const MAX_MESSAGE_BYTES = 1024; // FR-16
export const MAX_POSITION = 100_000; // FR-16, range 0..MAX_POSITION inclusive
export const COLOR_COUNT = 10; // FR-4, FR-10: also the room's participant limit
export const RATE_WINDOW_MS = 1000; // FR-17
export const RATE_MAX_UPDATES = 30; // FR-17
export const PING_INTERVAL_MS = 10_000; // FR-15, FR-25: alarm period
export const STALE_MS = 15_000; // FR-15, FR-25
// Spec 002. Also written in Dart (quicktype emits no constants, plan P7).
export const MAX_STROKE_POINTS = 500; // FR-22, FR-25
export const MAX_STROKES = 500; // FR-26
export const STROKE_WIDTHS = [2, 4, 8]; // Definitions: stroke width, FR-25
// Spec 003. MAX_ERASE_STROKES is also written in Dart.
export const MAX_ERASE_STROKES = 10; // FR-12, FR-20
export const MAX_STROKE_ID = Number.MAX_SAFE_INTEGER; // FR-29: identities 0..MAX_STROKE_ID

export type StrokeMessage =
  | { type: "start"; color: number; width: number; points: number[] }
  | { type: "points"; points: number[] }
  | { type: "end" };
export type ClientMessage =
  | { type: "cursor"; x: number; y: number }
  | { type: "hide" }
  | { type: "pong" }
  | { type: "erase"; strokes: number[] }
  | StrokeMessage;

const isPosition = (v: unknown): v is number =>
  typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= MAX_POSITION;

// Flat [x0, y0, x1, y1, ...]: at least one point, every coordinate a position.
const isPoints = (v: unknown): v is number[] =>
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
    // Spec 003 FR-20: 1..10 distinct well-formed identities (1.0 counts as 1).
    const ids = m.strokes;
    if (keys !== "strokes,type" || !Array.isArray(ids)) return null;
    if (ids.length < 1 || ids.length > MAX_ERASE_STROKES || new Set(ids).size !== ids.length) return null;
    if (!ids.every((n) => Number.isInteger(n) && n >= 0 && n <= MAX_STROKE_ID)) return null;
    return { type: "erase", strokes: ids };
  }
  return null;
}

// Spec 002 FR-25, FR-26: what the room does with a parsed stroke message.
// drawingPoints: points of the sender's stroke in progress, null if none; strokes: in the room.
// Discard (FR-25) is checked before refuse (FR-26).
export function strokeDecision(
  s: { drawingPoints: number | null; strokes: number },
  m: StrokeMessage,
): "accept" | "discard" | "refuse" {
  if (m.type === "start") {
    if (s.drawingPoints !== null) return "discard";
    return s.strokes >= MAX_STROKES ? "refuse" : "accept";
  }
  if (s.drawingPoints === null) return "discard";
  if (m.type === "points" && s.drawingPoints + m.points.length / 2 > MAX_STROKE_POINTS) return "discard";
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

// Spec 004 plan D1: the join query. Keyless ("") is a 001–003 join.
export type Join = { tab: string; conn: number; seen: number } | { tab: null };

// Decimal 0..MAX_SAFE_INTEGER, no sign, no leading zero except "0" itself.
const isCount = (s: string | undefined): s is string =>
  s !== undefined && /^(0|[1-9][0-9]*)$/.test(s) && Number(s) <= Number.MAX_SAFE_INTEGER;

// FR-22, P10: exactly tab, conn and seen once each, undecoded; null for anything else.
export function parseJoin(search: string): Join | null {
  if (search === "") return { tab: null };
  if (!search.startsWith("?")) return null;
  const q = new Map<string, string>();
  for (const pair of search.slice(1).split("&")) {
    const [k, v = "", ...rest] = pair.split("=");
    if (rest.length > 0 || q.has(k)) return null;
    q.set(k, v);
  }
  const tab = q.get("tab"), conn = q.get("conn"), seen = q.get("seen");
  if (q.size !== 3 || tab === undefined || !isValidRoomId(tab) || !isCount(conn) || !isCount(seen)) return null;
  return { tab, conn: Number(conn), seen: Number(seen) };
}

// Plan D4: per tab key and room life, the answers to its starts and the stroke a removal last cut.
export const MAX_ANSWERS = 1000;
export const MAX_DEPARTED_TABS = 100;
// answers[i]: the answer to the tab's start number first + i (an identity, or null for refused).
export type TabLog = { first: number; answers: (number | null)[]; cut: { stroke: number; count: number } | null };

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
