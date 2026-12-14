import { DurableObject } from "cloudflare:workers";
import {
  allowUpdate,
  isStale,
  isValidRoomId,
  logAnswer,
  MAX_DEPARTED_TABS,
  parseClientMessage,
  parseJoin,
  pickColor,
  PING_INTERVAL_MS,
  replayFrom,
  strokeDecision,
  type TabLog,
} from "./logic";
import type { Message } from "./protocol";

export type Participant = {
  color: number;
  lastSeenMs: number;
  cursorWindow: number[];
  strokeWindow: number[]; // 002 FR-27
  drawing: number | null; // identity of the stroke in progress
  tab: string | null; // spec 004: the tab key, null for a keyless join
  conn: number; // spec 004: the tab's attempt number (0 when keyless)
};
// In progress: points. Finished: json, its server `start` with every point (002 D5).
export type Stroke = { color: number; width: number; points: number[] | null; json: string | null };

// Skips a socket that is already closing, whose close event has not run yet.
const send = (ws: WebSocket, m: Message | string) => {
  if (ws.readyState === WebSocket.OPEN) ws.send(typeof m === "string" ? m : JSON.stringify(m));
};

// Spec 004 D3: 0..2^53-1, from 21 + 32 random bits.
const randomLife = () => {
  const [hi, lo] = crypto.getRandomValues(new Uint32Array(2));
  return (hi & 0x1fffff) * 2 ** 32 + lo;
};

// One instance per room ID (idFromName). Nothing is stored except the alarm, so a room
// ends with its last participant (FR-22). Participants use the standard WebSocket API, so
// the object stays in memory while any is connected (002 D2, reversing 001-D6).
export class Room extends DurableObject<Env> {
  // Current participants only: remove() deletes, so a socket's hide goes out once (D3).
  readonly participants = new Map<WebSocket, Participant>();
  // By identity, given in acceptance order and never reused while the room exists (002 D3,
  // 003 D2, D3); insertion order is stacking order. In memory only, cleared when the room
  // empties (002 FR-21).
  readonly strokes = new Map<number, Stroke>();
  nextStroke = 0;
  // Spec 004 (plan D3, D4): the room life's random name, and per tab key its answers and cut.
  // Both cleared when the room life ends.
  life: number | null = null;
  readonly tabs = new Map<string, TabLog>();

  private broadcast(from: WebSocket, m: Message) {
    for (const ws of this.participants.keys()) if (ws !== from) send(ws, m); // FR-11
  }

  async fetch(request: Request): Promise<Response> {
    const j = parseJoin(new URL(request.url).search)!; // checked by the entry
    const [client, server] = Object.values(new WebSocketPair());
    server.accept();
    // Spec 004 FR-22, P10: only this tab's connections started before this one (D2).
    const earlier = [...this.participants].filter(([, p]) => j.tab !== null && p.tab === j.tab && p.conn < j.conn).map(([ws]) => ws);
    const color = pickColor([...this.participants].filter(([ws]) => !earlier.includes(ws)).map(([, p]) => p.color));
    if (color === null) {
      // FR-4, D4: a plain socket, never a participant; its messages are never read.
      send(server, { type: "full" });
      server.close(1000, "full");
      return new Response(null, { status: 101, webSocket: client });
    }
    for (const ws of earlier) this.remove(ws, true); // before registering: their hide and end skip the new socket
    this.life ??= randomLife(); // a room life starts
    const tab = j.tab;
    this.participants.set(server, { color, lastSeenMs: Date.now(), cursorWindow: [], strokeWindow: [], drawing: null, tab, conn: tab === null ? 0 : j.conn }); // FR-24
    server.addEventListener("message", (e) => this.onMessage(server, e.data));
    server.addEventListener("close", () => this.remove(server)); // FR-14, FR-25
    server.addEventListener("error", () => this.remove(server));
    send(server, tab === null ? { type: "welcome", color } : { type: "welcome", color, life: this.life });
    let log: TabLog | undefined;
    if (tab !== null) {
      log = this.tabs.get(tab);
      if (!log) {
        log = { first: j.seen, answers: [], cut: null };
        this.tabs.set(tab, log);
        const live = new Set([...this.participants.values()].map((p) => p.tab));
        const departed = [...this.tabs.keys()].filter((t) => !live.has(t));
        // ponytail: keeps the logs of only MAX_DEPARTED_TABS tabs with no live connection (plan 004 Q1, a known
        // limit); a tab whose log is dropped resends its unanswered starts. Upgrade path: trim by ping/pong and drop
        // a log when its tab leaves the page (MEMORY.md, Known challenges).
        for (const t of departed.slice(0, Math.max(0, departed.length - MAX_DEPARTED_TABS))) this.tabs.delete(t);
      }
      for (const a of replayFrom(log, j.seen)) send(server, a === null ? { type: "refused" } : { type: "accepted", stroke: a }); // FR-13
    }
    // 002 FR-19: finished strokes as stored, strokes in progress as drawn so far.
    for (const [stroke, s] of this.strokes) {
      if (s.json === null) {
        send(server, { type: "start", stroke, color: s.color, width: s.width, points: s.points! });
      } else {
        send(server, s.json);
        send(server, { type: "end", stroke });
      }
    }
    if (log) send(server, log.cut ? { type: "ready", stroke: log.cut.stroke, count: log.cut.count } : { type: "ready" }); // D5
    if ((await this.ctx.storage.getAlarm()) === null) await this.ctx.storage.setAlarm(Date.now() + PING_INTERVAL_MS);
    return new Response(null, { status: 101, webSocket: client });
  }

  private onMessage(ws: WebSocket, raw: string | ArrayBuffer) {
    const p = this.participants.get(ws);
    const m = parseClientMessage(raw);
    if (!p || !m) return; // FR-16: discard, keep the socket open
    const now = Date.now();
    if (m.type === "pong") {
      p.lastSeenMs = now;
      return;
    }
    if (m.type === "erase") {
      const strokeWindow = allowUpdate(p.strokeWindow, now);
      if (!strokeWindow) return this.remove(ws); // 003 FR-21: not applied
      p.strokeWindow = strokeWindow;
      // 003 FR-17: names not on the board, or still in progress, are ignored.
      const gone = m.strokes.filter((id) => this.strokes.get(id)?.json != null);
      for (const id of gone) this.strokes.delete(id); // 003 FR-14, FR-15
      if (gone.length > 0) this.broadcast(ws, { type: "erase", strokes: gone }); // nothing back (FR-17)
      return;
    }
    if (m.type !== "cursor" && m.type !== "hide") {
      const drawingPoints = p.drawing === null ? null : this.strokes.get(p.drawing)!.points!.length / 2;
      const d = strokeDecision({ drawingPoints, strokes: this.strokes.size }, m); // 003 FR-18
      if (d === "discard") return; // 002 FR-25
      if (d === "refuse") {
        this.logAnswer(p, null);
        return send(ws, { type: "refused" }); // 002 FR-26
      }
      const strokeWindow = allowUpdate(p.strokeWindow, now);
      if (!strokeWindow) return this.remove(ws); // 002 FR-27, D6
      p.strokeWindow = strokeWindow;
      if (m.type === "start") {
        const stroke = this.nextStroke++; // 003 FR-29
        this.strokes.set(stroke, { color: m.color, width: m.width, points: [...m.points], json: null });
        p.drawing = stroke;
        this.logAnswer(p, stroke);
        send(ws, { type: "accepted", stroke });
        this.broadcast(ws, { type: "start", stroke, color: m.color, width: m.width, points: m.points });
      } else if (m.type === "points") {
        this.strokes.get(p.drawing!)!.points!.push(...m.points);
        this.broadcast(ws, { type: "points", stroke: p.drawing!, points: m.points });
      } else this.finish(ws, p);
      return;
    }
    const window = allowUpdate(p.cursorWindow, now);
    if (!window) return; // FR-17
    p.cursorWindow = window;
    this.broadcast(ws, m.type === "cursor" ? { type: "cursor", color: p.color, x: m.x, y: m.y } : { type: "hide", color: p.color });
  }

  // FR-15, FR-25 (D5)
  async alarm() {
    const now = Date.now();
    for (const [ws, p] of this.participants) {
      if (isStale(p.lastSeenMs, now)) this.remove(ws);
      else send(ws, { type: "ping" });
    }
    if (this.participants.size > 0) await this.ctx.storage.setAlarm(now + PING_INTERVAL_MS);
  }

  // Spec 004 FR-13 (D4): answers to a keyed participant's starts, in order.
  private logAnswer(p: Participant, answer: number | null) {
    const log = p.tab === null ? undefined : this.tabs.get(p.tab);
    if (log) this.tabs.set(p.tab!, logAnswer(log, answer));
  }

  // Idempotent: the hide goes out once, so a later reuse of the color is never hidden (D3).
  // keepLife: an earlier connection removed by its tab's join, which never ends the room life (spec 004 D2).
  private remove(ws: WebSocket, keepLife = false) {
    const p = this.participants.get(ws);
    if (!p) return;
    this.participants.delete(ws);
    try {
      ws.close(1000);
    } catch {
      // already closed (the runtime replies to a close frame itself at this compatibility_date)
    }
    if (p.drawing !== null) {
      // 002 FR-20: at its last accepted point; spec 004 FR-14: the cut, for the tab's ready.
      const log = p.tab === null ? undefined : this.tabs.get(p.tab);
      if (log) log.cut = { stroke: p.drawing, count: this.strokes.get(p.drawing)!.points!.length / 2 };
      this.finish(ws, p);
    }
    this.broadcast(ws, { type: "hide", color: p.color });
    if (this.participants.size === 0 && !keepLife) {
      this.strokes.clear(); // 002 FR-21, FR-22
      this.nextStroke = 0; // safe: no connection outlives the room (003 D2)
      this.tabs.clear(); // spec 004: the room life ends
      this.life = null;
    }
  }

  private finish(ws: WebSocket, p: Participant) {
    const stroke = p.drawing!;
    const s = this.strokes.get(stroke)!;
    s.json = JSON.stringify({ type: "start", stroke, color: s.color, width: s.width, points: s.points });
    s.points = null;
    p.drawing = null;
    this.broadcast(ws, { type: "end", stroke });
  }
}

export default {
  async fetch(request, env) {
    const path = new URL(request.url).pathname.match(/^\/ws\/(.*)$/);
    if (!path) return new Response("Not found", { status: 404 });
    if (!isValidRoomId(path[1])) return new Response("Invalid room ID", { status: 400 });
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket")
      return new Response("Expected a WebSocket upgrade", { status: 426 });
    if (parseJoin(new URL(request.url).search) === null) return new Response("Invalid join", { status: 400 }); // spec 004 FR-22
    return env.ROOMS.get(env.ROOMS.idFromName(path[1])).fetch(request); // FR-2, case-sensitive
  },
} satisfies ExportedHandler<Env>;
