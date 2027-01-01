// Spec 006, plan "Storage" and "Pure functions": what is kept for a room, as pure functions.
// Saved format 1 (MEMORY.md records each change of it, with its first build):
//   visit       {"here":<boolean>,"at":<ms>}; its shape never changes in a later format (D2)
//   room        {"format":1,"life":<number>,"version":"<deploy>"}
//   s<identity> {"l":<line length>,"r":"<erased parts, "" when none>","s":<the stroke's start>}
//   t<tab key>  {"first":…,"answers":[…],"cut":…,"left":<ms or null>,"restart":<boolean>}
import {
  encodeRuns,
  isCount,
  isPoints,
  isValidRoomId,
  isVersion,
  COLOR_COUNT,
  MAX_ANSWERS,
  MAX_DEPARTED_TABS,
  MAX_LINE_LENGTH,
  MAX_MARKS,
  MAX_STROKE_POINTS,
  MAX_STROKES,
  parseParts,
  partsFit,
  STROKE_WIDTHS,
  type TabLog,
} from "./logic";

export const FORMAT = 1; // FR-10, FR-29
export const DAY_MS = 24 * 60 * 60 * 1000;
export const BOARD_KEPT_MS = 30 * DAY_MS; // FR-12
export const RESTART_GRACE_MS = 10 * 60 * 1000; // FR-22
export const RETRY_MS = 60 * 1000; // FR-22, FR-25, FR-30: a retry at least this often

// here: someone is in the room since `at`; otherwise the last one left at `at`.
export type Visit = { here: boolean; at: number };
// As the room holds a finished stroke: json, its ready-to-send start; runs, [] when nothing is erased.
export type KeptStroke = { color: number; width: number; points: null; json: string; length: number; runs: number[] };
export type Kept = {
  strokes: Map<number, KeptStroke>; // in identity order, which is their stacking order (FR-5)
  records: Map<string, TabLog>;
  life: number;
  version: string;
  visit: Visit;
};

export const encodeVisit = (here: boolean, atMs: number): string => JSON.stringify({ here, at: atMs });

export const encodeRoom = (life: number, version: string): string => JSON.stringify({ format: FORMAT, life, version });

// json is embedded as it is, so a catch-up never encodes the points again (D16).
export const encodeStroke = (s: { json: string; length: number; runs: number[] }): string =>
  `{"l":${s.length},"r":"${s.runs.length > 0 ? encodeRuns(s.runs) : ""}","s":${s.json}}`;

// saved: false only for a stroke still being drawn. A save writes everything missed or nothing, so with this record
// every other stroke is saved, also one erased before it ever had a row (FR-22). One that is not saved is written
// as null, its cut too: to a returning tab it was never saved (FR-31).
export const encodeRecord = (log: TabLog, saved: (id: number) => boolean): string =>
  JSON.stringify({
    first: log.first,
    answers: log.answers.map((a) => (a !== null && saved(a) ? a : null)),
    cut: log.cut !== null && saved(log.cut.stroke) ? { stroke: log.cut.stroke, count: log.cut.count } : null,
    left: log.left,
    restart: log.restart,
  });

// Everything below that reads a kept value gives null for anything not exactly in the format (FR-29, P10).

const isWhole = (v: unknown): v is number => Number.isSafeInteger(v) && (v as number) >= 0;

// The object in `v` when it has exactly these fields (given in alphabetical order).
function fields(v: unknown, keys: string): Record<string, unknown> | null {
  if (typeof v !== "object" || v === null || Array.isArray(v)) return null;
  return Object.keys(v).sort().join(",") === keys ? (v as Record<string, unknown>) : null;
}

function parse(value: unknown): unknown {
  if (typeof value !== "string") return null;
  try {
    return JSON.parse(value);
  } catch {
    return null;
  }
}

export function readVisit(value: unknown): Visit | null {
  const v = fields(parse(value), "at,here");
  return v !== null && typeof v.here === "boolean" && isWhole(v.at) ? { here: v.here, at: v.at } : null;
}

function readRoom(value: unknown): { life: number; version: string } | null {
  const v = fields(parse(value), "format,life,version");
  if (v === null || v.format !== FORMAT || !isWhole(v.life) || typeof v.version !== "string" || !isVersion(v.version)) return null;
  return { life: v.life, version: v.version };
}

// What encodeStroke puts before the start. The start is cut out of the text, not encoded again (F12).
const STROKE_HEAD = /^\{"l":([0-9.e+-]+),"r":"([^"]*)","s":/;

function readStroke(id: number, value: unknown): KeptStroke | null {
  if (typeof value !== "string" || !value.endsWith("}")) return null;
  const head = STROKE_HEAD.exec(value);
  if (head === null) return null;
  const length = Number(head[1]);
  if (String(length) !== head[1] || !(length >= 0 && length <= MAX_LINE_LENGTH)) return null;
  const json = value.slice(head[0].length, -1);
  const s = fields(parse(json), "color,points,stroke,type,width");
  if (s === null || s.type !== "start" || s.stroke !== id) return null;
  if (!isWhole(s.color) || s.color >= COLOR_COUNT || !STROKE_WIDTHS.includes(s.width as number)) return null;
  if (!isPoints(s.points) || s.points.length > 2 * MAX_STROKE_POINTS) return null;
  let runs: number[] = [];
  if (head[2] !== "") {
    const parsed = parseParts(head[2]);
    if (parsed === null || !("runs" in parsed) || !partsFit(parsed.runs, length)) return null;
    runs = parsed.runs;
    if (encodeRuns(runs) !== head[2]) return null; // not in canonical form
    if (runs[0] === 0 && runs[1] === MAX_MARKS) return null; // no piece left: such a stroke is not kept (FR-4)
  }
  return { color: s.color, width: s.width as number, points: null, json, length, runs };
}

function readRecord(value: unknown): TabLog | null {
  const v = fields(parse(value), "answers,cut,first,left,restart");
  if (v === null) return null;
  const { first, answers, left, restart } = v;
  // Not isWhole: a tab may join with seen 2^53 - 1, and logAnswer then takes first to 2^53.
  if (!Number.isInteger(first) || (first as number) < 0) return null;
  if (!Array.isArray(answers) || answers.length > MAX_ANSWERS || !answers.every((a) => a === null || isWhole(a))) return null;
  if ((left !== null && !isWhole(left)) || typeof restart !== "boolean" || (restart && left === null)) return null;
  let cut: TabLog["cut"] = null;
  if (v.cut !== null) {
    const c = fields(v.cut, "count,stroke");
    if (c === null || !isWhole(c.stroke) || !isWhole(c.count) || c.count < 1 || c.count > MAX_STROKE_POINTS) return null;
    cut = { stroke: c.stroke, count: c.count };
  }
  return { first: first as number, answers, cut, left, restart };
}

// FR-1, FR-4 to FR-6, FR-10, FR-13, FR-29: everything kept, checked. One value that can't be read makes all of
// it unreadable. A stroke's row that is missing altogether is not noticed (plan, a known limit).
export function decodeKept(entries: Iterable<[string, unknown]>): Kept | "nothing" | "unreadable" {
  let room: ReturnType<typeof readRoom> = null;
  let visit: Visit | null = null;
  const strokes: [number, KeptStroke][] = [];
  const records = new Map<string, TabLog>();
  let any = false;
  for (const [key, value] of entries) {
    any = true;
    const rest = key.slice(1);
    if (key === "room") {
      if ((room = readRoom(value)) === null) return "unreadable";
    } else if (key === "visit") {
      if ((visit = readVisit(value)) === null) return "unreadable";
    } else if (key[0] === "s" && isCount(rest)) {
      const s = readStroke(Number(rest), value);
      if (s === null) return "unreadable";
      strokes.push([Number(rest), s]);
    } else if (key[0] === "t" && isValidRoomId(rest)) {
      const log = readRecord(value);
      if (log === null) return "unreadable";
      records.set(rest, log);
    } else return "unreadable";
  }
  if (!any) return "nothing";
  if (room === null || visit === null || strokes.length > MAX_STROKES) return "unreadable";
  strokes.sort((a, b) => a[0] - b[0]); // storage lists its keys as text
  return { strokes: new Map(strokes), records, ...room, visit };
}

// FR-24, D6: above every identity kept, in the records too (their strokes may be erased), and above those never
// written down, since no room starts 1000 strokes per ms.
export function firstIdentity(kept: Kept, nowMs: number): number {
  let next = nowMs * 1000;
  for (const id of kept.strokes.keys()) next = Math.max(next, id + 1);
  for (const { answers, cut } of kept.records.values()) {
    for (const id of answers) if (id !== null) next = Math.max(next, id + 1);
    if (cut !== null) next = Math.max(next, cut.stroke + 1);
  }
  return next;
}

// FR-22: what is kept says these tabs are in the room, but the room stopped: they left by a restart, now.
// Does not change `records`.
export const atRestart = (records: ReadonlyMap<string, TabLog>, nowMs: number): Map<string, TabLog> =>
  new Map([...records].map(([tab, log]) => [tab, log.left === null ? { ...log, left: nowMs, restart: true } : log]));

// FR-22: the records over the limits, longest gone first. here: the tabs in the room, which count toward nothing.
export function toDrop(records: ReadonlyMap<string, TabLog>, here: ReadonlySet<string>, nowMs: number): string[] {
  const gone: { tab: string; left: number; grace: boolean }[] = [];
  for (const [tab, { left, restart }] of records) {
    if (left !== null && !here.has(tab)) gone.push({ tab, left, grace: restart && nowMs - left < RESTART_GRACE_MS });
  }
  gone.sort((a, b) => a.left - b.left);
  let over = gone.filter((g) => !g.grace).length - MAX_DEPARTED_TABS;
  let graceOver = gone.filter((g) => g.grace).length - MAX_DEPARTED_TABS;
  return gone.filter((g) => (g.grace ? graceOver-- : over--) > 0).map((g) => g.tab);
}

// D14: the room's minute after 00:00 UTC, 5 to 59, from an FNV-1a hash of its object's ID.
export function slotMinute(objectId: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < objectId.length; i++) h = Math.imul(h ^ objectId.charCodeAt(i), 0x01000193);
  return 5 + ((h >>> 0) % 55);
}

// D14: the first 00:minute:00 UTC at or after nowMs (a UTC day is always DAY_MS long).
export function nextSlot(nowMs: number, minute: number): number {
  const slot = Math.floor(nowMs / DAY_MS) * DAY_MS + minute * 60 * 1000;
  return slot >= nowMs ? slot : slot + DAY_MS;
}

// nextMs: the alarm to set after acting, null for none. onFailureMs: the one to set instead when the action
// fails, null when no failure is planned for.
export type AlarmStep = { do: "nothing" | "delete" | "recordLeft" | "wipe"; nextMs: number | null; onFailureMs: number | null };

// D14, FR-12, FR-29, FR-30: the plan's table ("Server: alarm"), row by row. visit: null when it can't be read,
// "nothing" when nothing is kept.
export function alarmStep(visit: Visit | null | "nothing", occupied: boolean, nowMs: number, minute: number): AlarmStep {
  const next = nextSlot(nowMs + 1, minute); // + 1: an alarm that runs exactly at its slot must not set the same one
  if (visit === "nothing") return { do: "wipe", nextMs: null, onFailureMs: null };
  if (occupied || visit === null) return { do: "nothing", nextMs: next, onFailureMs: null };
  if (visit.here) return { do: "recordLeft", nextMs: nowMs + BOARD_KEPT_MS, onFailureMs: next };
  if (nowMs - visit.at < BOARD_KEPT_MS) return { do: "nothing", nextMs: nextSlot(visit.at + BOARD_KEPT_MS, minute), onFailureMs: null };
  return { do: "delete", nextMs: null, onFailureMs: next };
}
