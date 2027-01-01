import { DurableObject } from "cloudflare:workers";
import {
  addLength,
  allowUpdate,
  encodeRuns,
  isStale,
  isValidRoomId,
  logAnswer,
  MAX_MARKS,
  MAX_DEPARTED_TABS,
  padAnswers,
  parseClientMessage,
  parseJoin,
  parseParts,
  partsFit,
  pickColor,
  PING_INTERVAL_MS,
  replayFrom,
  savedAnswers,
  strokeDecision,
  type TabLog,
  unionRuns,
} from "./logic";
import type { Message } from "./protocol";
import { decodeKept, encodeRecord, encodeRoom, encodeStroke, encodeVisit, firstIdentity, RETRY_MS } from "./saved";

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
// Spec 005: length, its line length so far (FR-31, D3); runs, its erased parts as runs of cut
// marks (FR-9, D1), [] when none.
export type Stroke = { color: number; width: number; points: number[] | null; json: string | null; length: number; runs: number[] };

// Skips a socket that is already closing, whose close event has not run yet.
const send = (ws: WebSocket, m: Message | string) => {
  if (ws.readyState === WebSocket.OPEN) ws.send(typeof m === "string" ? m : JSON.stringify(m));
};

// Spec 004 D3, for a room life and (spec 006 D8) a wake: 0..2^53-1, from 21 + 32 random bits.
const randomNumber = () => {
  const [hi, lo] = crypto.getRandomValues(new Uint32Array(2));
  return (hi & 0x1fffff) * 2 ** 32 + lo;
};

// One instance per room ID (idFromName). Each finished stroke and each removal is saved in the object's storage before
// it is forwarded (spec 006 FR-3, plan D3); a room where nothing was drawn stores nothing, not even an alarm (FR-11).
// While that fails the room goes on, and tries again at each later change and from tick (spec 006 FR-15, FR-25).
// The first join to a room that is not in memory reads all of it back (spec 006 FR-1, FR-20). Participants use the
// standard WebSocket API, so the object stays in memory while any is connected (002 D2, reversing 001-D6).
export class Room extends DurableObject<Env> {
  // Current participants only: remove() deletes, so a socket's hide goes out once (D3).
  readonly participants = new Map<WebSocket, Participant>();
  // By identity, given in acceptance order and never reused in the room life (002 D3, 003 D2, D3), which lasts
  // across everyone leaving and restarts (spec 006 FR-24); insertion order is stacking order. The finished ones are
  // in storage too; cleared from memory when the room empties (spec 006 FR-2, D7).
  readonly strokes = new Map<number, Stroke>();
  nextStroke = 0; // after a reading, from firstIdentity (spec 006 D6)
  // Spec 004 (plan D3, D4): the room life's random name, and per tab key its answers and cut. Both kept with the
  // board, so they last as long as the room life (spec 006 FR-8, FR-22). life is null while nothing is loaded.
  life: number | null = null;
  readonly tabs = new Map<string, TabLog>();
  // Spec 006 FR-31: the tabs in `tabs` with a record: a start answered or a removal applied in this room life. The
  // others only watched, which their log doesn't tell.
  readonly recorded = new Set<string>();
  // Spec 006 D8: a random number, new each time the room is loaded; never 0, which in a join means none.
  private wake = 0;
  // Spec 006, plan Storage, by storage key (s<identity>, t<tab key>): waiting, what is to be written or deleted at the
  // next save; stored, what has a row in storage now. kept: the version the kept `room` names, null when nothing is
  // kept for the room.
  readonly waiting = new Set<string>();
  readonly stored = new Set<string>();
  private kept: string | null = null;
  // Spec 006 D5: when the last try to save was made while saving fails in the room; null while it doesn't.
  private failedAt: number | null = null;
  // Spec 006 D4: runs tick while anyone is in the room, null otherwise.
  private timer: ReturnType<typeof setInterval> | null = null;

  // from: who doesn't get it, null when everyone does.
  private broadcast(from: WebSocket | null, m: Message) {
    for (const ws of this.participants.keys()) if (ws !== from) send(ws, m); // FR-11
  }

  async fetch(request: Request): Promise<Response> {
    // One synchronous step, from the reading to the answer: no message or other join comes in between (FR-20).
    const j = parseJoin(new URL(request.url).search)!; // checked by the entry
    if (this.life === null) this.load();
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
    const tab = j.tab;
    this.participants.set(server, { color, lastSeenMs: Date.now(), cursorWindow: [], strokeWindow: [], drawing: null, tab, conn: tab === null ? 0 : j.conn }); // FR-24
    this.timer ??= setInterval(() => this.tick(Date.now()), PING_INTERVAL_MS);
    server.addEventListener("message", (e) => this.onMessage(server, e.data));
    server.addEventListener("close", () => this.remove(server)); // FR-14, FR-25
    server.addEventListener("error", () => this.remove(server));
    const version = this.env.VERSION; // spec 005 FR-36
    const unsaved = this.failedAt !== null; // spec 006 FR-19
    send(server, tab === null ? { type: "welcome", color, unsaved, version } : { type: "welcome", color, life: this.life!, wake: this.wake, unsaved, version });
    let ready: Message | undefined;
    if (tab !== null) {
      let log = this.tabs.get(tab);
      if (!log) {
        log = { first: j.seen, answers: [], cut: null, left: null, restart: false };
        this.tabs.set(tab, log);
        const live = new Set([...this.participants.values()].map((p) => p.tab));
        const departed = [...this.tabs.keys()].filter((t) => !live.has(t));
        // ponytail: keeps the logs of only MAX_DEPARTED_TABS tabs with no live connection (plan 004 Q1, a known
        // limit); a tab whose log is dropped resends its unanswered starts. Upgrade path: trim by ping/pong and drop
        // a log when its tab leaves the page (MEMORY.md, Known challenges).
        for (const t of departed.slice(0, Math.max(0, departed.length - MAX_DEPARTED_TABS))) {
          this.tabs.delete(t);
          this.recorded.delete(t);
        }
      }
      ready = { type: "ready" }; // D5
      if (j.wake === 0 || j.wake === this.wake) {
        for (const a of replayFrom(log, j.seen)) send(server, a === null ? { type: "refused" } : { type: "accepted", stroke: a }); // FR-13
      } else {
        // Spec 006 FR-31: the board was read back since the tab's last full connection, so ready says what was saved
        // instead. The filled-up log is the tab's from now on: its next start is number first + saved.length.
        log = padAnswers(log, j.seen);
        this.tabs.set(tab, log);
        if (this.recorded.has(tab)) ready = { ...ready, ...savedAnswers(log) };
      }
      if (log.cut) ready = { ...ready, stroke: log.cut.stroke, count: log.cut.count };
    }
    // 002 FR-19: finished strokes as stored, strokes in progress as drawn so far.
    for (const [stroke, s] of this.strokes) {
      if (s.json === null) {
        send(server, { type: "start", stroke, color: s.color, width: s.width, points: s.points! });
      } else {
        send(server, s.json);
        send(server, { type: "end", stroke });
        if (s.runs.length > 0) send(server, { type: "erase", strokes: [stroke], parts: [encodeRuns(s.runs)] }); // spec 005 FR-10
      }
    }
    if (ready) send(server, ready);
    return new Response(null, { status: 101, webSocket: client });
  }

  // Spec 006, plan "Server: join": everything kept for the room, or a new room life when nothing is. Throws, with
  // nothing loaded, when it can't be read (FR-20, FR-29).
  private load() {
    const kept = decodeKept(this.readAll());
    if (kept === "unreadable") throw new Error("What is kept for this room can't be read");
    if (kept === "nothing") this.life = randomNumber(); // a room life starts
    else {
      this.nextStroke = firstIdentity(kept, Date.now());
      for (const [id, s] of kept.strokes) {
        this.strokes.set(id, s);
        this.stored.add(`s${id}`);
      }
      for (const [tab, log] of kept.records) {
        this.stored.add(`t${tab}`);
        if (kept.version === this.env.VERSION) {
          this.tabs.set(tab, log);
          this.recorded.add(tab);
        } else this.waiting.add(`t${tab}`); // a deploy ended its room life: ignored now, deleted by the next save (FR-9)
      }
      this.kept = kept.version;
      this.life = kept.life; // with the version, the room life's name: no tab crosses a deploy
    }
    this.wake = randomNumber() || 1;
  }

  // Everything kept for the room. Its own method so that tests can make it fail.
  readAll(): [string, unknown][] {
    return [...this.ctx.storage.kv.list()];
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
      // Spec 005 plan Algorithm (Server, an accepted erase), in order. 003 FR-17, 005 FR-12: names
      // not on the board or still in progress, and parts that cannot be a part of the stroke, are ignored.
      const strokes: number[] = [], parts: string[] = [];
      m.strokes.forEach((id, i) => {
        const s = this.strokes.get(id);
        if (s?.json == null) return;
        const entry = m.parts[i];
        const parsed = parseParts(entry)!; // well-formed: checked by parseClientMessage
        if ("runs" in parsed) {
          if (!partsFit(parsed.runs, s.length)) return;
          s.runs = unionRuns(s.runs, parsed.runs); // 005 FR-9
        }
        // A whole removal (005 FR-28), or no piece left (005 FR-3): the stroke goes, its place freed (FR-19).
        if (!("runs" in parsed) || (s.runs[0] === 0 && s.runs[1] === MAX_MARKS)) this.strokes.delete(id); // 003 FR-14, FR-15
        strokes.push(id);
        parts.push(entry);
        this.waiting.add(`s${id}`);
      });
      if (strokes.length === 0) return;
      if (p.tab !== null) {
        this.recorded.add(p.tab);
        if (!this.stored.has(`t${p.tab}`)) this.waiting.add(`t${p.tab}`); // spec 006 FR-22: its first removal
      }
      this.save(); // before it is forwarded (spec 006 D3)
      this.broadcast(ws, { type: "erase", strokes, parts }); // as received; nothing back (FR-17)
      return;
    }
    if (m.type !== "cursor" && m.type !== "hide") {
      const drawn = p.drawing === null ? null : this.strokes.get(p.drawing)!;
      const drawingPoints = drawn === null ? null : drawn.points!.length / 2;
      const drawingLast: [number, number] | undefined = drawn === null ? undefined : [drawn.points!.at(-2)!, drawn.points!.at(-1)!];
      const d = strokeDecision({ drawingPoints, strokes: this.strokes.size, drawingLength: drawn?.length, drawingLast }, m); // 003 FR-18, 005 FR-31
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
        this.strokes.set(stroke, { color: m.color, width: m.width, points: [...m.points], json: null, length: 0, runs: [] });
        p.drawing = stroke;
        this.logAnswer(p, stroke);
        send(ws, { type: "accepted", stroke });
        this.broadcast(ws, { type: "start", stroke, color: m.color, width: m.width, points: m.points });
      } else if (m.type === "points") {
        const s = this.strokes.get(p.drawing!)!;
        s.length = addLength(s.length, drawingLast![0], drawingLast![1], m.points); // 005 FR-31: the running length
        s.points!.push(...m.points);
        this.broadcast(ws, { type: "points", stroke: p.drawing!, points: m.points });
      } else this.finish(ws, p);
      return;
    }
    const window = allowUpdate(p.cursorWindow, now);
    if (!window) return; // FR-17
    p.cursorWindow = window;
    this.broadcast(ws, m.type === "cursor" ? { type: "cursor", color: p.color, x: m.x, y: m.y } : { type: "hide", color: p.color });
  }

  // Nothing sets an alarm yet, but one an earlier build left may still run (spec 006 T10 gives it its work).
  async alarm() {}

  // FR-15, FR-25; spec 006 D4: every PING_INTERVAL_MS while anyone is in the room.
  tick(now: number) {
    for (const [ws, p] of this.participants) {
      if (isStale(p.lastSeenMs, now)) this.remove(ws);
      else send(ws, { type: "ping" });
    }
    // Spec 006 FR-25: one run early, so that the tries are never more than RETRY_MS apart.
    if (this.failedAt !== null && now - this.failedAt >= RETRY_MS - PING_INTERVAL_MS) this.save(now);
  }

  // Spec 004 FR-13 (D4): answers to a keyed participant's starts, in order.
  private logAnswer(p: Participant, answer: number | null) {
    const log = p.tab === null ? undefined : this.tabs.get(p.tab);
    if (!log) return;
    this.tabs.set(p.tab!, logAnswer(log, answer));
    this.recorded.add(p.tab!);
  }

  // Spec 006, plan "Server: save": writes everything waiting, or nothing. Called in the same uninterrupted step as the
  // change, before it is forwarded (D3). Never throws: what could not be written waits for the next save (FR-15), and
  // the room is told when saving starts to fail and when the board is saved again (FR-19), so before the change (D9).
  private save(now = Date.now()) {
    const failing = this.failedAt !== null;
    const rows = new Map<string, string | null>();
    for (const key of this.waiting) {
      const row = this.rowOf(key);
      if (row !== null || this.stored.has(key)) rows.set(key, row);
      else this.waiting.delete(key); // gone before it was ever written: nothing to delete (P10)
    }
    if (rows.size === 0 && !failing) return;
    const first: [string, string][] = [];
    if (this.kept !== this.env.VERSION) first.push(["room", encodeRoom(this.life!, this.env.VERSION)]); // also after a deploy (FR-9)
    // While saving fails, `visit` in any case: a try that writes nothing would not show that saving works (FR-25).
    if (this.kept === null || failing) first.push(["visit", encodeVisit(true, now)]);
    try {
      this.commit(new Map([...first, ...rows]));
    } catch {
      this.failedAt = now; // all of it is still waiting
      if (!failing) this.broadcast(null, { type: "saving", unsaved: true });
      return;
    }
    this.kept = this.env.VERSION;
    this.waiting.clear();
    for (const [key, row] of rows) {
      if (row === null) this.stored.delete(key);
      else this.stored.add(key);
    }
    this.failedAt = null;
    if (failing) this.broadcast(null, { type: "saving", unsaved: false });
  }

  // The value to keep under a waiting key, null when the room no longer has it (or, for a record, never had one: FR-22).
  // In a record every stroke counts as saved except one still being drawn (plan Storage, review 2).
  private rowOf(key: string): string | null {
    if (key[0] === "s") {
      const s = this.strokes.get(Number(key.slice(1)));
      return s?.json == null ? null : encodeStroke({ json: s.json, length: s.length, runs: s.runs });
    }
    const tab = key.slice(1);
    const log = this.recorded.has(tab) ? this.tabs.get(tab) : undefined;
    return log ? encodeRecord(log, (id) => this.strokes.get(id)?.json !== null) : null;
  }

  // All of it or nothing (FR-15); null deletes the key. Its own method so that tests can make it fail.
  commit(rows: ReadonlyMap<string, string | null>) {
    const { storage } = this.ctx;
    storage.transactionSync(() => {
      for (const [key, row] of rows) {
        if (row === null) storage.kv.delete(key);
        else storage.kv.put(key, row);
      }
    });
  }

  // Idempotent: the hide goes out once, so a later reuse of the color is never hidden (D3).
  // rejoining: an earlier connection removed by its tab's join, which never empties the room (spec 004 D2).
  private remove(ws: WebSocket, rejoining = false) {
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
    if (this.participants.size === 0 && !rejoining) {
      if (this.timer !== null) clearInterval(this.timer);
      this.timer = null;
      this.save(); // spec 006 FR-2, FR-25: a last try at what is still waiting
      // From memory only (spec 006 D7): the next join reads back what is kept. If nothing is, the room life ends here,
      // and identities can start at 0 again (spec 004; FR-11).
      this.waiting.clear();
      this.stored.clear();
      this.kept = null;
      this.failedAt = null; // a room brought back shows no notice until a save fails in it (FR-15)
      this.strokes.clear();
      this.nextStroke = 0;
      this.tabs.clear();
      this.recorded.clear();
      this.life = null;
    }
  }

  private finish(ws: WebSocket, p: Participant) {
    const stroke = p.drawing!;
    const s = this.strokes.get(stroke)!;
    s.json = JSON.stringify({ type: "start", stroke, color: s.color, width: s.width, points: s.points });
    s.points = null;
    p.drawing = null;
    this.waiting.add(`s${stroke}`);
    if (p.tab !== null) this.waiting.add(`t${p.tab}`); // spec 006 FR-22: the board and the record always match
    this.save(); // before it is forwarded (spec 006 D3)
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
    const j = parseJoin(new URL(request.url).search);
    if (j === null) return new Response("Invalid join", { status: 400 }); // spec 004 FR-22; spec 005 FR-32: no v
    if (j.v !== env.VERSION) {
      // Spec 005 FR-32, D7: refused for its version before the room, so never counted, given a color
      // or sent anything of the room; outdated states the server's version (FR-33, D11).
      const [client, server] = Object.values(new WebSocketPair());
      server.accept();
      send(server, { type: "outdated", version: env.VERSION });
      server.close(1000, "outdated");
      return new Response(null, { status: 101, webSocket: client });
    }
    return env.ROOMS.get(env.ROOMS.idFromName(path[1])).fetch(request); // FR-2, case-sensitive
  },
} satisfies ExportedHandler<Env>;
