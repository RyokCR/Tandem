import { DurableObject } from "cloudflare:workers";
import { allowUpdate, isStale, isValidRoomId, parseClientMessage, pickColor, PING_INTERVAL_MS } from "./logic";
import type { Message } from "./protocol";

// Carried by each participant's socket; null once the server has removed it.
type Attachment = { color: number; lastSeenMs: number } | null;

const send = (ws: WebSocket, m: Message) => ws.send(JSON.stringify(m));

// One instance per room ID (idFromName). Nothing is stored except the alarm, so a room
// ends with its last participant (FR-22). Participants use the Hibernation API (D6).
export class Room extends DurableObject<Env> {
  // FR-17 windows, in memory only: lost on hibernation, which only happens when idle.
  private windows = new Map<WebSocket, number[]>();

  private participants(): WebSocket[] {
    return this.ctx.getWebSockets().filter((ws) => ws.readyState === WebSocket.OPEN && this.att(ws));
  }

  private att(ws: WebSocket): Attachment {
    return ws.deserializeAttachment() as Attachment;
  }

  private broadcast(from: WebSocket, m: Message) {
    for (const ws of this.participants()) if (ws !== from) send(ws, m); // FR-11
  }

  async fetch(): Promise<Response> {
    const [client, server] = Object.values(new WebSocketPair());
    const color = pickColor(this.participants().map((ws) => this.att(ws)!.color));
    if (color === null) {
      // FR-4, D4: a plain socket, never a participant; its messages are never read.
      server.accept();
      send(server, { type: "full" });
      server.close(1000, "full");
      return new Response(null, { status: 101, webSocket: client });
    }
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({ color, lastSeenMs: Date.now() } satisfies Attachment); // FR-24
    send(server, { type: "welcome", color });
    if ((await this.ctx.storage.getAlarm()) === null) await this.ctx.storage.setAlarm(Date.now() + PING_INTERVAL_MS);
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer) {
    const att = this.att(ws);
    const m = parseClientMessage(raw);
    if (!att || !m) return; // FR-16: discard, keep the socket open
    const now = Date.now();
    if (m.type === "pong") {
      ws.serializeAttachment({ ...att, lastSeenMs: now });
      return;
    }
    const window = allowUpdate(this.windows.get(ws) ?? [], now);
    if (!window) return; // FR-17
    this.windows.set(ws, window);
    this.broadcast(ws, m.type === "cursor" ? { type: "cursor", color: att.color, x: m.x, y: m.y } : { type: "hide", color: att.color });
  }

  async webSocketClose(ws: WebSocket) {
    this.remove(ws); // FR-14, FR-25
  }

  async webSocketError(ws: WebSocket) {
    this.remove(ws);
  }

  // FR-15, FR-25 (D5)
  async alarm() {
    const now = Date.now();
    for (const ws of this.participants()) {
      if (isStale(this.att(ws)!.lastSeenMs, now)) this.remove(ws);
      else send(ws, { type: "ping" });
    }
    if (this.participants().length > 0) await this.ctx.storage.setAlarm(now + PING_INTERVAL_MS);
  }

  // Idempotent: the hide goes out once, so a later reuse of the color is never hidden (D3).
  private remove(ws: WebSocket) {
    const att = this.att(ws);
    if (!att) return;
    ws.serializeAttachment(null);
    this.windows.delete(ws);
    try {
      ws.close(1000);
    } catch {
      // already closed
    }
    this.broadcast(ws, { type: "hide", color: att.color });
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
