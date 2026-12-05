import { DurableObject } from "cloudflare:workers";
import { allowUpdate, isStale, isValidRoomId, parseClientMessage, pickColor, PING_INTERVAL_MS } from "./logic";
import type { Message } from "./protocol";

export type Participant = { color: number; lastSeenMs: number; cursorWindow: number[] };

// Skips a socket that is already closing, whose close event has not run yet.
const send = (ws: WebSocket, m: Message) => {
  if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(m));
};

// One instance per room ID (idFromName). Nothing is stored except the alarm, so a room
// ends with its last participant (FR-22). Participants use the standard WebSocket API, so
// the object stays in memory while any is connected (002 D2, reversing 001-D6).
export class Room extends DurableObject<Env> {
  // Current participants only: remove() deletes, so a socket's hide goes out once (D3).
  readonly participants = new Map<WebSocket, Participant>();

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
    this.participants.set(server, { color, lastSeenMs: Date.now(), cursorWindow: [] }); // FR-24
    server.addEventListener("message", (e) => this.onMessage(server, e.data));
    server.addEventListener("close", () => this.remove(server)); // FR-14, FR-25
    server.addEventListener("error", () => this.remove(server));
    send(server, { type: "welcome", color });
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
    if (m.type !== "cursor" && m.type !== "hide") return; // strokes: discarded as in spec 001 until 002 T3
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
    this.broadcast(ws, { type: "hide", color: p.color });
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
