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

export type ClientMessage = { type: "cursor"; x: number; y: number } | { type: "hide" } | { type: "pong" };

const isPosition = (v: unknown): v is number =>
  typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= MAX_POSITION;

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
  if ((m.type === "hide" || m.type === "pong") && keys === "type") return { type: m.type };
  return null;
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
