import { DurableObject } from "cloudflare:workers";
import {
  addLength,
  allowUpdate,
  encodeRuns,
  isStale,
  isValidRoomId,
  logAnswer,
  MAX_MARKS,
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
import {
  alarmStep,
  atRestart,
  BOARD_KEPT_MS,
  decodeKept,
  encodeRecord,
  encodeRoom,
  encodeStroke,
  encodeVisit,
  firstIdentity,
  nextSlot,
  readVisit,
  RETRY_MS,
  slotMinute,
  toDrop,
  type Visit,
} from "./saved";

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

const close = (ws: WebSocket) => {
  try {
    ws.close(1000);
  } catch {
    // already closed (the runtime replies to a close frame itself at this compatibility_date)
  }
};

// The answer to a join attempt that is not admitted: a plain socket, never a participant, told why and closed; its
// messages are never read (FR-4, D4; spec 005 D7; spec 006 FR-20).
function refuse(why: Message): Response {
  const [client, server] = Object.values(new WebSocketPair());
  server.accept();
  send(server, why);
  server.close(1000, why.type);
  return new Response(null, { status: 101, webSocket: client });
}

// Spec 006 FR-18, D12: whether a join carries the maintainer's secret, as the cookie `measure`, compared in constant time
// (only its length can show). Never when the server has none.
function carriesSecret(join: Request, secret: string | undefined): boolean {
  const given = join.headers.get("Cookie")?.match(/(?:^|; *)measure=([^;]*)/)?.[1];
  if (!secret || given === undefined) return false;
  const [a, b] = [given, secret].map((s) => new TextEncoder().encode(s));
  return a.length === b.length && crypto.subtle.timingSafeEqual(a, b);
}

// Spec 004 D3, for a room life and (spec 006 D8) a wake: 0..2^53-1, from 21 + 32 random bits.
const randomNumber = () => {
  const [hi, lo] = crypto.getRandomValues(new Uint32Array(2));
  return (hi & 0x1fffff) * 2 ** 32 + lo;
};

// One instance per room ID (idFromName). Each finished stroke and each removal is saved in the object's storage before
// it is forwarded (spec 006 FR-3, plan D3); a room where nothing was drawn stores nothing, not even an alarm (FR-11),
// and neither does a measurement room, whatever is drawn there (FR-18).
// While that fails the room goes on, and tries again at each later change and from tick (spec 006 FR-15, FR-25).
// The first join to a room that is not in memory reads all of it back (spec 006 FR-1); while that can't be read nobody
// is admitted (spec 006 FR-20, FR-29). An alarm deletes all of it once nobody has been in the room for 30 days (spec
// 006 FR-12). Participants use the standard WebSocket API, so the object stays in memory while any is connected (002
// D2, reversing 001-D6).
export class Room extends DurableObject<Env> {
  // Current participants only: remove() deletes, so a socket's hide goes out once (D3).
  readonly participants = new Map<WebSocket, Participant>();
  // By identity, given in acceptance order and never reused in the room life (002 D3, 003 D2, D3), which lasts
  // across everyone leaving and restarts (spec 006 FR-24); insertion order is stacking order. The finished ones are
  // in storage too; cleared from memory when the room empties (spec 006 FR-2, D7).
  readonly strokes = new Map<number, Stroke>();
  nextStroke = 0; // after a reading, from firstIdentity (spec 006 D6)
  // Spec 004 (plan D3, D4): the room life's random name, and per tab key its answers and cut. Both kept with the
  // board, so they last as long as the room life (spec 006 FR-8, FR-22), within the limits that drop() applies. life is
  // null while nothing is loaded.
  life: number | null = null;
  readonly tabs = new Map<string, TabLog>();
  // Spec 006 FR-22, FR-31: the tabs in `tabs` with a record: a start answered or a removal applied in this room life.
  // The others only watched, which their log doesn't tell; they are in `tabs` only while they are in the room.
  readonly recorded = new Set<string>();
  // Spec 006 D8: a random number, new each time the room is loaded; never 0, which in a join means none.
  private wake = 0;
  // Spec 006, plan Storage, by storage key (s<identity>, t<tab key>): waiting, what is to be written or deleted at the
  // next write; stored, what has a row in storage now. kept: the version the kept `room` names, null when nothing is
  // kept for the room.
  readonly waiting = new Set<string>();
  readonly stored = new Set<string>();
  private kept: string | null = null;
  // Spec 006 D11: what is kept was read and is damaged or in a newer format. Not read again until it is deleted.
  private damaged = false;
  // Spec 006 D5: when the last try to save was made while saving fails in the room; null while it doesn't.
  private failedAt: number | null = null;
  // Spec 006 FR-12, FR-30: the visit still to be recorded, or null; and when presence() last failed. What else is
  // pending of who is in the room (the records' left and restart, and dropped records) is in `waiting`.
  private visit: Visit | null = null;
  private presenceFailedAt = -Infinity;
  // Spec 006 D14: the room's daily slot; whether its alarm is still to be set; and when tick last asked for it.
  private readonly minute = slotMinute(this.ctx.id.toString());
  private alarmPending = false;
  private alarmAskedAt = -Infinity;
  // Spec 006 D4: runs tick while anyone is in the room, null otherwise.
  private timer: ReturnType<typeof setInterval> | null = null;
  // Spec 006 FR-18, D12: a measurement room, which a join with the maintainer's secret started with nothing kept. Never
  // saved: no write and no alarm, so its room life ends with the last participant or a restart (spec 004).
  private measure = false;

  // from: who doesn't get it, null when everyone does.
  private broadcast(from: WebSocket | null, m: Message) {
    for (const ws of this.participants.keys()) if (ws !== from) send(ws, m); // FR-11
  }

  async fetch(request: Request): Promise<Response> {
    // One synchronous step, from the reading to the answer: no message, timer run or other join comes in between (FR-20).
    const j = parseJoin(new URL(request.url).search)!; // checked by the entry
    const now = Date.now();
    const tab = j.tab;
    let server: WebSocket | null = null;
    let earlier: WebSocket[] = [];
    let before: TabLog | undefined;
    let answer: Response;
    try {
      if (this.life === null && !this.load(now, request)) return refuse({ type: "unreadable" });
      // Spec 004 FR-22, P10: only this tab's connections started before this one (D2).
      earlier = [...this.participants].filter(([, p]) => tab !== null && p.tab === tab && p.conn < j.conn).map(([ws]) => ws);
      const color = pickColor([...this.participants].filter(([ws]) => !earlier.includes(ws)).map(([, p]) => p.color));
      if (color === null) return refuse({ type: "full" }); // FR-4
      for (const ws of earlier) this.remove(ws, true); // before registering: their hide and end skip the new socket
      if (tab !== null) before = this.tabs.get(tab);
      const pair = new WebSocketPair();
      const ws = (server = pair[1]);
      ws.accept();
      this.participants.set(ws, { color, lastSeenMs: now, cursorWindow: [], strokeWindow: [], drawing: null, tab, conn: tab === null ? 0 : j.conn }); // FR-24
      this.timer ??= setInterval(() => this.tick(Date.now()), PING_INTERVAL_MS);
      ws.addEventListener("message", (e) => this.onMessage(ws, e.data));
      ws.addEventListener("close", () => this.remove(ws)); // FR-14, FR-25
      ws.addEventListener("error", () => this.remove(ws));
      const version = this.env.VERSION; // spec 005 FR-36
      const unsaved = this.failedAt !== null; // spec 006 FR-19
      const measure = this.measure ? { measure: true } : {}; // spec 006 FR-18
      send(ws, tab === null ? { type: "welcome", color, unsaved, version, ...measure } : { type: "welcome", color, life: this.life!, wake: this.wake, unsaved, version, ...measure });
      let ready: Message | undefined;
      if (tab !== null) {
        let log = before;
        if (!log) {
          log = { first: j.seen, answers: [], cut: null, left: null, restart: false };
          this.tabs.set(tab, log);
        }
        ready = { type: "ready" }; // D5
        if (j.wake === 0 || j.wake === this.wake) {
          for (const a of replayFrom(log, j.seen)) send(ws, a === null ? { type: "refused" } : { type: "accepted", stroke: a }); // FR-13
        } else {
          // Spec 006 FR-31: the board was read back since the tab's last full connection, so ready says what was saved
          // instead. The filled-up log is the tab's from now on: its next start is number first + saved.length.
          log = padAnswers(log, j.seen);
          this.tabs.set(tab, log);
          if (this.recorded.has(tab)) ready = { ...ready, ...savedAnswers(log) };
        }
        if (log.cut) ready = { ...ready, stroke: log.cut.stroke, count: log.cut.count };
      }
      this.sendBoard(ws, ready);
      answer = new Response(null, { status: 101, webSocket: pair[0] });
    } catch (e) {
      this.undo(server, tab, before, earlier.some((ws) => !this.participants.has(ws)), now);
      throw e; // the entry answers it (spec 006 D17)
    }
    // The last step, which never fails the join (spec 006 D18): the tab is in the room again (FR-22).
    const log = tab === null ? undefined : this.tabs.get(tab);
    if (log && log.left !== null) {
      this.tabs.set(tab!, { ...log, left: null, restart: false }); // both, or the record could not be read back
      this.waiting.add(`t${tab}`);
    }
    this.drop(now);
    this.presence(now);
    this.askAgain(now);
    return answer;
  }

  // To a joiner, after its welcome: the board and, for a keyed one, ready. Its own method so that tests can make it fail.
  sendBoard(ws: WebSocket, ready: Message | undefined) {
    // 002 FR-19: finished strokes as stored, strokes in progress as drawn so far.
    for (const [stroke, s] of this.strokes) {
      if (s.json === null) {
        send(ws, { type: "start", stroke, color: s.color, width: s.width, points: s.points! });
      } else {
        send(ws, s.json);
        send(ws, { type: "end", stroke });
        if (s.runs.length > 0) send(ws, { type: "erase", strokes: [stroke], parts: [encodeRuns(s.runs)] }); // spec 005 FR-10
      }
    }
    if (ready) send(ws, ready);
  }

  // Spec 006 D18, FR-20: a join that failed partway changes nothing and is no visit. In the join's own step, so nobody saw
  // the tab: nothing is sent to the others. before: what the room had of the tab when it was registered. left: this join
  // had removed an earlier connection of it, which stands as any leaving (Q35).
  private undo(ws: WebSocket | null, tab: string | null, before: TabLog | undefined, left: boolean, now: number) {
    if (ws !== null) {
      if (this.participants.delete(ws) && tab !== null) {
        if (before) this.tabs.set(tab, before);
        else this.tabs.delete(tab);
      }
      close(ws);
    }
    if (left) {
      this.markLeft(tab, now);
      this.afterLeaving(now);
    } else if (this.participants.size === 0) this.forget(); // only this join loaded the room: nothing is written
  }

  // Spec 006, plan "Server: join": everything kept for the room, or a new room life when nothing is. False, with nothing
  // loaded, when it can't be read (FR-20, FR-29); a reading that failed is tried again by the next join, damage isn't.
  private load(now: number, join: Request): boolean {
    if (this.damaged) return false;
    let entries: [string, unknown][];
    try {
      entries = this.readAll();
    } catch {
      return false;
    }
    const kept = decodeKept(entries);
    if (kept === "unreadable") {
      this.damaged = true;
      return false;
    }
    if (kept === "nothing") {
      this.life = randomNumber(); // a room life starts
      this.measure = carriesSecret(join, this.env.MEASURE_SECRET); // only here: a saved board is never hidden (FR-18)
    } else {
      this.nextStroke = firstIdentity(kept, now);
      for (const [id, s] of kept.strokes) {
        this.strokes.set(id, s);
        this.stored.add(`s${id}`);
      }
      for (const [tab, log] of atRestart(kept.records, now)) {
        this.stored.add(`t${tab}`);
        if (kept.version === this.env.VERSION) {
          this.tabs.set(tab, log);
          this.recorded.add(tab);
          // Kept once, or each reading would give it a new time and new 10 minutes (FR-22, review 3).
          if (log !== kept.records.get(tab)) this.waiting.add(`t${tab}`);
        } else this.waiting.add(`t${tab}`); // a deploy ended its room life: ignored now, deleted by the next write (FR-9)
      }
      this.visit = { here: true, at: now }; // FR-12: written by this join's last step
      this.alarmPending = true; // set by it too: finds a restart within 24 hours, and replaces a lost one (FR-30)
      this.kept = kept.version;
      this.life = kept.life; // with the version, the room life's name: no tab crosses a deploy
    }
    this.wake = randomNumber() || 1;
    return true;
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

  // Spec 006 FR-12, FR-29, FR-30 (plan "Server: alarm"): runs at the room's daily slot, whether or not it is in memory;
  // also one that a build before spec 006 left. Acts first, then sets the one next alarm. Only a failure of that is
  // thrown, so that the provider runs it again; when the visit can't be read nothing is deleted.
  async alarm() {
    const now = Date.now();
    let visit: ReturnType<Room["keptVisit"]> = null;
    try {
      visit = this.keptVisit();
    } catch {
      // as one that can't be read
    }
    const step = alarmStep(visit, this.participants.size > 0, now, this.minute);
    let next = step.nextMs;
    try {
      if (step.do === "recordLeft") this.commit(new Map([["visit", encodeVisit(false, now)]]));
      else if (step.do !== "nothing") {
        await this.deleteAll(); // no join comes in before it ends (FR-30)
        // Nothing is kept any more. Someone can be in the room only if nothing was: the rest of its memory stays,
        // with what is waiting for a first save.
        this.stored.clear();
        this.kept = null;
        this.visit = null;
        this.damaged = false; // the next join reads an empty storage (FR-29)
      }
    } catch {
      next = step.onFailureMs;
    }
    if (next !== null) await this.arm(next);
  }

  // What is kept of who was last in the room: null when it can't be read, "nothing" when nothing at all is kept. This
  // and the two below are their own methods so that tests can make them fail.
  keptVisit(): Visit | null | "nothing" {
    const { kv } = this.ctx.storage;
    return [...kv.list({ limit: 1 })].length === 0 ? "nothing" : readVisit(kv.get("visit"));
  }

  async deleteAll() {
    await this.ctx.storage.deleteAll();
  }

  async setAlarm(at: number) {
    await this.ctx.storage.setAlarm(at);
  }

  // Pending until it is known to be set.
  private async arm(at: number) {
    this.alarmPending = true;
    await this.setAlarm(at);
    this.alarmPending = false;
  }

  // Without waiting for it or telling anyone: when it fails it stays pending, for tick or the last leave (FR-30).
  private ask(at: number) {
    this.arm(at).catch(() => {});
  }

  // At the next slot, if it is pending. With nothing kept only a first save asks for one (N1, FR-11).
  private askAgain(now: number) {
    if (this.alarmPending && this.kept !== null) this.ask(nextSlot(now, this.minute));
  }

  // FR-15, FR-25; spec 006 D4: every PING_INTERVAL_MS while anyone is in the room.
  tick(now: number) {
    for (const [ws, p] of this.participants) {
      if (isStale(p.lastSeenMs, now)) this.remove(ws, false, now);
      else send(ws, { type: "ping" });
    }
    this.drop(now); // the 10 minutes after a restart may have ended (spec 006 FR-22)
    // Spec 006 FR-22, FR-25, FR-30: one run early, so that the tries are never more than RETRY_MS apart.
    const due = (failedAt: number) => now - failedAt >= RETRY_MS - PING_INTERVAL_MS;
    if (this.alarmPending && this.kept !== null && due(this.alarmAskedAt)) {
      this.alarmAskedAt = now;
      this.askAgain(now);
    }
    if (this.failedAt !== null && due(this.failedAt)) this.save(now); // asks for the alarm itself if nothing is kept yet
    if (due(this.presenceFailedAt)) this.presence(now);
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
    if (this.measure) return this.waiting.clear(); // FR-18: never saved, and nothing piles up waiting for it
    const failing = this.failedAt !== null;
    const rows = this.rowsWaiting();
    if (rows.size === 0 && !failing) return;
    // `visit` with the first save (FR-30), and while saving fails in any case: a try that writes nothing would not show
    // that saving works (FR-25).
    const visit = this.visit ?? (this.kept === null || failing ? { here: true, at: now } : null);
    // Before a room's first save, and never in its transaction: a board is never without an alarm because the room
    // stopped in between (FR-12, FR-30; D14, D16). If the save fails, the alarm finds nothing kept and removes its trace.
    if (this.kept === null) this.ask(nextSlot(now, this.minute));
    if (!this.write(rows, visit)) {
      this.failedAt = now; // all of it is still waiting
      if (!failing) this.broadcast(null, { type: "saving", unsaved: true });
      return;
    }
    this.failedAt = null;
    if (failing) this.broadcast(null, { type: "saving", unsaved: false });
  }

  // Spec 006, plan Storage (Presence): writes what is pending of who is in the room. Not a save: when it fails nobody
  // is told, and tick tries again (FR-22, FR-30). With nothing kept there is no visit to record, and `visit` alone would
  // make the room unreadable (N1). While saving fails it writes `visit` only, since a record could name a stroke that
  // isn't saved yet (review 2): the records wait for save().
  private presence(now: number) {
    if (this.kept === null) return;
    const failing = this.failedAt !== null;
    const rows = failing ? new Map<string, null>() : this.rowsWaiting();
    if (rows.size === 0 && this.visit === null) return;
    if (!this.write(rows, this.visit, failing)) this.presenceFailedAt = now;
  }

  // What is waiting, by key, with the value to write; null to delete it.
  private rowsWaiting() {
    const rows = new Map<string, string | null>();
    for (const key of this.waiting) {
      const row = this.rowOf(key);
      if (row !== null || this.stored.has(key)) rows.set(key, row);
      else this.waiting.delete(key); // gone before it was ever written: nothing to delete (P10)
    }
    return rows;
  }

  // Writes these rows, `visit` if given, and `room` if what is kept doesn't name this version (also after a deploy,
  // FR-9), unless visitOnly (N6). All of it or nothing: false when it failed, and then nothing has changed.
  private write(rows: ReadonlyMap<string, string | null>, visit: Visit | null, visitOnly = false): boolean {
    const first: [string, string][] = [];
    if (!visitOnly && this.kept !== this.env.VERSION) first.push(["room", encodeRoom(this.life!, this.env.VERSION)]);
    if (visit !== null) first.push(["visit", encodeVisit(visit.here, visit.at)]);
    try {
      this.commit(new Map([...first, ...rows]));
    } catch {
      return false;
    }
    if (!visitOnly) this.kept = this.env.VERSION;
    for (const [key, row] of rows) {
      this.waiting.delete(key);
      if (row === null) this.stored.delete(key);
      else this.stored.add(key);
    }
    this.visit = null;
    return true;
  }

  // Spec 006 FR-22: drops the records over the limits, longest gone first, whether or not anything is kept. A tab that
  // returns after that is new to the room: one of its strokes could show twice (Q15, Q24).
  private drop(now: number) {
    const here = new Set([...this.participants.values()].flatMap((p) => p.tab ?? []));
    for (const tab of toDrop(this.tabs, here, now)) {
      this.tabs.delete(tab);
      this.recorded.delete(tab);
      if (this.stored.has(`t${tab}`)) this.waiting.add(`t${tab}`);
      else this.waiting.delete(`t${tab}`);
    }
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
  private remove(ws: WebSocket, rejoining = false, now = Date.now()) {
    const p = this.participants.get(ws);
    if (!p) return;
    this.participants.delete(ws);
    close(ws);
    const log = p.tab === null ? undefined : this.tabs.get(p.tab);
    this.markLeft(p.tab, now, rejoining); // before its stroke is ended, so that one write has both
    if (p.drawing !== null) {
      // 002 FR-20: at its last accepted point; spec 004 FR-14: the cut, for the tab's ready.
      if (log) log.cut = { stroke: p.drawing, count: this.strokes.get(p.drawing)!.points!.length / 2 };
      this.finish(ws, p);
    }
    this.broadcast(ws, { type: "hide", color: p.color });
    if (!rejoining) this.afterLeaving(now); // else the join's last step, or its undo, does the rest
  }

  // Spec 006 FR-22, plan "Server: a tab leaves": once a connection of this tab is gone, unless it has another. A tab that
  // only watched leaves nothing behind (P10); one that is rejoining has not left. Nothing is written yet.
  private markLeft(tab: string | null, now: number, rejoining = false) {
    const log = tab === null ? undefined : this.tabs.get(tab);
    if (log && ![...this.participants.values()].some((q) => q.tab === tab)) {
      if (!this.recorded.has(tab!)) this.tabs.delete(tab!);
      else if (!rejoining) {
        log.left = now;
        this.waiting.add(`t${tab}`);
      }
    }
    if (this.participants.size === 0 && !rejoining) this.visit = { here: false, at: now }; // FR-12
  }

  // Writes what is pending of a leaving; if it was the last participant's, the room ends.
  private afterLeaving(now: number) {
    const empty = this.participants.size === 0;
    this.drop(now);
    if (empty && this.failedAt !== null) this.save(now); // spec 006 FR-2, FR-25: a last try at what is still waiting
    this.presence(now);
    if (!empty) return;
    // Spec 006 FR-12: once the leaving is recorded, the alarm is at the first slot after its 30 days. If it could not
    // be, the alarm already set records it at the next slot (FR-30); one still pending gets its last try.
    if (this.visit === null) this.ask(nextSlot(now + BOARD_KEPT_MS, this.minute));
    else this.askAgain(now);
    this.forget();
  }

  // Empties the room's memory and stops its timer, writing nothing (spec 006 D7): the next join reads back what is kept.
  // If nothing is, the room life ends here, and identities can start at 0 again (spec 004; FR-11).
  private forget() {
    if (this.timer !== null) clearInterval(this.timer);
    this.timer = null;
    this.waiting.clear();
    this.stored.clear();
    this.kept = null;
    this.failedAt = null; // a room brought back shows no notice until a save fails in it (FR-15)
    this.visit = null;
    this.alarmPending = false; // the next reading makes it pending again
    this.strokes.clear();
    this.nextStroke = 0;
    this.tabs.clear();
    this.recorded.clear();
    this.life = null;
    this.measure = false;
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
      return refuse({ type: "outdated", version: env.VERSION });
    }
    try {
      return await env.ROOMS.get(env.ROOMS.idFromName(path[1])).fetch(request); // FR-2, case-sensitive
    } catch (e) {
      // Spec 006 FR-20, D17: the room can't start, or its own code failed. Not the room ID: it is what opens the board.
      console.error("A room could not answer a join:", e);
      return refuse({ type: "unreadable" });
    }
  },
} satisfies ExportedHandler<Env>;
