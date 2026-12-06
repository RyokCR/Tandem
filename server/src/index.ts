import { DurableObject } from "cloudflare:workers";
import { allowUpdate, isStale, isValidRoomId, parseClientMessage, pickColor, PING_INTERVAL_MS, strokeDecision } from "./logic";
import type { Message } from "./protocol";

export type Participant = {
  color: number;
  lastSeenMs: number;
  cursorWindow: number[];
  strokeWindow: number[]; // 002 FR-27
  drawing: number | null; // identity of the stroke in progress
};
// In progress: points. Finished: json, its server `start` with every point (002 D5).
export type Stroke = { color: number; width: number; points: number[] | null; json: string | null };

// Skips a socket that is already closing, whose close event has not run yet.
const send = (ws: WebSocket, m: Message | string) => {
  if (ws.readyState === WebSocket.OPEN) ws.send(typeof m === "string" ? m : JSON.stringify(m));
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

  private broadcast(from: WebSocket, m: Message) {
    for (const ws of this.participants.keys()) if (ws !== from) send(ws, m); // FR-11
  }

  async fetch(): Promise<Response> {
    const [client, server] = Object.values(new WebSocketPair());
    server.accept();
    const color = pickColor([...this.participants.values()].map((p) => p.color));
    if (color === null) {
      // FR-4, D4: a plain socket, never a participant; its messages are never read.
      send(server, { type: "full" });
      server.close(1000, "full");
      return new Response(null, { status: 101, webSocket: client });
    }
    this.participants.set(server, { color, lastSeenMs: Date.now(), cursorWindow: [], strokeWindow: [], drawing: null }); // FR-24
    server.addEventListener("message", (e) => this.onMessage(server, e.data));
    server.addEventListener("close", () => this.remove(server)); // FR-14, FR-25
    server.addEventListener("error", () => this.remove(server));
    send(server, { type: "welcome", color });
    // 002 FR-19: finished strokes as stored, strokes in progress as drawn so far.
    for (const [stroke, s] of this.strokes) {
      if (s.json === null) {
        send(server, { type: "start", stroke, color: s.color, width: s.width, points: s.points! });
      } else {
        send(server, s.json);
        send(server, { type: "end", stroke });
      }
    }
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
      if (d === "refuse") return send(ws, { type: "refused" }); // 002 FR-26
      const strokeWindow = allowUpdate(p.strokeWindow, now);
      if (!strokeWindow) return this.remove(ws); // 002 FR-27, D6
      p.strokeWindow = strokeWindow;
      if (m.type === "start") {
        const stroke = this.nextStroke++; // 003 FR-29
        this.strokes.set(stroke, { color: m.color, width: m.width, points: [...m.points], json: null });
        p.drawing = stroke;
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

  // Idempotent: the hide goes out once, so a later reuse of the color is never hidden (D3).
  private remove(ws: WebSocket) {
    const p = this.participants.get(ws);
    if (!p) return;
    this.participants.delete(ws);
    try {
      ws.close(1000);
    } catch {
      // already closed (the runtime replies to a close frame itself at this compatibility_date)
    }
    if (p.drawing !== null) this.finish(ws, p); // 002 FR-20: at its last accepted point
    this.broadcast(ws, { type: "hide", color: p.color });
    if (this.participants.size === 0) {
      this.strokes.clear(); // 002 FR-21, FR-22
      this.nextStroke = 0; // safe: no connection outlives the room (003 D2)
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
    return env.ROOMS.get(env.ROOMS.idFromName(path[1])).fetch(request); // FR-2, case-sensitive
  },
} satisfies ExportedHandler<Env>;
