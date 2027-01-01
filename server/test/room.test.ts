import { env, exports } from "cloudflare:workers";
import { abortAllDurableObjects, runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { describe, expect, it, vi } from "vitest";
import { encodeRuns, PING_INTERVAL_MS, type TabLog } from "../src/logic";
import type { Room } from "../src/index";
import type { Message } from "../src/protocol";
import { DAY_MS, decodeKept, encodeRecord, encodeRoom, encodeStroke, encodeVisit, nextSlot, slotMinute } from "../src/saved";

const newId = () => crypto.randomUUID().replaceAll("-", "").slice(0, 22);
const stubFor = (id: string) => env.ROOMS.get(env.ROOMS.idFromName(id));
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

type Client = Awaited<ReturnType<typeof connect>>;

// The server's version in tests (wrangler.jsonc vars).
const VERSION = "dev";
// Spec 005: every join states the version as v, after spec 004's keys if any.
const withV = (query: string, v = VERSION) => (query === "" ? `?v=${v}` : `${query}&v=${v}`);

// A test-side WebSocket that records every message it receives. `query`: spec 004's join query,
// to which v is added. `raw`: every message as received; `received`: the same with the welcome's
// version (spec 005, checked in "Versions"), wake and unsaved (spec 006, checked there, in "A
// returning tab" and in "The notice while saving fails") left out, so spec 001-004 assertions
// stay as they were. `cookie`: the join's, if any (spec 006 FR-18).
async function connect(roomId: string, query = "", v = VERSION, cookie?: string) {
  const res = await exports.default.fetch(`http://example.com/ws/${roomId}${withV(query, v)}`, {
    headers: { Upgrade: "websocket", ...(cookie !== undefined && { Cookie: cookie }) },
  });
  expect(res.status).toBe(101);
  const ws = res.webSocket!;
  ws.accept();
  const received: Message[] = [];
  const raw: Message[] = [];
  let wake = () => {};
  let isClosed = false;
  ws.addEventListener("message", (e) => {
    const m: Message = JSON.parse(e.data as string);
    raw.push(m);
    if (m.type === "welcome") {
      const { version: _, wake: __, unsaved: ___, ...rest } = m;
      received.push(rest);
    } else received.push(m);
    wake();
  });
  ws.addEventListener("close", () => {
    isClosed = true;
    wake();
  });
  const until = async (done: () => boolean) => {
    while (!done()) await new Promise<void>((r) => (wake = r));
  };
  return {
    ws,
    received,
    raw,
    send: (m: unknown) => ws.send(typeof m === "string" ? m : JSON.stringify(m)),
    // Resolves once `n` messages have been received (in total).
    count: (n: number) => until(() => received.length >= n).then(() => received),
    closed: () => until(() => isClosed),
    until,
    get isClosed() {
      return isClosed;
    },
  };
}

// Joins and waits for the welcome; returns the client and its color.
async function join(roomId: string, query = ""): Promise<Client & { color: number }> {
  const c = await connect(roomId, query);
  const [welcome] = await c.count(1);
  expect(welcome.type).toBe("welcome");
  return Object.assign(c, { color: welcome.color! });
}

describe("Worker routing (FR-2)", () => {
  it("rejects a room ID that is not well-formed with 400", async () => {
    for (const id of ["x", "abc", `${newId()}x`, `${newId().slice(1)}!`, `${newId()}/`]) {
      const res = await exports.default.fetch(`http://example.com/ws/${id}`, {
        headers: { Upgrade: "websocket" },
      });
      expect(res.status, id).toBe(400);
      await res.body?.cancel();
    }
  });

  it("answers 426 to a request that is not a WebSocket upgrade", async () => {
    const res = await exports.default.fetch(`http://example.com/ws/${newId()}`);
    expect(res.status).toBe(426);
    await res.body?.cancel();
  });

  it("room IDs that differ only in case are separate rooms", async () => {
    const id = `a${newId().slice(1)}`;
    const a = await join(id);
    const b = await join(`A${id.slice(1)}`);
    expect([a.color, b.color]).toEqual([0, 0]);
  });
});

describe("Room admission (FR-4, FR-10, FR-14, FR-25)", () => {
  it("admits 10 with distinct colors, refuses the 11th, and frees a slot on close", async () => {
    const id = newId();
    const ps: (Client & { color: number })[] = [];
    for (let i = 0; i < 10; i++) ps.push(await join(id));
    expect(ps.map((p) => p.color)).toEqual([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);

    const eleventh = await connect(id);
    expect(await eleventh.count(1)).toEqual([{ type: "full" }]);
    await eleventh.closed();

    // Nobody saw the refused tab (it never was a participant).
    const three = ps[3];
    three.ws.close(1000);
    for (const p of ps) if (p !== three) expect((await p.count(2))[1]).toEqual({ type: "hide", color: 3 });

    const late = await join(id);
    expect(late.color).toBe(3);
  });

  // A clean close fires both `close` and `error` on the server socket (002 T2).
  it("a leave sends one hide only, so a reused color is never hidden (D3)", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    a.ws.close(1000);
    await b.count(2);
    await sleep(100);
    const c = await join(id);
    expect(c.color).toBe(a.color);
    c.send({ type: "cursor", x: 1, y: 1 });
    expect(await b.count(3)).toEqual([
      { type: "welcome", color: b.color },
      { type: "hide", color: a.color },
      { type: "cursor", color: c.color, x: 1, y: 1 },
    ]);
    await sleep(100);
    expect(b.received).toHaveLength(3);
  });
});

describe("Forwarding (FR-11, FR-16, FR-17, FR-24)", () => {
  it("forwards cursor and hide with the sender's fixed color, never to the sender", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    a.send({ type: "cursor", x: 10, y: 20 });
    a.send({ type: "cursor", x: 0.5, y: 100000 });
    a.send({ type: "hide" });
    const expected = [
      { type: "cursor", color: a.color, x: 10, y: 20 },
      { type: "cursor", color: a.color, x: 0.5, y: 100000 },
      { type: "hide", color: a.color },
    ];
    expect((await b.count(4)).slice(1)).toEqual(expected);
    expect((await c.count(4)).slice(1)).toEqual(expected);

    // b's message reaching a proves the server has handled a's messages before it.
    b.send({ type: "cursor", x: 1, y: 2 });
    expect((await a.count(2)).slice(1)).toEqual([{ type: "cursor", color: b.color, x: 1, y: 2 }]);
  });

  it("discards invalid messages without replying and keeps the sender connected", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    for (const bad of [
      "not json",
      "[]",
      { type: "welcome", color: 0 },
      { type: "cursor", x: 1 },
      { type: "cursor", x: -1, y: 0 },
      { type: "cursor", x: 0, y: 100000.0001 },
      { type: "cursor", x: 1, y: 2, color: 5 },
      { type: "hide", color: 5 },
      { type: "cursor", x: 1, y: 2, pad: "x".repeat(1024) },
    ])
      a.send(bad);
    a.ws.send(new Uint8Array([123, 125]));
    a.send({ type: "cursor", x: 7, y: 8 });
    expect((await b.count(2)).slice(1)).toEqual([{ type: "cursor", color: a.color, x: 7, y: 8 }]);

    b.send({ type: "hide" });
    expect((await a.count(2)).slice(1)).toEqual([{ type: "hide", color: b.color }]);
    expect(a.isClosed).toBe(false);
  });

  it("does not forward the 31st update within 1 s, and forwards again after the window", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    for (let i = 1; i <= 31; i++) a.send({ type: "cursor", x: i, y: 0 });
    await sleep(1100);
    a.send({ type: "cursor", x: 999, y: 0 });
    const got = (await b.count(32)).slice(1);
    expect(got.map((m) => m.x)).toEqual([...Array.from({ length: 30 }, (_, i) => i + 1), 999]);
    expect(a.isClosed).toBe(false);
  });
});

describe("Room lifetime (FR-22)", () => {
  it("after everyone leaves, a rejoin gets a fresh room: color 0, nothing received", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    b.send({ type: "cursor", x: 5, y: 5 });
    await a.count(2);
    a.ws.close(1000);
    b.ws.close(1000);
    c.ws.close(1000);
    await vi.waitFor(() =>
      runInDurableObject(stubFor(id), (room) => expect(room.participants.size).toBe(0)),
    );

    const d = await join(id);
    expect(d.color).toBe(0);
    await sleep(100);
    expect(d.received).toHaveLength(1);
  });
});

describe("Heartbeat (FR-15, FR-25)", () => {
  // Spec 006 FR-11, plan D4: tick runs on a timer in memory, never the storage alarm.
  it("tick pings participants and removes stale ones with a hide", async () => {
    const id = newId();
    const stub = stubFor(id);
    const a = await join(id);
    const b = await join(id);

    // a has not answered for 16 s; b's lastSeenMs is set to 0 and then refreshed by a pong.
    await runInDurableObject(stub, (room) => {
      for (const p of room.participants.values()) p.lastSeenMs = p.color === a.color ? Date.now() - 16_000 : 0;
    });
    b.send({ type: "pong" });
    await vi.waitFor(() =>
      runInDurableObject(stub, (room) => {
        const att = [...room.participants.values()];
        expect(att.find((x) => x.color === b.color)!.lastSeenMs).toBeGreaterThan(0);
      }),
    );

    await runInDurableObject(stub, (room) => room.tick(Date.now()));
    const got = (await b.count(3)).slice(1);
    expect(got).toHaveLength(2);
    expect(got).toContainEqual({ type: "ping" });
    expect(got).toContainEqual({ type: "hide", color: a.color });
    await a.closed();
    expect(a.received).toHaveLength(1);

    // The last participant goes stale: removed.
    await runInDurableObject(stub, (room) => {
      for (const p of room.participants.values()) p.lastSeenMs = Date.now() - 16_000;
    });
    await runInDurableObject(stub, (room) => room.tick(Date.now()));
    await b.closed();
    expect(await runInDurableObject(stub, (room) => room.participants.size)).toBe(0);
  });

  it("the timer runs tick every PING_INTERVAL_MS while anyone is in the room, once however many join, and stops when it is empty", async () => {
    const id = newId();
    const stub = stubFor(id);
    vi.useFakeTimers({ toFake: ["setInterval", "clearInterval"] });
    try {
      const pass = (ms: number) => runInDurableObject(stub, () => void vi.advanceTimersByTime(ms));
      const empty = () => vi.waitFor(() => runInDurableObject(stub, (room) => expect(room.participants.size).toBe(0)));
      const a = await join(id);
      await pass(PING_INTERVAL_MS / 2);
      const b = await join(id); // starts no second timer, and does not put the first one off
      await pass(PING_INTERVAL_MS / 2 - 1);
      await sleep(50);
      expect([a.received.length, b.received.length]).toEqual([1, 1]);
      await pass(1);
      await a.count(2);
      await b.count(2);
      await pass(PING_INTERVAL_MS);
      expect((await a.count(3)).slice(1)).toEqual([{ type: "ping" }, { type: "ping" }]);
      expect((await b.count(3)).slice(1)).toEqual([{ type: "ping" }, { type: "ping" }]);
      a.ws.close(1000);
      b.ws.close(1000);
      await empty();
      expect(vi.getTimerCount()).toBe(0);
      const c = await join(id); // and starts again with the next participant
      await pass(PING_INTERVAL_MS);
      expect((await c.count(2))[1]).toEqual({ type: "ping" });
      c.ws.close(1000);
      await empty();
      expect(vi.getTimerCount()).toBe(0);
    } finally {
      vi.useRealTimers();
    }
  });

  it("a room somebody joined has no storage alarm and an empty storage, also after a tick and after everyone left (spec 006 FR-11)", async () => {
    const id = newId();
    const stub = stubFor(id);
    const kept = () => runInDurableObject(stub, async (_, s) => [await s.storage.getAlarm(), (await s.storage.list()).size]);
    const a = await join(id);
    const b = await join(id, `?tab=${newId()}&conn=0&seen=0`);
    expect(await kept()).toEqual([null, 0]);
    await runInDurableObject(stub, (room) => room.tick(Date.now()));
    expect(await kept()).toEqual([null, 0]);
    a.ws.close(1000);
    b.ws.close(1000);
    await vi.waitFor(() => runInDurableObject(stub, (room) => expect(room.participants.size).toBe(0)));
    expect(await kept()).toEqual([null, 0]);
  });
});

// Spec 002 (T3)
const start = (x: number, y: number, color = 0, width = 4) => ({ type: "start", color, width, points: [x, y] });
const pts = (...points: number[]) => ({ type: "points", points });
const END = { type: "end" };
const cursorFrom = (c: { color: number }, x: number, y: number) => ({ type: "cursor", color: c.color, x, y });

// Adds n finished strokes to the room directly (filling it through the protocol would
// take seconds under FR-27).
const seedStrokes = (id: string, n: number) =>
  runInDurableObject(stubFor(id), (room) => {
    for (let i = 0; i < n; i++) {
      const stroke = room.nextStroke++;
      const json = JSON.stringify({ type: "start", stroke, color: 0, width: 2, points: [0, 0] });
      room.strokes.set(stroke, { color: 0, width: 2, points: null, json, length: 0, runs: [] });
    }
  });

describe("Strokes (spec 002 FR-15 to FR-19)", () => {
  it("answers a start with accepted(0) and forwards start, points and end with the number, never to the drawer", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    a.send(start(1, 2, 5, 8));
    a.send(pts(3, 4, 5.5, 6));
    a.send(END);
    const expected = [
      { type: "start", stroke: 0, color: 5, width: 8, points: [1, 2] },
      { type: "points", stroke: 0, points: [3, 4, 5.5, 6] },
      { type: "end", stroke: 0 },
    ];
    expect((await b.count(4)).slice(1)).toEqual(expected);
    expect((await c.count(4)).slice(1)).toEqual(expected);

    // b's cursor reaching a proves the server handled a's messages before it.
    b.send({ type: "cursor", x: 1, y: 2 });
    expect(await a.count(3)).toEqual([
      { type: "welcome", color: a.color },
      { type: "accepted", stroke: 0 },
      cursorFrom(b, 1, 2),
    ]);
  });

  it("numbers strokes in the order their starts are accepted, across drawers (FR-18)", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    a.send(start(1, 1, 3));
    await a.count(2);
    b.send(start(2, 2, 7));
    await b.count(3);
    a.send(END);
    a.send(start(3, 3, 3));
    expect((await a.count(4)).slice(1)).toEqual([
      { type: "accepted", stroke: 0 },
      { type: "start", stroke: 1, color: 7, width: 4, points: [2, 2] },
      { type: "accepted", stroke: 2 },
    ]);
    expect((await b.count(3)).slice(1, 3)).toEqual([
      { type: "start", stroke: 0, color: 3, width: 4, points: [1, 1] },
      { type: "accepted", stroke: 1 },
    ]);
    expect((await c.count(5)).slice(1)).toEqual([
      { type: "start", stroke: 0, color: 3, width: 4, points: [1, 1] },
      { type: "start", stroke: 1, color: 7, width: 4, points: [2, 2] },
      { type: "end", stroke: 0 },
      { type: "start", stroke: 2, color: 3, width: 4, points: [3, 3] },
    ]);
    await sleep(100);
    expect(b.received).toHaveLength(5); // b also got a's end and start 2, after accepted(1)
  });

  it("sends a joiner every finished stroke with all its points plus end, a stroke in progress as drawn so far, then its next points (FR-19)", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    a.send(start(1, 2, 2, 2));
    a.send(pts(3, 4));
    a.send(pts(5, 6));
    a.send(END);
    await b.count(5);
    b.send(start(10, 10, 9, 8));
    b.send(pts(11, 11.5));
    await a.count(4); // welcome, accepted(0), b's start and points

    const c = await join(id);
    expect(await c.count(4)).toEqual([
      { type: "welcome", color: c.color },
      { type: "start", stroke: 0, color: 2, width: 2, points: [1, 2, 3, 4, 5, 6] },
      { type: "end", stroke: 0 },
      { type: "start", stroke: 1, color: 9, width: 8, points: [10, 10, 11, 11.5] },
    ]);
    b.send(pts(12, 12));
    b.send(END);
    expect((await c.count(6)).slice(4)).toEqual([
      { type: "points", stroke: 1, points: [12, 12] },
      { type: "end", stroke: 1 },
    ]);
    await a.count(6);
    await sleep(100);
    expect(c.received).toHaveLength(6);
  });
});

describe("Strokes when a drawer is removed and when the room ends (spec 002 FR-20, FR-21)", () => {
  it("a clean leave mid-stroke sends end(n) then hide, and a new joiner sees the stroke finished", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    a.send(start(1, 1));
    a.send(pts(2, 2));
    await b.count(3);
    a.ws.close(1000);
    expect((await b.count(5)).slice(3)).toEqual([
      { type: "end", stroke: 0 },
      { type: "hide", color: a.color },
    ]);
    const c = await join(id);
    expect(await c.count(3)).toEqual([
      { type: "welcome", color: c.color },
      { type: "start", stroke: 0, color: 0, width: 4, points: [1, 1, 2, 2] },
      { type: "end", stroke: 0 },
    ]);
  });

  it("a stale removal mid-stroke sends end(n) then hide", async () => {
    const id = newId();
    const stub = stubFor(id);
    const a = await join(id);
    const b = await join(id);
    a.send(start(1, 1));
    a.send(pts(2, 2));
    await b.count(3);
    await runInDurableObject(stub, (room) => {
      for (const p of room.participants.values()) if (p.color === a.color) p.lastSeenMs = Date.now() - 16_000;
    });
    await runInDurableObject(stub, (room) => room.tick(Date.now()));
    await a.closed();
    const got = (await b.count(6)).slice(3);
    expect(got).toContainEqual({ type: "ping" });
    expect(got.filter((m) => m.type !== "ping")).toEqual([
      { type: "end", stroke: 0 },
      { type: "hide", color: a.color },
    ]);
  });

  it("after everyone leaves, a rejoin gets the finished strokes, the one its drawer left in progress included (spec 006 FR-1, FR-2)", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    a.send(start(1, 1));
    a.send(END);
    b.send(start(2, 2));
    await a.count(3); // welcome, accepted(0), b's start
    await b.count(4); // welcome, a's start and end, accepted(1)
    a.ws.close(1000);
    b.ws.close(1000);
    await vi.waitFor(() =>
      runInDurableObject(stubFor(id), (room) => expect(room.participants.size).toBe(0)),
    );

    const d = await join(id);
    await d.count(5);
    await sleep(100);
    expect(d.received).toEqual([
      { type: "welcome", color: 0 },
      { type: "start", stroke: 0, color: 0, width: 4, points: [1, 1] },
      { type: "end", stroke: 0 },
      { type: "start", stroke: 1, color: 0, width: 4, points: [2, 2] },
      { type: "end", stroke: 1 },
    ]);
  });
});

describe("Untrusted stroke messages (spec 002 FR-22, FR-25, FR-26)", () => {
  it("discards each invalid stroke message without replying and keeps the sender connected", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const p200 = Array.from({ length: 400 }, (_, i) => i % 10);
    for (const bad of [
      "not json",
      { type: "start", color: 10, width: 4, points: [1, 1] },
      { type: "start", color: 0, width: 3, points: [1, 1] },
      { type: "start", color: 0, width: 4, points: [1, 1, 2, 2] },
      { type: "start", color: 0, width: 4, points: [100000.5, 1] },
      { type: "start", color: 0, width: 4, points: [1, 1], stroke: 0 },
      { type: "start", color: 0, width: 4, points: [1, 1], pad: "x".repeat(1024) },
      pts(1, 1), // no stroke in progress
      END,
    ])
      a.send(bad);
    a.send(start(1, 1)); // accepted: stroke 0
    for (const bad of [
      start(2, 2), // a start while drawing
      pts(1, -1),
      pts(1),
      { type: "points", points: [] },
      { type: "end", stroke: 0 },
    ])
      a.send(bad);
    a.send(pts(...p200));
    a.send(pts(...p200));
    a.send(pts(...p200.slice(0, 198))); // 1 + 200 + 200 + 99 = 500 points (FR-22)
    a.send(pts(5, 5)); // the 501st point
    b.send(END); // not b's stroke
    b.send(pts(5, 5));
    a.send(END);

    expect((await b.count(6)).slice(1)).toEqual([
      { type: "start", stroke: 0, color: 0, width: 4, points: [1, 1] },
      { type: "points", stroke: 0, points: p200 },
      { type: "points", stroke: 0, points: p200 },
      { type: "points", stroke: 0, points: p200.slice(0, 198) },
      { type: "end", stroke: 0 },
    ]);
    b.send({ type: "cursor", x: 1, y: 2 });
    expect(await a.count(3)).toEqual([
      { type: "welcome", color: a.color },
      { type: "accepted", stroke: 0 },
      cursorFrom(b, 1, 2),
    ]);
    await sleep(100);
    expect(b.received).toHaveLength(6);
    expect(a.isClosed).toBe(false);
    expect(b.isClosed).toBe(false);
  });

  it("at 500 strokes answers a start with refused to the sender only, keeps it connected, and refuses before FR-27", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    await seedStrokes(id, 498);
    b.send(start(1, 1));
    b.send(END);
    await a.count(3); // welcome, b's start(498) and end
    // 30 accepted messages from a (start 499, 28 points, end), then two starts on a full room.
    a.send(start(2, 2));
    for (let i = 0; i < 28; i++) a.send(pts(i, i));
    a.send(END);
    a.send(start(3, 3));
    a.send(start(4, 4));
    expect((await a.count(6)).slice(3)).toEqual([
      { type: "accepted", stroke: 499 },
      { type: "refused" },
      { type: "refused" },
    ]);
    const got = (await b.count(32)).slice(2);
    expect(got[0]).toEqual({ type: "start", stroke: 499, color: 0, width: 4, points: [2, 2] });
    expect(got.slice(1, 29).map((m) => m.type)).toEqual(Array(28).fill("points"));
    expect(got[29]).toEqual({ type: "end", stroke: 499 });

    a.send({ type: "cursor", x: 1, y: 2 });
    expect((await b.count(33))[32]).toEqual(cursorFrom(a, 1, 2));
    expect(a.isClosed).toBe(false);
    expect(a.received).toHaveLength(6);
  });

  it("two starts racing for the 500th stroke: one accepted, the other refused and never seen", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    await seedStrokes(id, 499);
    a.send(start(1, 1, 1));
    b.send(start(2, 2, 2));
    const reply = async (x: Client) => {
      while (!x.received.some((m) => m.type === "accepted" || m.type === "refused")) await x.count(x.received.length + 1);
      return x.received.find((m) => m.type === "accepted" || m.type === "refused")!;
    };
    const [ra, rb] = [await reply(a), await reply(b)];
    expect([ra, rb]).toContainEqual({ type: "accepted", stroke: 499 });
    expect([ra, rb]).toContainEqual({ type: "refused" });
    const [winner, loser] = ra.type === "accepted" ? [a, b] : [b, a];
    const seen = { type: "start", stroke: 499, color: winner === a ? 1 : 2, width: 4, points: winner === a ? [1, 1] : [2, 2] };
    expect((await c.count(2))[1]).toEqual(seen);
    // The loser gets the winner's start (before or after its refusal), nothing else.
    expect((await loser.count(3)).slice(1)).toContainEqual(seen);
    expect(loser.received.slice(1)).toContainEqual({ type: "refused" });
    await sleep(100);
    expect(c.received).toHaveLength(2);
    expect(winner.received).toHaveLength(2);
    expect(loser.received).toHaveLength(3);
  });
});

describe("Stroke message rate (spec 002 FR-27)", () => {
  it("the 31st accepted stroke message within 1 s ends the sender's connection, as a clean leave", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    a.send(start(0, 0));
    for (let i = 1; i <= 29; i++) {
      a.send(pts(i, i));
      if (i % 6 === 0) a.send("not json"); // discarded: not counted
      if (i === 10) a.send(start(1, 1)); // discarded (already drawing): not counted
    }
    a.send(pts(30, 30)); // the 31st message that FR-25 and FR-26 let through
    await a.closed();
    const got = (await b.count(33)).slice(1);
    expect(got[0]).toEqual({ type: "start", stroke: 0, color: 0, width: 4, points: [0, 0] });
    expect(got.slice(1, 30)).toEqual(Array.from({ length: 29 }, (_, i) => ({ type: "points", stroke: 0, points: [i + 1, i + 1] })));
    expect(got.slice(30)).toEqual([
      { type: "end", stroke: 0 },
      { type: "hide", color: a.color },
    ]);
    expect(a.received).toEqual([
      { type: "welcome", color: a.color },
      { type: "accepted", stroke: 0 },
    ]);

    // a no longer counts toward the 10: its color is free again; the stroke ends at its last accepted point.
    const c = await join(id);
    expect(c.color).toBe(a.color);
    expect(await c.count(3)).toEqual([
      { type: "welcome", color: c.color },
      { type: "start", stroke: 0, color: 0, width: 4, points: Array.from({ length: 30 }, (_, i) => [i, i]).flat() },
      { type: "end", stroke: 0 },
    ]);
  });

  it("cursor updates do not count toward FR-27 and a cursor flood is still only discarded (spec 001 FR-17)", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    for (let i = 1; i <= 35; i++) a.send({ type: "cursor", x: i, y: 0 });
    a.send(start(0, 0));
    for (let i = 1; i <= 29; i++) a.send(pts(i, i));
    const got = (await b.count(61)).slice(1);
    expect(got.filter((m) => m.type === "cursor").map((m) => m.x)).toEqual(Array.from({ length: 30 }, (_, i) => i + 1));
    expect(got.filter((m) => m.type !== "cursor")).toHaveLength(30);
    b.send({ type: "hide" });
    expect((await a.count(3))[2]).toEqual({ type: "hide", color: b.color });
    expect(a.isClosed).toBe(false);
  });
});

// Spec 003 (T2)
// Spec 005 FR-22: every erase carries parts; "" removes the whole stroke (spec 003's removal).
const erase = (...strokes: unknown[]) => ({ type: "erase", strokes, parts: strokes.map(() => "") });
const MAX_ID = Number.MAX_SAFE_INTEGER;
const finished = (stroke: number, x: number, color = 0, width = 4) => [
  { type: "start", stroke, color, width, points: [x, x] },
  { type: "end", stroke },
];

describe("Erasing (spec 003 FR-14 to FR-17, FR-29)", () => {
  it("removes finished strokes, forwards exactly the removed identities to the others and nothing to the eraser; a joiner never sees them", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    for (const x of [1, 2, 3]) {
      a.send(start(x, x));
      a.send(END);
    }
    await b.count(7);
    await c.count(7);
    b.send(erase(1, 0)); // anyone can erase anyone's stroke
    expect((await a.count(5))[4]).toEqual(erase(1, 0));
    expect((await c.count(8))[7]).toEqual(erase(1, 0));
    a.send({ type: "cursor", x: 1, y: 1 });
    expect((await b.count(8))[7]).toEqual(cursorFrom(a, 1, 1)); // nothing came back to b before it

    // Stroke 2 keeps its identity; a new stroke gets 3 (never reused).
    const d = await join(id);
    expect(await d.count(3)).toEqual([{ type: "welcome", color: d.color }, ...finished(2, 3)]);
    a.send(start(4, 4));
    expect((await a.count(6))[5]).toEqual({ type: "accepted", stroke: 3 });
    expect((await d.count(4))[3]).toEqual({ type: "start", stroke: 3, color: 0, width: 4, points: [4, 4] });
    await sleep(100);
    expect(b.received).toHaveLength(9);
    expect(b.isClosed).toBe(false);
  });

  it("ignores identities never given, already erased or in progress, applies the rest, sends nothing back and keeps the sender connected (FR-17)", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    a.send(start(1, 1));
    a.send(END);
    await b.count(3);
    b.send(start(2, 2)); // stroke 1, in progress
    await b.count(4);
    a.send(erase(5, 1, 0, MAX_ID));
    expect((await c.count(5))[4]).toEqual(erase(0));
    a.send(erase(0)); // already erased
    a.send(erase(1)); // in progress
    a.send(erase(7, 2)); // never given
    a.send({ type: "cursor", x: 1, y: 1 });
    expect((await c.count(6))[5]).toEqual(cursorFrom(a, 1, 1));
    expect((await b.count(6)).slice(4)).toEqual([erase(0), cursorFrom(a, 1, 1)]);
    b.send(pts(3, 3));
    b.send(END);
    await c.count(8);
    const d = await join(id);
    expect(await d.count(3)).toEqual([
      { type: "welcome", color: d.color },
      { type: "start", stroke: 1, color: 0, width: 4, points: [2, 2, 3, 3] },
      { type: "end", stroke: 1 },
    ]);
    expect(await a.count(5)).toEqual([
      { type: "welcome", color: a.color },
      { type: "accepted", stroke: 0 },
      { type: "start", stroke: 1, color: 0, width: 4, points: [2, 2] },
      { type: "points", stroke: 1, points: [3, 3] },
      { type: "end", stroke: 1 },
    ]);
    await sleep(100);
    expect(a.received).toHaveLength(5);
    expect(a.isClosed).toBe(false);
  });

  it("two participants erase the same stroke: it is forwarded once, the second removal is ignored", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    c.send(start(1, 1));
    c.send(END);
    await a.count(3);
    await b.count(3);
    a.send(erase(0));
    b.send(erase(0));
    expect((await c.count(3))[2]).toEqual(erase(0));
    await sleep(100);
    c.send({ type: "cursor", x: 1, y: 1 });
    await a.count(4);
    await b.count(4);
    const erases = [...a.received, ...b.received, ...c.received].filter((m) => m.type === "erase");
    expect(erases).toEqual([
      erase(0),
      erase(0),
    ]); // c's, plus one of a or b from the other
  });

  it("a repeated erase after new strokes removes nothing (FR-29)", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    a.send(start(1, 1));
    a.send(END);
    a.send(erase(0));
    a.send(start(2, 2));
    a.send(END);
    a.send(erase(0));
    a.send({ type: "cursor", x: 1, y: 1 });
    expect(await b.count(7)).toEqual([
      { type: "welcome", color: b.color },
      ...finished(0, 1),
      erase(0),
      ...finished(1, 2),
      cursorFrom(a, 1, 1),
    ]);
    const c = await join(id);
    expect(await c.count(3)).toEqual([{ type: "welcome", color: c.color }, ...finished(1, 2)]);
  });
});

describe("Erasing in a full room (spec 003 FR-18, FR-28, FR-29)", () => {
  it("at 500 strokes a start is refused; after one erase a start is accepted with identity 500", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    await seedStrokes(id, 500);
    a.send(start(1, 1));
    expect((await a.count(2))[1]).toEqual({ type: "refused" });
    a.send(erase(500)); // the refused start got no identity
    a.send(erase(7));
    a.send(start(2, 2));
    expect((await a.count(3))[2]).toEqual({ type: "accepted", stroke: 500 });
    expect((await b.count(3)).slice(1)).toEqual([
      erase(7),
      { type: "start", stroke: 500, color: 0, width: 4, points: [2, 2] },
    ]);
    expect(await runInDurableObject(stubFor(id), (room) => room.strokes.size)).toBe(500);
  });
});

describe("Untrusted and flooding erase messages (spec 003 FR-20, FR-21, FR-22)", () => {
  it("discards each malformed erase without applying or counting it, and keeps the sender connected", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    await seedStrokes(id, 1);
    for (const bad of [
      erase(),
      erase(...Array.from({ length: 11 }, (_, i) => i)),
      erase(-1),
      erase(1.5),
      erase("0"),
      erase(MAX_ID + 1),
      erase(null),
      { type: "erase", strokes: [0], parts: [""], stroke: 0 },
      { type: "erase" },
      { type: "erase", strokes: 0, parts: [""] },
      { type: "erase", strokes: [0] }, // spec 005 FR-22: no parts
      JSON.stringify(erase(0)).slice(0, -1).padEnd(1024) + "}", // 1025 bytes
    ])
      a.send(bad);
    for (let i = 0; i < 29; i++) a.send(erase(999)); // ignored names still count (FR-21)
    a.send(erase(0)); // the 30th counted message: accepted
    a.send({ type: "cursor", x: 1, y: 1 });
    expect((await b.count(3)).slice(1)).toEqual([erase(0), cursorFrom(a, 1, 1)]);
    expect(a.isClosed).toBe(false);
    expect(a.received).toHaveLength(1);
  });

  it("erase messages count toward FR-27 with stroke messages: the 31st within 1 s ends the connection and is not applied", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    await seedStrokes(id, 1);
    a.send(start(1, 1));
    a.send(END);
    for (let i = 0; i < 28; i++) a.send(erase(999));
    a.send(erase(0)); // the 31st
    await a.closed();
    expect(await b.count(4)).toEqual([{ type: "welcome", color: b.color }, ...finished(1, 1), { type: "hide", color: a.color }]);
    const c = await join(id);
    expect(await c.count(5)).toEqual([
      { type: "welcome", color: c.color },
      { type: "start", stroke: 0, color: 0, width: 2, points: [0, 0] },
      { type: "end", stroke: 0 },
      ...finished(1, 1),
    ]);
    await sleep(100);
    expect(b.received).toHaveLength(4);
  });
});

describe("Stroke identities when the room ends (spec 003 FR-29)", () => {
  it("after everyone leaves, a new stroke gets an identity above every earlier one, and the earlier strokes are on the board (spec 006 FR-1, FR-24)", async () => {
    const id = newId();
    const a = await join(id);
    a.send(start(1, 1));
    a.send(END);
    a.send(start(2, 2));
    a.send(END);
    a.send(erase(0));
    await a.count(3);
    a.ws.close(1000);
    await vi.waitFor(() => runInDurableObject(stubFor(id), (room) => expect(room.participants.size).toBe(0)));
    const d = await join(id);
    d.send(start(3, 3));
    const got = await d.count(4);
    expect(got).toEqual([{ type: "welcome", color: 0 }, ...finished(1, 2), { type: "accepted", stroke: got[3].stroke }]);
    expect(got[3].stroke).toBeGreaterThan(1);
  });
});

// Spec 004 (T2): keyed joins. A tab key has the room ID format (plan D1).
const as = (tab: string, conn: number, seen = 0) => `?tab=${tab}&conn=${conn}&seen=${seen}`;
const READY = { type: "ready" };
const welcomeOf = (c: Client) => c.received[0];

describe("Keyed joins (spec 004 FR-17, FR-22; plan D1, D3, D5)", () => {
  it("a keyed welcome carries the room life and the board ends with ready; a keyless join gets neither", async () => {
    const id = newId();
    const k = newId();
    const a = await join(id, as(k, 0));
    const life = welcomeOf(a).life!;
    expect(welcomeOf(a)).toEqual({ type: "welcome", color: 0, life });
    expect(Number.isSafeInteger(life) && life >= 0).toBe(true);
    a.send(start(1, 1));
    a.send(END);
    expect(await a.count(3)).toEqual([welcomeOf(a), READY, { type: "accepted", stroke: 0 }]);

    const b = await join(id);
    const c = await join(id, as(newId(), 0));
    expect(await c.count(4)).toEqual([{ type: "welcome", color: 2, life }, ...finished(0, 1), READY]);
    await sleep(100);
    expect(b.received).toEqual([{ type: "welcome", color: 1 }, ...finished(0, 1)]);
  });

  it("conn 1 removes conn 0 before its welcome: the others get end and hide, conn 0 is closed and ignored, conn 1 gets the board and ready with the cut", async () => {
    const id = newId();
    const k = newId();
    const a0 = await join(id, as(k, 0));
    const b = await join(id);
    a0.send(start(1, 1));
    a0.send(pts(2, 2));
    await b.count(3);
    const a1 = await join(id, as(k, 1, 1));
    try {
      a0.send(pts(9, 9)); // arrives, if at all, after the removal: never applied
      a0.send(END);
    } catch {
      // already closed on this side
    }
    await a0.closed();
    expect(await a1.count(4)).toEqual([
      { type: "welcome", color: a0.color, life: welcomeOf(a0).life },
      { type: "start", stroke: 0, color: 0, width: 4, points: [1, 1, 2, 2] },
      { type: "end", stroke: 0 },
      { type: "ready", stroke: 0, count: 2 },
    ]);
    expect((await b.count(5)).slice(3)).toEqual([
      { type: "end", stroke: 0 },
      { type: "hide", color: a0.color },
    ]);
    a1.send({ type: "cursor", x: 1, y: 1 });
    expect((await b.count(6))[5]).toEqual(cursorFrom(a1, 1, 1));
    await sleep(100);
    expect(b.received).toHaveLength(6);
    expect(a1.received).toHaveLength(4);
    const c = await join(id);
    expect(await c.count(3)).toEqual([
      { type: "welcome", color: c.color },
      { type: "start", stroke: 0, color: 0, width: 4, points: [1, 1, 2, 2] },
      { type: "end", stroke: 0 },
    ]);
  });

  it("the tab's own earlier connection does not count toward the 10; with 10 others the room stays full and keeps everyone (FR-4, FR-5)", async () => {
    const id = newId();
    const k = newId();
    const a0 = await join(id, as(k, 0));
    const others: Client[] = [];
    for (let i = 0; i < 9; i++) others.push(await join(id));
    const a1 = await join(id, as(k, 1));
    expect(a1.color).toBe(a0.color);
    await a0.closed();
    for (const o of others) expect((await o.count(2))[1]).toEqual({ type: "hide", color: a0.color });

    // a1 is live and not earlier than any of these: each sees 10 others.
    for (const q of [as(k, 0), as(newId(), 2), ""]) {
      const x = await connect(id, q);
      expect(await x.count(1), q).toEqual([{ type: "full" }]);
      await x.closed();
    }
    a1.send({ type: "cursor", x: 1, y: 1 });
    for (const o of others) expect((await o.count(3))[2]).toEqual(cursorFrom(a1, 1, 1));
    await sleep(100);
    expect(a1.isClosed).toBe(false);
    for (const o of others) expect(o.received).toHaveLength(3);
  });

  it("a late join (conn 0 after conn 1), the same conn again, another key or no key remove nobody (P10)", async () => {
    const id = newId();
    const k = newId();
    const a1 = await join(id, as(k, 1));
    const b = await join(id, as(newId(), 5));
    const c = await join(id);
    const same = await join(id, as(k, 1)); // not earlier than conn 1: equal
    const late = await join(id, as(k, 0)); // admitted after conn 1: neither is earlier than it
    const all = [a1, b, c, same, late];
    expect(all.map((x) => x.color)).toEqual([0, 1, 2, 3, 4]);
    a1.send({ type: "cursor", x: 1, y: 1 });
    for (const x of [b, late, same]) expect((await x.count(3))[2]).toEqual(cursorFrom(a1, 1, 1));
    expect((await c.count(2))[1]).toEqual(cursorFrom(a1, 1, 1));
    await sleep(100);
    for (const x of all) {
      expect(x.isClosed).toBe(false);
      expect(x.received.filter((m) => m.type === "hide")).toEqual([]);
    }
  });

  it("a lone tab's readmission keeps the board and the room life; after everyone leaves they are the same too, the missed answers are replayed and a new stroke gets an identity never given before (spec 006 FR-1, FR-8, FR-24)", async () => {
    const id = newId();
    const k = newId();
    const a0 = await join(id, as(k, 0));
    a0.send(start(1, 1));
    a0.send(END);
    await a0.count(3); // welcome, ready, accepted(0)
    const life = welcomeOf(a0).life;
    const a1 = await join(id, as(k, 1, 1));
    expect(await a1.count(4)).toEqual([{ type: "welcome", color: 0, life }, ...finished(0, 1), READY]);
    await a0.closed();

    a1.ws.close(1000);
    await vi.waitFor(() => runInDurableObject(stubFor(id), (room) => expect(room.participants.size).toBe(0)));
    const a2 = await join(id, as(k, 2, 0)); // seen 0: accepted(0) is replayed
    a2.send(start(2, 2));
    const got = await a2.count(6);
    expect(got).toEqual([
      { type: "welcome", color: 0, life },
      { type: "accepted", stroke: 0 },
      ...finished(0, 1),
      READY,
      { type: "accepted", stroke: got[5].stroke },
    ]);
    expect(got[5].stroke).toBeGreaterThan(0);
  });

  it("replays the answers to the tab's starts from seen, right after welcome and before the board (FR-13)", async () => {
    const id = newId();
    const k = newId();
    const a0 = await join(id, as(k, 0));
    a0.send(start(1, 1));
    a0.send(END);
    a0.send(start(2, 2));
    a0.send(END);
    await a0.count(4); // welcome, ready, accepted(0), accepted(1)
    await seedStrokes(id, 498);
    a0.send(start(3, 3));
    expect((await a0.count(5))[4]).toEqual({ type: "refused" });
    await runInDurableObject(stubFor(id), (room) => {
      for (let s = 2; s < 500; s++) room.strokes.delete(s);
    });
    a0.send(start(4, 4)); // left in progress: conn 1's join cuts it
    expect((await a0.count(6))[5]).toEqual({ type: "accepted", stroke: 500 });

    const board = [...finished(0, 1), ...finished(1, 2), ...finished(500, 4)];
    const cut = { type: "ready", stroke: 500, count: 1 };
    const welcome = { type: "welcome", color: 0, life: welcomeOf(a0).life };
    const a1 = await join(id, as(k, 1, 0));
    expect(await a1.count(12)).toEqual([
      welcome,
      { type: "accepted", stroke: 0 },
      { type: "accepted", stroke: 1 },
      { type: "refused" },
      { type: "accepted", stroke: 500 },
      ...board,
      cut,
    ]);
    const a2 = await join(id, as(k, 2, 2));
    expect(await a2.count(10)).toEqual([welcome, { type: "refused" }, { type: "accepted", stroke: 500 }, ...board, cut]);
    const a3 = await join(id, as(k, 3, 9)); // beyond the end
    expect(await a3.count(8)).toEqual([welcome, ...board, cut]);
    await sleep(100);
    expect([a1, a2, a3].map((x) => x.received.length)).toEqual([12, 10, 8]);
  });

  it("numbers a tab's starts from its seen at its first join in the room life (FR-13, plan Algorithm: Join)", async () => {
    const id = newId();
    const k = newId();
    const a0 = await join(id, as(k, 0, 5)); // 5 answers seen in an earlier room life
    a0.send(start(1, 1));
    a0.send(END);
    await a0.count(3); // welcome, ready, accepted(0): the tab's start number 5
    const welcome = { type: "welcome", color: 0, life: welcomeOf(a0).life };
    const a1 = await join(id, as(k, 1, 5));
    expect(await a1.count(5)).toEqual([welcome, { type: "accepted", stroke: 0 }, ...finished(0, 1), READY]);
    const a2 = await join(id, as(k, 2, 6));
    expect(await a2.count(4)).toEqual([welcome, ...finished(0, 1), READY]);
    await sleep(100);
    expect([a1, a2].map((x) => x.received.length)).toEqual([5, 4]);
  });

  it("records the cut when a stale connection is removed by the heartbeat, and ready names it (FR-14)", async () => {
    const id = newId();
    const stub = stubFor(id);
    const k = newId();
    const a0 = await join(id, as(k, 0));
    const b = await join(id);
    a0.send(start(1, 1));
    a0.send(pts(2, 2, 3, 3));
    await b.count(3);
    await runInDurableObject(stub, (room) => {
      for (const p of room.participants.values()) if (p.color === a0.color) p.lastSeenMs = Date.now() - 16_000;
    });
    await runInDurableObject(stub, (room) => room.tick(Date.now()));
    await a0.closed();
    const a1 = await join(id, as(k, 1, 1));
    expect(await a1.count(4)).toEqual([
      { type: "welcome", color: a0.color, life: welcomeOf(a0).life },
      { type: "start", stroke: 0, color: 0, width: 4, points: [1, 1, 2, 2, 3, 3] },
      { type: "end", stroke: 0 },
      { type: "ready", stroke: 0, count: 3 },
    ]);
  });

  it("keeps a tab's last 1000 answers and the logs of at most 100 tabs with no live connection (plan D4, Q1)", async () => {
    const id = newId();
    const stub = stubFor(id);
    const k = newId();
    const a = await join(id, as(k, 0));
    await runInDurableObject(stub, (room) => {
      room.tabs.set(k, { first: 0, answers: Array(1000).fill(null), cut: null, left: null, restart: false });
    });
    a.send(start(1, 1));
    await a.count(3);
    expect(await runInDurableObject(stub, (room) => room.tabs.get(k))).toEqual({
      first: 1,
      answers: [...Array(999).fill(null), 0],
      cut: null,
      left: null,
      restart: false,
    });

    // 101 departed tabs' logs, newer than a's: a new tab's join drops only that of the one that left longest ago,
    // not the oldest created (spec 006 FR-22, Q26).
    const departed = Array.from({ length: 101 }, () => newId());
    await runInDurableObject(stub, (room) => {
      for (const [i, t] of departed.entries()) room.tabs.set(t, { first: 0, answers: [], cut: null, left: 1000 + ((i + 50) % 101), restart: false });
    });
    const kb = newId();
    await join(id, as(kb, 0));
    expect(await runInDurableObject(stub, (room) => [...room.tabs.keys()])).toEqual([k, ...departed.filter((_, i) => i !== 51), kb]);
  });

  it("answers 400 to a malformed join query and leaves the room untouched", async () => {
    const id = newId();
    const k = newId();
    for (const q of [
      `?tab=${k}`,
      `?tab=${k}&conn=0`,
      `?tab=${k}&conn=0&seen=0&x=1`,
      `?tab=${k.slice(1)}&conn=0&seen=0`,
      `?tab=${k}&conn=01&seen=0`,
      `?tab=${k}&conn=0&seen=-1`,
      "?x",
    ]) {
      // Spec 005: with v, so only spec 004's rule refuses them.
      const res = await exports.default.fetch(`http://example.com/ws/${id}${withV(q)}`, { headers: { Upgrade: "websocket" } });
      expect(res.status, q).toBe(400);
      expect(await res.text()).toBe("Invalid join");
    }
    expect((await join(id, as(k, 0))).color).toBe(0);
  });
});

// Spec 005 (T2): versions at the entry (plan D7).
const upgrade = (id: string, query: string) =>
  exports.default.fetch(`http://example.com/ws/${id}${query}`, { headers: { Upgrade: "websocket" } });
const OUTDATED = { type: "outdated", version: VERSION };

describe("Versions (spec 005 FR-32, FR-36; plan D7)", () => {
  it("answers 400 to a join without v, keyless or with spec 004's keyed query, and leaves the room untouched", async () => {
    const id = newId();
    const k = newId();
    for (const q of ["", `?tab=${k}&conn=0&seen=0`, "?v=", `?v=${"a".repeat(65)}`, "?v=a.b", "?v=dev&v=dev", `?tab=${k}&conn=0&seen=0&v=dev&v=dev`]) {
      const res = await upgrade(id, q);
      expect(res.status, q).toBe(400);
      expect(await res.text()).toBe("Invalid join");
    }
    expect(await runInDurableObject(stubFor(id), (room) => [room.participants.size, room.life, room.tabs.size])).toEqual([0, null, 0]);
    const a = await join(id, as(k, 0));
    expect(a.color).toBe(0);
    expect(await a.count(2)).toEqual([welcomeOf(a), READY]);
  });

  it("states the server's version in every welcome, keyed and keyless", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id, as(newId(), 0));
    expect(a.raw[0]).toEqual({ type: "welcome", color: 0, unsaved: false, version: VERSION });
    expect(b.raw[0]).toEqual({ type: "welcome", color: 1, life: welcomeOf(b).life, wake: b.raw[0].wake, unsaved: false, version: VERSION });
    expect(Number.isSafeInteger(b.raw[0].wake) && b.raw[0].wake! > 0).toBe(true); // spec 006 FR-31; 0 means none
  });

  it("another version gets outdated with the server's version, then the socket is closed; the room never sees it", async () => {
    const id = newId();
    const k = newId();
    const a0 = await join(id, as(k, 0));
    const b = await join(id);
    a0.send(start(1, 1)); // in progress: a removal of a0 would show as end + hide
    await b.count(2);
    for (const [q, v] of [["", "other"], [as(k, 1, 1), "other"], [as(newId(), 0), "x"], ["", "dev2"], ["", "DEV"]] as const) {
      const x = await connect(id, q, v);
      expect(await x.count(1), `${q} ${v}`).toEqual([OUTDATED]);
      try {
        x.send({ type: "cursor", x: 5, y: 5 }); // never applied
        x.send(start(9, 9));
        x.send(erase(0));
      } catch {
        // already closed on this side
      }
      await x.closed();
      expect(x.received).toEqual([OUTDATED]);
    }
    await sleep(100);
    // Nobody was told anything; the tab's conn 0 stayed (not removed by its own conn 1 of another version).
    expect(b.received).toEqual([{ type: "welcome", color: 1 }, { type: "start", stroke: 0, color: 0, width: 4, points: [1, 1] }]);
    expect(a0.isClosed).toBe(false);
    expect(await runInDurableObject(stubFor(id), (room) => [room.participants.size, room.strokes.size, [...room.tabs.keys()]])).toEqual([2, 1, [k]]);
  });

  it("a spec 005 join (no wake, its own version) gets outdated, not HTTP 400, and so does one with wake; a join with wake and this version is admitted (spec 006 plan D10)", async () => {
    const id = newId();
    const k = newId();
    for (const q of [as(k, 0), `${as(k, 0)}&wake=5`]) {
      const x = await connect(id, q, "50577049748-1"); // connect expects the 101
      expect(await x.count(1), q).toEqual([OUTDATED]);
      await x.closed();
    }
    const a = await join(id, `${as(k, 0)}&wake=5`);
    expect(await a.count(2)).toEqual([welcomeOf(a), READY]);
  });

  it("is never counted: with 9 in, outdated joins leave room for a 10th; with 10 in, an outdated join still gets outdated, not full", async () => {
    const id = newId();
    const ps: Client[] = [];
    for (let i = 0; i < 9; i++) ps.push(await join(id));
    const outdated = await connect(id, "", "old");
    expect(await outdated.count(1)).toEqual([OUTDATED]);
    const tenth = await join(id);
    expect(tenth.color).toBe(9);
    ps.push(tenth);
    for (const q of ["", as(newId(), 0)]) {
      const x = await connect(id, q, "old");
      expect(await x.count(1), q).toEqual([OUTDATED]);
      await x.closed();
    }
    const eleventh = await connect(id);
    expect(await eleventh.count(1)).toEqual([{ type: "full" }]);
    await eleventh.closed();
    await sleep(100);
    for (const p of ps) {
      expect(p.isClosed).toBe(false);
      expect(p.received.filter((m) => m.type !== "welcome")).toEqual([]);
    }
  });
});

// Spec 005 (T2): partial removals (plan Algorithm: Server, an accepted erase).
// A straight stroke from (0, 0) to (1000, 0): line length 1000, so stretch i is the pixel from x = i to x = i + 1.
const LINE = [0, 0, 250, 0, 500, 0, 750, 0, 1000, 0];
const cut = (strokes: number[], parts: string[]) => ({ type: "erase", strokes, parts });
const runs = (...r: number[]) => encodeRuns(r);
const lineStroke = (stroke: number, color = 0, width = 4) => ({ type: "start", stroke, color, width, points: LINE });

// `drawer` draws LINE as one finished stroke; waits for its accepted and for the others to see its end.
async function drawLine(drawer: Client, others: Client[], stroke: number) {
  drawer.send(start(LINE[0], LINE[1]));
  drawer.send(pts(...LINE.slice(2)));
  drawer.send(END);
  await vi.waitFor(() => expect(drawer.received).toContainEqual({ type: "accepted", stroke }));
  for (const o of others) await vi.waitFor(() => expect(o.received).toContainEqual({ type: "end", stroke }));
}

// A joiner's board, after its welcome (keyless: no ready).
async function boardOf(id: string, messages: number) {
  const j = await join(id);
  const got = (await j.count(messages + 1)).slice(1);
  await sleep(100);
  expect(j.received).toHaveLength(messages + 1);
  j.ws.close(1000);
  return got;
}

describe("Partial erasing (spec 005 FR-3, FR-8 to FR-12, FR-19, FR-22, FR-28)", () => {
  it("forwards a partial removal as received to the others, nothing back; a later joiner gets the stroke with its erased parts", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    await drawLine(a, [b, c], 0);
    const m = cut([0], ["0:g"]);
    b.send(m);
    await vi.waitFor(() => expect(a.received.at(-1)).toEqual(m));
    await vi.waitFor(() => expect(c.received.at(-1)).toEqual(m));
    b.send({ type: "cursor", x: 1, y: 1 });
    await vi.waitFor(() => expect(a.received.at(-1)?.type).toBe("cursor"));
    expect(b.received.filter((x) => x.type === "erase")).toEqual([]);
    expect(b.isClosed).toBe(false);
    expect(await boardOf(id, 3)).toEqual([lineStroke(0), { type: "end", stroke: 0 }, cut([0], ["0:g"])]);
  });

  it("the same removals in two orders, and repeated, give the same board (FR-9, P3)", async () => {
    const removals = [cut([0], ["0:g"]), cut([0], ["1:g"]), cut([0], ["5:w"]), cut([0], [runs(100, 200, 300, 301)])];
    const boards = [];
    for (const order of [[0, 1, 2, 3], [3, 2, 1, 0, 0, 3, 1]]) {
      const id = newId();
      const a = await join(id);
      const b = await join(id);
      await drawLine(a, [b], 0);
      for (const i of order) b.send(removals[i]);
      await vi.waitFor(() => expect(a.received.filter((x) => x.type === "erase")).toHaveLength(order.length));
      boards.push(await boardOf(id, 3));
    }
    expect(boards[0]).toEqual(boards[1]);
    expect(boards[0][2]).toEqual(cut([0], [runs(0, 2, 5, 7, 100, 200, 300, 301)]));
  });

  it("two halves in either order remove the stroke and free its place: a start is then accepted in a full room; a cut alone frees nothing", async () => {
    for (const halves of [[runs(0, 500), runs(500, 1000)], [runs(400, 1000), runs(0, 600)]]) {
      const id = newId();
      const a = await join(id);
      const b = await join(id);
      await drawLine(a, [b], 0);
      await seedStrokes(id, 499);
      a.send(start(1, 1));
      await vi.waitFor(() => expect(a.received.at(-1)).toEqual({ type: "refused" }));
      b.send(cut([0], [halves[0]]));
      await vi.waitFor(() => expect(a.received.at(-1)).toEqual(cut([0], [halves[0]])));
      a.send(start(2, 2));
      await vi.waitFor(() => expect(a.received.filter((x) => x.type === "refused")).toHaveLength(2)); // a cut frees nothing
      expect(await runInDurableObject(stubFor(id), (room) => room.strokes.size)).toBe(500);
      b.send(cut([0], [halves[1]]));
      await vi.waitFor(() => expect(a.received.at(-1)).toEqual(cut([0], [halves[1]])));
      expect(await runInDurableObject(stubFor(id), (room) => [room.strokes.size, room.strokes.has(0)])).toEqual([499, false]);
      a.send(start(3, 3));
      await vi.waitFor(() => expect(a.received.at(-1)).toEqual({ type: "accepted", stroke: 500 }));
    }
  });

  it("a whole removal after parts removes the stroke; parts after a whole removal are ignored", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    await drawLine(a, [b], 0);
    await drawLine(a, [b], 1);
    b.send(cut([0], ["0:g"]));
    b.send(cut([0], [""]));
    b.send(cut([1], [""]));
    b.send(cut([1], ["0:g"]));
    b.send({ type: "cursor", x: 1, y: 1 });
    await vi.waitFor(() => expect(a.received.at(-1)?.type).toBe("cursor"));
    expect(a.received.filter((x) => x.type === "erase")).toEqual([cut([0], ["0:g"]), cut([0], [""]), cut([1], [""])]);
    expect(await runInDurableObject(stubFor(id), (room) => room.strokes.size)).toBe(0);
  });

  it("applies several removals of one stroke in one message: their union, or the whole stroke when they cover it", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    await drawLine(a, [b], 0);
    await drawLine(a, [b], 1);
    const both = cut([0, 0, 1, 1], ["0:g", "1:g", runs(0, 500), runs(500, 1000)]);
    b.send(both);
    await vi.waitFor(() => expect(a.received.at(-1)).toEqual(both));
    expect(await boardOf(id, 3)).toEqual([lineStroke(0), { type: "end", stroke: 0 }, cut([0], ["0:w"])]);
  });

  it("ignores removals that cannot apply (not on the board, in progress, a part of a one-point stroke, no bit, beyond 999), applies the rest, sends nothing back and keeps the sender open (FR-12)", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    const c = await join(id);
    await drawLine(a, [b, c], 0); // 0: a line
    a.send(start(5, 5)); // 1: one point
    a.send(END);
    await vi.waitFor(() => expect(c.received).toContainEqual({ type: "end", stroke: 1 }));
    c.send(start(7, 7)); // 2: in progress
    c.send(pts(8, 8));
    await vi.waitFor(() => expect(a.received).toContainEqual({ type: "points", stroke: 2, points: [8, 8] }));
    const ignored = cut([9, 2, 1, 0, 0, 0], ["0:g", "0:g", "0:g", "0:A", "999:w", "995:_"]);
    b.send(ignored); // nothing applies: nothing forwarded
    b.send(cut([9, 2, 1, 0, 0], ["0:g", "", "0:g", "998:w", "0:A"])); // only 0's "998:w" applies
    b.send({ type: "cursor", x: 1, y: 1 });
    await vi.waitFor(() => expect(a.received.at(-1)?.type).toBe("cursor"));
    await vi.waitFor(() => expect(c.received.at(-1)?.type).toBe("cursor"));
    for (const x of [a, c]) expect(x.received.filter((m) => m.type === "erase")).toEqual([cut([0], ["998:w"])]);
    expect(b.received.filter((m) => m.type === "erase")).toEqual([]);
    expect(b.isClosed).toBe(false);
    c.send(END);
    await vi.waitFor(() => expect(a.received).toContainEqual({ type: "end", stroke: 2 }));
    expect(await boardOf(id, 7)).toEqual([
      lineStroke(0),
      { type: "end", stroke: 0 },
      cut([0], ["998:w"]),
      { type: "start", stroke: 1, color: 0, width: 4, points: [5, 5] },
      { type: "end", stroke: 1 },
      { type: "start", stroke: 2, color: 0, width: 4, points: [7, 7, 8, 8] },
      { type: "end", stroke: 2 },
    ]);
  });
});

describe("Line length (spec 005 FR-31; plan D3)", () => {
  it("discards a points message that would take the stroke past 10,000 px, not forwarded, sender open; exactly 10,000 is accepted", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    a.send(start(0, 0));
    a.send(pts(10000.1, 0)); // 10,000.1: discarded
    a.send(pts(3000, 4000)); // 5,000
    a.send(pts(6000, 8000.1)); // past 10,000: discarded
    a.send(pts(6000, 8000)); // exactly 10,000
    a.send(pts(6000, 8000)); // adds 0: still 10,000
    a.send(pts(6000.1, 8000)); // past: discarded
    a.send(END);
    await vi.waitFor(() => expect(b.received.at(-1)).toEqual({ type: "end", stroke: 0 }));
    expect(b.received.slice(1)).toEqual([
      { type: "start", stroke: 0, color: 0, width: 4, points: [0, 0] },
      { type: "points", stroke: 0, points: [3000, 4000] },
      { type: "points", stroke: 0, points: [6000, 8000] },
      { type: "points", stroke: 0, points: [6000, 8000] },
      { type: "end", stroke: 0 },
    ]);
    expect(a.isClosed).toBe(false);
    expect(await boardOf(id, 2)).toEqual([
      { type: "start", stroke: 0, color: 0, width: 4, points: [0, 0, 3000, 4000, 6000, 8000, 6000, 8000] },
      { type: "end", stroke: 0 },
    ]);
  });
});

// Spec 006 (T7): read straight from storage.
type Row = string | null;
type Shown = { type: string; s: string[]; rows: Record<string, string> };
// The keyed query of a new tab, and the storage key of its record.
const newTab = () => {
  const tab = newId();
  return { query: as(tab, 0), key: `t${tab}` };
};
const keptOf = (id: string) =>
  runInDurableObject(stubFor(id), (_, s) => Object.fromEntries(s.storage.kv.list<string>()));
const strokesOf = (rows: Record<string, string>) => Object.keys(rows).filter((k) => k[0] === "s").sort();
const recordOf = (rows: Record<string, string>, key: string): { answers: Row[]; cut: unknown } => JSON.parse(rows[key]);
const inRoom = (id: string, n: number) =>
  vi.waitFor(() => runInDurableObject(stubFor(id), (room) => expect(room.participants.size).toBe(n)));
// Once the room has no stroke in progress and holds exactly these strokes.
const holds = (id: string, ...strokes: number[]) =>
  vi.waitFor(() =>
    runInDurableObject(stubFor(id), (room) => {
      expect([...room.strokes].filter(([, s]) => s.json !== null).map(([n]) => n)).toEqual(strokes);
      expect([...room.participants.values()].every((p) => p.drawing === null)).toBe(true);
    }),
  );
// Once stroke `n` is in progress with this many points and stroke 0 is erased.
const holdsWhileDrawing = (id: string, n: number, points: number) =>
  vi.waitFor(() =>
    runInDurableObject(stubFor(id), (room) => {
      expect(room.strokes.get(n)?.points).toHaveLength(points * 2);
      expect(room.strokes.has(0)).toBe(false);
    }),
  );
// Makes every save of the room fail, or work again.
const failSaves = (id: string) =>
  runInDurableObject(stubFor(id), (room) => {
    room.commit = () => {
      throw new Error("made to fail");
    };
  });
const mendSaves = (id: string) => runInDurableObject(stubFor(id), (room) => void Reflect.deleteProperty(room, "commit"));
// What a tab was told about saving after its welcome, in order (spec 006 FR-19).
const savings = (c: Client) => c.raw.filter((m) => m.type === "saving").map((m) => m.unsaved);
// What storage holds at the moment each end or erase is sent to the participant of this color.
const watchSends = (id: string, color: number, shown: Shown[]) =>
  runInDurableObject(stubFor(id), (room, state) => {
    const ws = [...room.participants].find(([, p]) => p.color === color)![0];
    const real = ws.send.bind(ws);
    ws.send = (m) => {
      const type = JSON.parse(m as string).type;
      const rows = Object.fromEntries(state.storage.kv.list<string>());
      if (type === "end" || type === "erase") shown.push({ type, s: strokesOf(rows), rows });
      real(m);
    };
  });

describe("Saving each change (spec 006 FR-2 to FR-4, FR-11; plan D3)", () => {
  it("a stroke's end, a partial removal and a whole one are each kept before the others receive them", async () => {
    const id = newId();
    const ka = newTab();
    const kb = newTab();
    const a = await join(id, ka.query);
    const b = await join(id, kb.query);
    const shown: Shown[] = [];
    await watchSends(id, b.color, shown);
    a.send(start(0, 0));
    a.send(pts(...LINE.slice(2)));
    a.send(END);
    a.send(cut([0], [runs(0, 250)]));
    a.send(cut([0], [runs(500, 750)]));
    a.send(erase(0));
    await vi.waitFor(() => expect(shown).toHaveLength(4));
    expect(shown.map(({ type, s }) => [type, s])).toEqual([
      ["end", ["s0"]],
      ["erase", ["s0"]],
      ["erase", ["s0"]],
      ["erase", []],
    ]);
    const boards = shown.map(({ rows }) => {
      const kept = decodeKept(Object.entries(rows));
      if (typeof kept === "string") throw new Error(kept);
      return kept;
    });
    const json = JSON.stringify(lineStroke(0));
    expect(boards[0].strokes.get(0)).toEqual({ color: 0, width: 4, points: null, json, length: 1000, runs: [] });
    expect(boards[1].strokes.get(0)!.runs).toEqual([0, 250]);
    expect(boards[2].strokes.get(0)!.runs).toEqual([0, 250, 500, 750]);
    // With the first stroke: what is kept for the room, and the drawer's record, which already names it.
    expect(boards[0]).toMatchObject({ version: VERSION, visit: { here: true } });
    expect(boards[0].life).toBe(await runInDurableObject(stubFor(id), (room) => room.life));
    expect([...boards[0].records.keys()]).toEqual([ka.key.slice(1)]);
    expect(boards[0].records.get(ka.key.slice(1))!.answers).toEqual([0]);
  });

  it("one erase message is one save, with a row for each stroke it touched, and the eraser's record the first time only", async () => {
    const id = newId();
    const kb = newTab();
    const a = await join(id);
    const b = await join(id, kb.query);
    await drawLine(a, [b], 0);
    await drawLine(a, [b], 1);
    await drawLine(a, [b], 2);
    const saves: Record<string, boolean>[] = [];
    await runInDurableObject(stubFor(id), (room) => {
      const real = room.commit.bind(room);
      room.commit = (rows) => {
        saves.push(Object.fromEntries([...rows].map(([k, v]) => [k, v !== null])));
        real(rows);
      };
    });
    b.send(cut([0, 1, 99], [runs(0, 10), "", ""]));
    b.send(cut([2], [runs(0, 10)]));
    await vi.waitFor(() => expect(saves).toHaveLength(2));
    expect(saves).toEqual([{ s0: true, s1: false, [kb.key]: true }, { s2: true }]);
    const rows = await keptOf(id);
    expect(strokesOf(rows)).toEqual(["s0", "s2"]);
    expect(recordOf(rows, kb.key)).toMatchObject({ answers: [], cut: null });
  });

  it("a visit writes nothing, not even an alarm, and neither do starts, points and cursors", async () => {
    const id = newId();
    const a = await join(id, newTab().query);
    const b = await join(id);
    const nothing = () =>
      runInDurableObject(stubFor(id), async (_, s) => {
        expect([...s.storage.kv.list()]).toEqual([]);
        expect(await s.storage.getAlarm()).toBe(null);
      });
    await nothing();
    a.send({ type: "cursor", x: 1, y: 1 });
    a.send({ type: "hide" });
    a.send(start(1, 1));
    a.send(pts(2, 2));
    await b.count(5);
    await nothing();
    a.send(END);
    await b.count(6);
    const before = await keptOf(id);
    expect(strokesOf(before)).toEqual(["s0"]);
    a.send(start(3, 3));
    a.send(pts(4, 4));
    await b.count(8);
    expect(await keptOf(id)).toEqual(before);
  });

  it("a room whose every stroke was erased keeps its record and no strokes (G5)", async () => {
    const id = newId();
    const ka = newTab();
    const a = await join(id, ka.query);
    const b = await join(id);
    await drawLine(a, [b], 0);
    await drawLine(a, [b], 1);
    b.send(erase(0));
    b.send(cut([1], [runs(0, 600)]));
    b.send(cut([1], [runs(600, 1000)])); // nothing left of it
    await holds(id);
    const rows = await keptOf(id);
    expect(Object.keys(rows).sort()).toEqual(["room", ka.key, "visit"]);
    expect(recordOf(rows, ka.key).answers).toEqual([0, 1]);
  });
});

describe("What is never saved (spec 006 FR-7, FR-13)", () => {
  it("discarded, refused and ignored messages leave nothing on what is kept (G1)", async () => {
    const id = newId();
    const a = await join(id, newTab().query);
    const b = await join(id, newTab().query);
    await drawLine(a, [b], 0);
    a.send(start(7, 7)); // a stroke of one point: no part of it can be erased
    a.send(END);
    await holds(id, 0, 1);
    await seedStrokes(id, 498);
    const before = await keptOf(id);
    expect(strokesOf(before)).toEqual(["s0", "s1"]);
    const seen = b.received.length;

    for (const bad of [
      "not json",
      pts(1, 1), // no stroke in progress
      END,
      start(1, 1, 99),
      { ...start(1, 1), points: [1, 1, 2, 2] },
      start(1, 1), // refused: 500 strokes
      erase(5000), // never given
      cut([1], [runs(0, 10)]),
      cut([0], [runs(0, 10), ""]),
      erase(-1),
      { type: "erase", strokes: [0] },
    ]) {
      a.send(bad);
      b.send(bad);
    }
    // Each one's cursor reaching the other proves that its messages were handled.
    a.send({ type: "cursor", x: 1, y: 1 });
    b.send({ type: "cursor", x: 1, y: 1 });
    await b.count(seen + 2); // refused, a's cursor
    await vi.waitFor(() => expect(a.received.at(-1)).toMatchObject({ type: "cursor", color: b.color }));
    expect(b.received.slice(seen).map((m) => m.type).sort()).toEqual(["cursor", "refused"]);
    expect(await keptOf(id)).toEqual(before);
  });

  it("the erase message over the rate is not applied, and the stroke stays kept (G1)", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    await drawLine(a, [b], 0);
    await seedStrokes(id, 30);
    for (let i = 1; i <= 30; i++) b.send(erase(i));
    b.send(erase(0));
    await b.closed();
    await inRoom(id, 1);
    expect(strokesOf(await keptOf(id))).toEqual(["s0"]);
  });

  it("the last participant leaves while drawing: the ended stroke is kept, and the room's memory is cleared (G3)", async () => {
    const id = newId();
    const k = newTab();
    const a = await join(id, k.query);
    a.send(start(1, 1));
    a.send(pts(2, 2));
    await vi.waitFor(() => runInDurableObject(stubFor(id), (room) => expect(room.strokes.get(0)?.points).toHaveLength(4)));
    a.ws.close(1000);
    await inRoom(id, 0);
    const rows = await keptOf(id);
    expect(strokesOf(rows)).toEqual(["s0"]);
    const kept = decodeKept(Object.entries(rows));
    if (typeof kept === "string") throw new Error(kept);
    expect(JSON.parse(kept.strokes.get(0)!.json)).toEqual({ type: "start", stroke: 0, color: 0, width: 4, points: [1, 1, 2, 2] });
    expect(recordOf(rows, k.key)).toMatchObject({ answers: [0], cut: { stroke: 0, count: 2 } });
    await runInDurableObject(stubFor(id), (room) =>
      expect([room.strokes.size, room.tabs.size, room.waiting.size, room.stored.size, room.life]).toEqual([0, 0, 0, 0, null]),
    );
  });

  it("a restart while drawing: nothing of that stroke is kept, and everything finished before it is (G3)", async () => {
    const id = newId();
    const k = newTab();
    const a = await join(id, k.query);
    const b = await join(id);
    await drawLine(b, [a], 0);
    await drawLine(a, [b], 1);
    a.send(start(1, 1));
    a.send(pts(2, 2));
    b.send(erase(0));
    await holdsWhileDrawing(id, 2, 2);
    await abortAllDurableObjects();
    const rows = await keptOf(id);
    expect(strokesOf(rows)).toEqual(["s1"]);
    expect(recordOf(rows, k.key)).toMatchObject({ answers: [1], cut: null });
  });
});

describe("A save that fails (spec 006 FR-15, FR-22; plan Storage, D5)", () => {
  it("still forwards the change and leaves storage as it was; the next save writes both", async () => {
    const id = newId();
    const k = newTab();
    const a = await join(id, k.query);
    const b = await join(id);
    await drawLine(a, [b], 0);
    const before = await keptOf(id);
    const seen = b.received.length;
    await failSaves(id);
    a.send(start(0, 0));
    a.send(pts(...LINE.slice(2)));
    a.send(END);
    a.send(cut([0], [runs(0, 10)]));
    expect((await b.count(seen + 5)).slice(seen)).toEqual([
      { type: "start", stroke: 1, color: 0, width: 4, points: [0, 0] },
      { type: "points", stroke: 1, points: LINE.slice(2) },
      { type: "saving", unsaved: true },
      { type: "end", stroke: 1 },
      cut([0], [runs(0, 10)]),
    ]);
    expect(Object.keys(await keptOf(id))).toEqual(Object.keys(before));
    expect((await keptOf(id)).s0).toBe(before.s0);
    expect([savings(a), savings(b)]).toEqual([[true], [true]]);

    await mendSaves(id);
    b.send(start(5, 5));
    b.send(END);
    await holds(id, 0, 1, 2);
    const rows = await keptOf(id);
    expect(strokesOf(rows)).toEqual(["s0", "s1", "s2"]);
    expect(JSON.parse(rows.s0).r).toBe(runs(0, 10));
    expect(recordOf(rows, k.key).answers).toEqual([0, 1]);
    await a.until(() => a.raw.at(-1)!.type === "end");
    expect(a.raw.slice(-3).map((m) => m.type)).toEqual(["start", "saving", "end"]);
    expect([savings(a), savings(b)]).toEqual([[true, false], [true, false]]);
  });

  it("the first one failing leaves nothing; the last leave tries again and writes room and visit with the rest", async () => {
    const id = newId();
    const a = await join(id);
    await failSaves(id);
    a.send(start(1, 1));
    a.send(END);
    await holds(id, 0);
    expect(await keptOf(id)).toEqual({});
    await mendSaves(id);
    a.ws.close(1000);
    await inRoom(id, 0);
    expect(Object.keys(await keptOf(id)).sort()).toEqual(["room", "s0", "visit"]);
  });

  it("a write that fails partway leaves every key as it was", async () => {
    const id = newId();
    const a = await join(id);
    a.send(start(1, 1));
    a.send(END);
    await holds(id, 0);
    const before = await keptOf(id);
    expect(strokesOf(before)).toEqual(["s0"]);
    await runInDurableObject(stubFor(id), (room) => {
      const unwritable = (() => {}) as unknown as string; // a function can't be stored
      expect(() => room.commit(new Map<string, Row>([["s0", null], ["s1", "x"], ["s2", unwritable]]))).toThrow();
    });
    expect(await keptOf(id)).toEqual(before);
  });

  it("a stroke applied and erased while saving failed counts as saved in its tab's record, and has no row", async () => {
    const id = newId();
    const k = newTab();
    const a = await join(id, k.query);
    const b = await join(id);
    await failSaves(id);
    a.send(start(1, 1));
    a.send(END);
    await holds(id, 0);
    b.send(erase(0));
    await holds(id);
    await mendSaves(id);
    b.send(start(2, 2));
    b.send(END);
    await holds(id, 1);
    const rows = await keptOf(id);
    expect(strokesOf(rows)).toEqual(["s1"]);
    expect(recordOf(rows, k.key).answers).toEqual([0]);
  });

  it("so does one that the server ended because its drawer's connection was removed: its cut is in the record too", async () => {
    const id = newId();
    const k = newTab();
    const a = await join(id, k.query);
    const b = await join(id);
    await failSaves(id);
    a.send(start(1, 1));
    a.send(pts(2, 2));
    await vi.waitFor(() => runInDurableObject(stubFor(id), (room) => expect(room.strokes.get(0)?.points).toHaveLength(4)));
    a.ws.close(1000);
    await holds(id, 0);
    b.send(erase(0));
    await holds(id);
    await mendSaves(id);
    b.send(start(3, 3));
    b.send(END);
    await holds(id, 1);
    const rows = await keptOf(id);
    expect(strokesOf(rows)).toEqual(["s1"]);
    expect(recordOf(rows, k.key)).toMatchObject({ answers: [0], cut: { stroke: 0, count: 2 } });
  });

  it("a record written while its tab is still drawing a stroke says that one is not saved, until its end", async () => {
    const id = newId();
    const k = newTab();
    const a = await join(id, k.query);
    const b = await join(id);
    await drawLine(b, [a], 0);
    a.send(start(1, 1));
    a.send(erase(0)); // the tab's first removal: its record is written
    await holdsWhileDrawing(id, 1, 1);
    const during = await keptOf(id);
    expect(strokesOf(during)).toEqual([]);
    expect(recordOf(during, k.key).answers).toEqual([null]);
    a.send(END);
    await holds(id, 1);
    expect(recordOf(await keptOf(id), k.key).answers).toEqual([1]);
  });

  it("strokes never written and then erased leave nothing waiting; one written before waits as a deletion (P10)", async () => {
    const id = newId();
    const a = await join(id);
    a.send(start(0, 0));
    a.send(END);
    await holds(id, 0);
    await failSaves(id);
    for (let batch = 0; batch < 10; batch++) {
      // Each batch starts a new second for the message rate (spec 002 FR-27).
      await runInDurableObject(stubFor(id), (room) => {
        for (const p of room.participants.values()) p.strokeWindow = [];
      });
      const ids = Array.from({ length: 10 }, (_, i) => 1 + batch * 10 + i);
      for (const n of ids) {
        a.send(start(n, n));
        a.send(END);
      }
      await holds(id, 0, ...ids);
      a.send(erase(...ids));
      await holds(id, 0);
    }
    const waiting = () => runInDurableObject(stubFor(id), (room) => [...room.waiting].filter((k) => k[0] === "s"));
    expect(await waiting()).toEqual([]);
    a.send(erase(0));
    await holds(id);
    expect(await waiting()).toEqual(["s0"]);
    expect(strokesOf(await keptOf(id))).toEqual(["s0"]);
    await mendSaves(id);
    a.send(start(1, 1));
    a.send(END);
    await holds(id, 101);
    expect(await waiting()).toEqual([]);
    expect(strokesOf(await keptOf(id))).toEqual(["s101"]);
    await runInDurableObject(stubFor(id), (room) => expect([...room.stored]).toEqual(["s101"]));
  });
});

// Spec 006 (T8): the board read back at a join.
const NEXT = "next"; // a version after VERSION
const leave = async (id: string, ...cs: Client[]) => {
  for (const c of cs) c.ws.close(1000);
  await inRoom(id, 0);
};
// Runs `f` with the server at version `v`, for the entry and the room.
async function atVersion(v: string, f: () => Promise<void>) {
  const vars = env as { VERSION: string };
  const before = vars.VERSION;
  vars.VERSION = v;
  try {
    await f();
  } finally {
    vars.VERSION = before;
  }
}
// How a room's memory goes, and the version of the joins after it.
const ENDS: [string, string, (id: string, ...cs: Client[]) => Promise<void>][] = [
  ["everyone leaves", VERSION, leave],
  ["a restart", VERSION, () => abortAllDurableObjects()],
  ["a restart as a new version", NEXT, () => abortAllDurableObjects()],
];
const SAME_VERSION = ENDS.slice(0, 2);
// The keyed query of a tab whose last full connection had this wake.
const asOf = (tab: string, conn: number, seen: number, wake: number) => `${as(tab, conn, seen)}&wake=${wake}`;
const EARLIER = 1; // a wake no reading gave: an earlier one

// A keyed join (a new tab's by default) up to its ready: its welcome, the replayed answers, the board and ready.
async function rejoin(id: string, query = newTab().query, v = VERSION, cookie?: string) {
  const c = await connect(id, query, v, cookie);
  await c.until(() => c.raw.some((m) => m.type === "ready"));
  const at = c.raw.findIndex((m) => m.type === "ready");
  const between = c.raw.slice(1, at);
  const isAnswer = (m: Message) => m.type === "accepted" || m.type === "refused";
  return Object.assign(c, {
    life: c.raw[0].life!,
    wake: c.raw[0].wake!,
    replay: between.filter(isAnswer),
    board: between.filter((m) => !isAnswer(m)),
    ready: c.raw[at],
  });
}
// Starts a stroke and gives its identity; finishes it unless told not to, and then waits until the room has handled it.
async function draw(id: string, c: Client, x: number, end = true): Promise<number> {
  const answers = () => c.received.filter((m) => m.type === "accepted");
  const before = answers().length;
  c.send(start(x, x));
  if (end) c.send(END);
  await c.until(() => answers().length > before);
  const n = answers().at(-1)!.stroke!;
  if (end) await vi.waitFor(() => runInDurableObject(stubFor(id), (room) => expect(room.strokes.get(n)?.json).toEqual(expect.any(String))));
  return n;
}
// Once everything `c` has sent is handled: its cursor, sent after it, has reached `other`.
const handled = async (c: Client, other: Client) => {
  const x = 50_000 + other.received.length;
  c.send({ type: "cursor", x, y: 1 });
  await other.until(() => other.received.some((m) => m.type === "cursor" && m.x === x));
};
const keptStroke = (stroke: number, x = 0) => encodeStroke({ json: JSON.stringify(finished(stroke, x)[0]), length: 0, runs: [] });
const keptRecord = (o: Partial<TabLog>) =>
  encodeRecord({ first: 0, answers: [], cut: null, left: null, restart: false, ...o }, () => true);
// Puts a board in storage before anybody joins.
const keep = (id: string, rows: Record<string, string>, version = VERSION) =>
  runInDurableObject(stubFor(id), (_, s) => {
    for (const [k, v] of Object.entries({ room: encodeRoom(7, version), visit: encodeVisit(true, Date.now()), ...rows })) s.storage.kv.put(k, v);
  });

describe("The board read back (spec 006 FR-1, FR-3 to FR-6, FR-9, FR-14)", () => {
  const HALF = runs(0, 500);
  const boards: [string, unknown[] | null, Message[]][] = [
    ["a stroke's end", null, [...[lineStroke(0), { type: "end", stroke: 0 }, cut([0], [HALF])], ...[lineStroke(1), { type: "end", stroke: 1 }]] as Message[]],
    ["a partial removal", [cut([1], ["0:g"])], [lineStroke(0), { type: "end", stroke: 0 }, cut([0], [HALF]), lineStroke(1), { type: "end", stroke: 1 }, cut([1], ["0:g"])] as Message[]],
    ["a whole removal", [erase(0)], [lineStroke(1), { type: "end", stroke: 1 }] as Message[]],
  ];
  for (const [end, v, stop] of ENDS) {
    it.each(boards)(`after ${end} right after %s: the same board, twice over`, async (_, removals, board) => {
      const id = newId();
      const a = await join(id);
      const b = await join(id);
      await drawLine(a, [b], 0);
      b.send(cut([0], [HALF]));
      await drawLine(a, [b], 1);
      for (const r of removals ?? []) {
        b.send(r);
        await vi.waitFor(() => expect(a.received.at(-1)).toEqual(r));
      }
      await stop(id, a, b);
      await atVersion(v, async () => {
        const c = await rejoin(id, newTab().query, v);
        expect(c.board).toEqual(board);
        await stop(id, c);
        expect((await rejoin(id, newTab().query, v)).board).toEqual(board);
      });
    });
  }

  it("brings the strokes back in their stacking order, and stacks new ones above (FR-5)", async () => {
    const id = newId();
    const big = Date.now() * 1000 - 5;
    const ids = [2, 10, 9, 100, big, 3]; // storage lists its keys as text
    await keep(id, Object.fromEntries(ids.map((n) => [`s${n}`, keptStroke(n, n % 50)])));
    const a = await rejoin(id);
    const sorted = [2, 3, 9, 10, 100, big];
    expect(a.board).toEqual(sorted.flatMap((n) => finished(n, n % 50)));
    const n = await draw(id, a, 7);
    expect(n).toBeGreaterThan(big);
    const b = await rejoin(id);
    expect(b.board).toEqual([...sorted.flatMap((m) => finished(m, m % 50)), ...finished(n, 7)]);
    await leave(id, a, b);
    expect((await rejoin(id)).board).toEqual(b.board);
  });

  it("a saved board of 500 strokes is a full room: the next start is refused until a stroke is erased (FR-6)", async () => {
    const id = newId();
    await keep(id, Object.fromEntries(Array.from({ length: 500 }, (_, n) => [`s${n}`, keptStroke(n)])));
    const a = await rejoin(id);
    expect(a.board.filter((m) => m.type === "start").map((m) => m.stroke)).toEqual(Array.from({ length: 500 }, (_, n) => n));
    a.send(start(1, 1));
    await vi.waitFor(() => expect(a.received.at(-1)).toEqual({ type: "refused" }));
    a.send(erase(123));
    await draw(id, a, 1);
    a.send(start(1, 1));
    await vi.waitFor(() => expect(a.received.at(-1)).toEqual({ type: "refused" }));
  });

  it("a stroke read back can be cut and erased, each kept as before; only what changed is written", async () => {
    const id = newId();
    const a = await join(id);
    const b = await join(id);
    await drawLine(a, [b], 0);
    await drawLine(a, [b], 1);
    await abortAllDurableObjects();
    const c = await rejoin(id);
    const d = await join(id);
    const saves: string[][] = [];
    await runInDurableObject(stubFor(id), (room) => {
      const real = room.commit.bind(room);
      room.commit = (rows) => {
        saves.push([...rows.keys()]);
        real(rows);
      };
    });
    d.send(cut([0], ["0:g"]));
    d.send(erase(1));
    await vi.waitFor(() => expect(c.received.at(-1)).toEqual(erase(1)));
    expect(saves).toEqual([["s0"], ["s1"]]);
    await abortAllDurableObjects();
    expect((await rejoin(id)).board).toEqual([lineStroke(0), { type: "end", stroke: 0 }, cut([0], ["0:g"])]);
  });

  it("several tabs joining at once share one reading, and each gets the whole board (FR-20)", async () => {
    const id = newId();
    await keep(id, { s0: keptStroke(0, 1), s1: keptStroke(1, 2) });
    let readings = 0;
    await runInDurableObject(stubFor(id), (room) => {
      const real = room.readAll.bind(room);
      room.readAll = () => {
        readings++;
        return real();
      };
    });
    const all = await Promise.all([rejoin(id), rejoin(id), rejoin(id)]);
    for (const c of all) expect(c.board).toEqual([...finished(0, 1), ...finished(1, 2)]);
    expect(readings).toBe(1);
    expect(new Set(all.map((c) => c.wake)).size).toBe(1);
  });

  it("a deploy: everything saved before it is there, and nothing of the stroke in progress (FR-9, FR-14; G2)", async () => {
    const id = newId();
    const a = await rejoin(id);
    const b = await rejoin(id);
    await drawLine(a, [b], 0);
    await drawLine(a, [b], 1);
    b.send(cut([0], ["0:g"]));
    a.send(start(3, 3));
    a.send(pts(4, 4));
    await vi.waitFor(() => expect(b.received.at(-1)).toMatchObject({ type: "points", stroke: 2 }));
    await vi.waitFor(() => expect(a.received).toContainEqual(cut([0], ["0:g"])));
    await abortAllDurableObjects();
    await atVersion(NEXT, async () => {
      const old = await connect(id, as(newId(), 1));
      expect(await old.count(1)).toEqual([{ type: "outdated", version: NEXT }]);
      const c = await rejoin(id, newTab().query, NEXT);
      expect(c.board).toEqual([lineStroke(0), { type: "end", stroke: 0 }, cut([0], ["0:g"]), lineStroke(1), { type: "end", stroke: 1 }]);
    });
  });

  it("a new version starts a new room life with the same strokes: the old records are ignored, then deleted, and any tab can erase (FR-9)", async () => {
    const id = newId();
    const k = newId();
    const a = await rejoin(id, as(k, 0));
    await draw(id, a, 1);
    await draw(id, a, 2);
    await abortAllDurableObjects();
    await atVersion(NEXT, async () => {
      // No tab crosses a deploy; this one only shows that nothing of the old room life's record is used.
      const b = await rejoin(id, asOf(k, 1, 0, a.wake), NEXT);
      expect([b.replay, b.ready]).toEqual([[], READY]);
      expect(b.board).toEqual([...finished(0, 1), ...finished(1, 2)]);
      b.ws.close(1000);
      const kc = newTab();
      const c = await rejoin(id, kc.query, NEXT);
      c.send(erase(0));
      const n = await draw(id, c, 3);
      expect(n).toBeGreaterThan(1);
      await holds(id, 1, n);
      const rows = await keptOf(id);
      expect(JSON.parse(rows.room).version).toBe(NEXT);
      expect(Object.keys(rows).filter((key) => key[0] === "t")).toEqual([kc.key]);
      // The next reading finds the new room life, with its own record.
      await abortAllDurableObjects();
      const d = await rejoin(id, asOf(kc.key.slice(1), 1, 1, c.wake), NEXT);
      expect(d.ready).toEqual({ type: "ready", first: 0, saved: [n] });
      expect(d.life).toBe(c.life);
    });
  });
});

describe("What can't be read never opens as an empty board (spec 006 FR-20, FR-29)", () => {
  // Told why, and nothing else: nobody is in the room and nothing of it is in memory.
  async function notAdmitted(id: string) {
    await refused(id);
    await runInDurableObject(stubFor(id), (room) =>
      expect([room.participants.size, room.strokes.size, room.tabs.size, room.stored.size, room.waiting.size, room.life]).toEqual([0, 0, 0, 0, 0, null]),
    );
  }
  const good = { s0: keptStroke(0, 1), s1: keptStroke(1, 2), [`t${"k".repeat(22)}`]: keptRecord({ answers: [0, 1] }) };

  it.each<[string, Record<string, string>]>([
    ["a stroke", { s1: '{"l":0,"r":"","s":{}}' }],
    ["a record", { [`t${"k".repeat(22)}`]: "{}" }],
    ["the room", { room: "{" }],
    ["the visit", { visit: "1" }],
    ["a key of no known kind", { x: "1" }],
    ["a newer format", { room: '{"format":2,"life":7,"version":"dev"}' }],
  ])("damage in %s: nobody is admitted, nothing kept changes, and it opens whole once it can be read", async (_, damage) => {
    const id = newId();
    await keep(id, { ...good, ...damage });
    const before = await keptOf(id);
    await notAdmitted(id);
    await notAdmitted(id);
    expect(await keptOf(id)).toEqual(before);
    await abortAllDurableObjects();
    await runInDurableObject(stubFor(id), (_, s) => void s.storage.kv.delete("x"));
    await keep(id, good);
    expect((await rejoin(id)).board).toEqual([...finished(0, 1), ...finished(1, 2)]);
  });

  it.each([["a saved board", good, [...finished(0, 1), ...finished(1, 2)]], ["a new board", null, []]])(
    "a failed read of %s: not admitted, nothing changed; the next attempt that can read gets all of it",
    async (_, rows, board) => {
      const id = newId();
      if (rows !== null) await keep(id, rows);
      const before = await keptOf(id);
      await runInDurableObject(stubFor(id), (room) => {
        room.readAll = () => {
          throw new Error("made to fail");
        };
      });
      await notAdmitted(id);
      await notAdmitted(id);
      expect(await keptOf(id)).toEqual(before);
      await runInDurableObject(stubFor(id), (room) => void Reflect.deleteProperty(room, "readAll"));
      const c = await rejoin(id);
      expect([c.board, c.ready]).toEqual([board, READY]);
    },
  );
});

describe("Strokes in progress and identities when the board is read back (spec 006 FR-2, FR-7, FR-24; G3)", () => {
  it("the stroke the last participant left in progress is on the board; one a restart cut off is not", async () => {
    const id = newId();
    const a = await join(id);
    await draw(id, a, 1, false);
    await leave(id, a);
    const b = await rejoin(id);
    expect(b.board).toEqual(finished(0, 1));
    await draw(id, b, 2, false);
    await abortAllDurableObjects();
    expect((await rejoin(id)).board).toEqual(finished(0, 1));
  });

  it("identities lost at restarts are never given again, and an old removal of one erases nothing", async () => {
    const id = newId();
    const given: number[] = [];
    const a = await join(id);
    given.push(await draw(id, a, 1));
    for (let i = 0; i < 4; i++) {
      const c = await join(id);
      given.push(await draw(id, c, 2, false)); // never finished
      await abortAllDurableObjects();
    }
    const c = await rejoin(id);
    const d = await join(id);
    for (let i = 0; i < 3; i++) given.push(await draw(id, c, 3));
    expect(new Set(given).size).toBe(given.length);
    expect(given).toEqual([...given].sort((x, y) => x - y));
    c.send(erase(...given.slice(1, 5)));
    await handled(c, d);
    expect(d.received.filter((m) => m.type === "erase")).toEqual([]);
    await holds(id, 0, ...given.slice(5));
  });

  it("new identities start above every one kept, the records' answers and cuts included, also if the clock went back", async () => {
    const ahead = (Date.now() + 86_400_000) * 1000; // kept under a clock a day ahead of this one
    const k = `t${newId()}`;
    for (const rows of [
      { [`s${ahead}`]: keptStroke(ahead) },
      { s0: keptStroke(0), [k]: keptRecord({ answers: [ahead, 0] }) },
      { s0: keptStroke(0), [k]: keptRecord({ cut: { stroke: ahead, count: 1 } }) },
    ]) {
      for (const v of [VERSION, NEXT]) {
        const id = newId();
        await keep(id, rows);
        await atVersion(v, async () => {
          expect(await draw(id, await rejoin(id, newTab().query, v), 1)).toBe(ahead + 1);
        });
      }
    }
  });

  it("with the real clock moved back between two restarts, an erased stroke's identity is not given again", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    try {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      await abortAllDurableObjects();
      const b = await rejoin(id);
      const erased = await draw(id, b, 2);
      b.send(erase(erased));
      await holds(id, 0);
      await abortAllDurableObjects();
      vi.setSystemTime(Date.now() - 3_600_000);
      expect(await draw(id, await rejoin(id), 3)).toBeGreaterThan(erased);
    } finally {
      vi.useRealTimers();
    }
  });
});

describe("A returning tab (spec 006 FR-8, FR-22, FR-31; G4, Gap 1)", () => {
  it("wake is the same for every keyed join while the room is in memory, and new at each reading and each start", async () => {
    const id = newId();
    const wakes: number[] = [];
    for (const stop of [leave, leave, () => abortAllDurableObjects()]) {
      const a = await rejoin(id);
      const b = await rejoin(id);
      expect(b.wake).toBe(a.wake);
      wakes.push(a.wake);
      if (wakes.length === 2) await draw(id, a, 1); // from here on there is a board to read
      await stop(id, a, b);
    }
    wakes.push((await rejoin(id)).wake);
    expect(new Set(wakes).size).toBe(4);
    expect(wakes.every((w) => Number.isSafeInteger(w) && w > 0)).toBe(true);
  });

  for (const [end, , stop] of SAME_VERSION) {
    // Starts 0 and 1 of tab k saved (3 others' strokes before, between and after), its board left by `stop`.
    async function drawn() {
      const id = newId();
      const k = newId();
      const o = await join(id);
      const a = await rejoin(id, as(k, 0));
      await draw(id, o, 1);
      const first = await draw(id, a, 2);
      await draw(id, o, 3);
      const second = await draw(id, a, 4);
      await draw(id, o, 5);
      await handled(o, a);
      const board = [1, 2, 3, 4, 5].flatMap((x, n) => finished(n, x));
      expect([first, second]).toEqual([1, 3]);
      return { id, k, a, o, board };
    }

    it.each([
      ["behind the tab", 5, [1, 3, -1, -1, -1]],
      ["level with it", 2, [1, 3]],
      ["ahead of it", 0, [1, 3]],
    ])(`after ${end}, an earlier wake gets first and saved instead of a replay; the record %s`, async (_, seen, saved) => {
      const { id, k, a, o, board } = await drawn();
      await stop(id, a, o);
      const b = await rejoin(id, asOf(k, 1, seen, a.wake));
      expect(b.life).toBe(a.life);
      expect(b.wake).not.toBe(a.wake);
      expect(b.replay).toEqual([]);
      expect(b.board).toEqual(board);
      expect(b.ready).toEqual({ type: "ready", first: 0, saved });
      // Cut short before ready and repeated, the same answer; also when another tab did the reading.
      const again = await rejoin(id, asOf(k, 2, seen, a.wake));
      expect([again.replay, again.ready]).toEqual([[], b.ready]);
      // Its next start has the number first + saved.length, never below its seen.
      const next = saved.length;
      expect(next).toBeGreaterThanOrEqual(seen);
      const n = await draw(id, again, 6);
      const m = await draw(id, again, 7);
      const c = await rejoin(id, asOf(k, 3, next, again.wake));
      expect([c.replay, c.ready]).toEqual([[{ type: "accepted", stroke: n }, { type: "accepted", stroke: m }], READY]);
      const d = await rejoin(id, asOf(k, 4, next + 1, again.wake));
      expect(d.replay).toEqual([{ type: "accepted", stroke: m }]);
      // All of it is in the record, in those places, at the next reading.
      await stop(id, d);
      const e = await rejoin(id, asOf(k, 5, next + 2, d.wake));
      expect(e.ready).toEqual({ type: "ready", first: 0, saved: [...saved, n, m] });
    });

    it(`after ${end}, a tab that only watched has no record: neither first nor saved, and its next start has the number of its seen`, async () => {
      const { id, a, o, board } = await drawn();
      const k = newId();
      const w = await rejoin(id, as(k, 0, 4));
      await stop(id, a, o, w);
      for (const conn of [1, 2]) {
        const b = await rejoin(id, asOf(k, conn, 4, w.wake));
        expect([b.life, b.replay, b.board, b.ready]).toEqual([a.life, [], board, READY]);
        if (conn === 1) continue; // cut short and repeated: again no record
        const n = await draw(id, b, 6);
        const c = await rejoin(id, asOf(k, 3, 4, b.wake));
        expect([c.replay, c.ready]).toEqual([[{ type: "accepted", stroke: n }], READY]);
      }
    });

    it(`after ${end}, ready gives the cut with first and saved; a refused start is -1`, async () => {
      const id = newId();
      const k = newId();
      const o = await join(id);
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      await seedStrokes(id, 499);
      a.send(start(2, 2));
      await vi.waitFor(() => expect(a.received.at(-1)).toEqual({ type: "refused" }));
      await runInDurableObject(stubFor(id), (room) => {
        for (let s = 1; s < 500; s++) room.strokes.delete(s);
      });
      await draw(id, a, 3, false);
      a.send(pts(4, 4));
      await vi.waitFor(() => expect(o.received.at(-1)).toMatchObject({ type: "points" }));
      a.ws.close(1000);
      await inRoom(id, 1);
      await stop(id, o);
      const b = await rejoin(id, asOf(k, 1, 2, a.wake));
      expect(b.ready).toEqual({ type: "ready", stroke: 500, count: 2, first: 0, saved: [0, -1, 500] });
    });

    it(`after ${end}, a tab whose strokes were all erased is back in its room life, with an empty board and its strokes saved (FR-11; G9)`, async () => {
      const id = newId();
      const k = newId();
      const a = await rejoin(id, as(k, 0));
      const o = await join(id);
      await draw(id, a, 1);
      await draw(id, a, 2);
      a.ws.close(1000);
      await inRoom(id, 1);
      o.send(erase(0, 1));
      await holds(id);
      await stop(id, o);
      const b = await rejoin(id, asOf(k, 1, 2, a.wake));
      expect([b.life, b.replay, b.board, b.ready]).toEqual([a.life, [], [], { type: "ready", first: 0, saved: [0, 1] }]);
    });
  }

  it("a tab whose only stroke a restart cut off has no record (FR-31)", async () => {
    const id = newId();
    const k = newId();
    const o = await join(id);
    const a = await rejoin(id, as(k, 0));
    await draw(id, o, 1);
    await draw(id, a, 2, false);
    await abortAllDurableObjects();
    const b = await rejoin(id, asOf(k, 1, 1, a.wake));
    expect([b.life, b.board, b.ready]).toEqual([a.life, finished(0, 1), READY]);
  });

  it("no record ends with the tab's first start answered or first removal applied, and with nothing less", async () => {
    const id = newId();
    const o = await join(id);
    await draw(id, o, 1);
    const since = async (f: (c: Client) => void) => {
      const k = newId();
      const a = await rejoin(id, asOf(k, 0, 3, EARLIER));
      expect(a.ready).toEqual(READY);
      f(a);
      await handled(a, o);
      const b = await rejoin(id, asOf(k, 1, 3, EARLIER));
      b.ws.close(1000);
      return b.ready;
    };
    expect(await since(() => {})).toEqual(READY);
    expect(await since((c) => (c.send(END), c.send(pts(1, 1)), c.send(start(1, 1, 99))))).toEqual(READY); // discarded
    expect(await since((c) => c.send(erase(77)))).toEqual(READY); // ignored: nothing applied
    expect(await since((c) => c.send(erase(0)))).toEqual({ type: "ready", first: 3, saved: [] });
    expect(await since((c) => (c.send(start(2, 2)), c.send(END)))).toEqual({ type: "ready", first: 3, saved: [1] });
    await seedStrokes(id, 499);
    expect(await since((c) => c.send(start(2, 2)))).toEqual({ type: "ready", first: 3, saved: [-1] });
  });

  it("a tab that only erased has a record after a restart", async () => {
    const id = newId();
    const k = newId();
    const o = await join(id);
    await draw(id, o, 1);
    await draw(id, o, 2);
    const a = await rejoin(id, as(k, 0));
    a.send(erase(0));
    await holds(id, 1);
    await abortAllDurableObjects();
    expect((await rejoin(id, asOf(k, 1, 0, a.wake))).ready).toEqual({ type: "ready", first: 0, saved: [] });
  });

  it("a tab whose record was dropped has no record; the others keep theirs", async () => {
    const id = newId();
    const gone = Array.from({ length: 101 }, (_, i) => String(i).padStart(22, "0")); // in the order they left
    await keep(id, Object.fromEntries(gone.map((t, i) => [`t${t}`, keptRecord({ answers: [i], left: 1000 + i })])));
    await rejoin(id); // the 101st record of a tab that left is one too many
    expect((await rejoin(id, asOf(gone[1], 1, 1, EARLIER))).ready).toEqual({ type: "ready", first: 0, saved: [1] });
    expect((await rejoin(id, asOf(gone[0], 1, 1, EARLIER))).ready).toEqual(READY);
  });

  it("when nothing could be saved, everyone leaving ends the room life, and its records in memory too", async () => {
    const id = newId();
    const k = newId();
    const a = await rejoin(id, as(k, 0));
    await failSaves(id);
    await draw(id, a, 1);
    await leave(id, a);
    const again = await rejoin(id, asOf(k, 1, 1, a.wake));
    expect(again.life).not.toBe(a.life);
    expect([again.board, again.ready]).toEqual([[], READY]);
  });

  it("a tab with no wake, and one with the current wake, are replayed their answers as before, and get no first or saved", async () => {
    const id = newId();
    const k = newId();
    const a = await rejoin(id, as(k, 0));
    await draw(id, a, 1);
    await draw(id, a, 2);
    await abortAllDurableObjects();
    const b = await rejoin(id, as(k, 1, 1));
    expect([b.replay, b.ready]).toEqual([[{ type: "accepted", stroke: 1 }], READY]);
    const c = await rejoin(id, asOf(k, 2, 0, b.wake));
    expect([c.replay, c.ready]).toEqual([[{ type: "accepted", stroke: 0 }, { type: "accepted", stroke: 1 }], READY]);
  });

  it("no message is added while people draw and erase in a room brought back (FR-31)", async () => {
    const id = newId();
    const a = await rejoin(id);
    await draw(id, a, 1);
    await abortAllDurableObjects();
    const b = await rejoin(id);
    const c = await rejoin(id);
    const [nb, nc] = [b.raw.length, c.raw.length];
    const n = await draw(id, b, 2);
    b.send(erase(0));
    await handled(b, c);
    expect(b.raw.slice(nb)).toEqual([{ type: "accepted", stroke: n }]);
    expect(c.raw.slice(nc).map((m) => m.type)).toEqual(["start", "end", "erase", "cursor"]);
  });

  it("a stroke applied and erased while saving failed, then a save that worked: after a restart it counts as saved (Review 2)", async () => {
    const id = newId();
    const k = newId();
    const a = await rejoin(id, as(k, 0));
    const o = await join(id);
    await failSaves(id);
    await draw(id, a, 1);
    o.send(erase(0));
    await holds(id);
    await mendSaves(id);
    await draw(id, o, 2);
    await holds(id, 1);
    await abortAllDurableObjects();
    expect((await rejoin(id, asOf(k, 1, 1, a.wake))).ready).toEqual({ type: "ready", first: 0, saved: [0] });
  });

  it("the same with a restart before such a save: it counts as not saved (Review 2)", async () => {
    const id = newId();
    const k = newId();
    const a = await rejoin(id, as(k, 0));
    const o = await join(id);
    await draw(id, a, 1);
    await holds(id, 0);
    await failSaves(id);
    await draw(id, a, 2);
    await holds(id, 0, 1);
    o.send(erase(1));
    await holds(id, 0);
    await abortAllDurableObjects();
    const b = await rejoin(id, asOf(k, 1, 2, a.wake));
    expect([b.board, b.ready]).toEqual([finished(0, 1), { type: "ready", first: 0, saved: [0, -1] }]);
  });

  it("a seen of 2^53 - 1 is answered at once with at most 1000 entries, and the room goes on (plan Q13; P10)", async () => {
    const id = newId();
    const k = newId();
    const o = await rejoin(id);
    const a = await rejoin(id, as(k, 0));
    await draw(id, a, 1);
    const b = await rejoin(id, asOf(k, 1, MAX_ID, EARLIER));
    expect(b.ready).toEqual({ type: "ready", first: MAX_ID - 1000, saved: Array(1000).fill(-1) });
    const n = await draw(id, o, 2);
    await vi.waitFor(() => expect(b.received.at(-1)).toEqual({ type: "end", stroke: n }));
    await draw(id, b, 3);
    await leave(id, o, b);
    expect((await rejoin(id)).board.filter((m) => m.type === "start")).toHaveLength(3); // what it left can be read
  });
});

// Spec 006 (T9): failing saves, retries and the notice.
// Records every try to save in the room and makes those that `fails` names fail, until it is changed. Lost at a restart.
async function controlSaves(id: string, fails: (rows: ReadonlyMap<string, Row>) => boolean = () => true) {
  const c = { fails, tries: [] as ReadonlyMap<string, Row>[], keys: () => c.tries.map((rows) => [...rows.keys()].sort()) };
  await runInDurableObject(stubFor(id), (room) => {
    const real = room.commit.bind(room);
    room.commit = (rows) => {
      c.tries.push(new Map(rows));
      if (c.fails(rows)) throw new Error("made to fail");
      real(rows);
    };
  });
  return c;
}
const works = () => false;
// Runs tick as if at `now`, everyone having answered the last ping.
const tickAt = (id: string, now: number) =>
  runInDurableObject(stubFor(id), (room) => {
    for (const p of room.participants.values()) p.lastSeenMs = now;
    room.tick(now);
  });
const RETRY_AFTER = 50_000; // plan "Server: timer in memory": so that one comes within 60 s

describe("The notice while saving fails (spec 006 FR-15, FR-19; plan D9)", () => {
  it("everyone gets saving once when it starts to fail and once when the board is saved again, each time; a tab joining meanwhile gets unsaved", async () => {
    const id = newId();
    const a = await join(id, newTab().query);
    const b = await join(id);
    const saves = await controlSaves(id);
    await draw(id, a, 1);
    await draw(id, b, 2);
    b.send(erase(0));
    await holds(id, 1);
    await draw(id, a, 3);
    const keyed = await rejoin(id);
    const keyless = await join(id);
    expect([keyed.raw[0].unsaved, keyless.raw[0].unsaved]).toEqual([true, true]);
    expect(keyed.board).toEqual([...finished(1, 2), ...finished(2, 3)]); // the room goes on as before
    for (const c of [a, b]) expect(savings(c)).toEqual([true]);

    saves.fails = works;
    await draw(id, b, 4);
    await draw(id, a, 5);
    await handled(a, b);
    await handled(b, a);
    await handled(a, keyed);
    await handled(a, keyless);
    for (const c of [a, b]) expect(savings(c)).toEqual([true, false]);
    for (const c of [keyed, keyless]) expect(savings(c)).toEqual([false]);
    expect((await join(id)).raw[0].unsaved).toBe(false);
    expect(strokesOf(await keptOf(id))).toEqual(["s1", "s2", "s3", "s4"]);

    saves.fails = () => true;
    await draw(id, a, 6);
    await handled(a, b);
    await handled(b, a);
    for (const c of [a, b]) expect(savings(c)).toEqual([true, false, true]);
  });

  // Each way a change is applied. What `b` receives because of it starts with saving, and so does what its author receives.
  it.each<[string, (a: Client) => void, string[]]>([
    ["a stroke's end", (a) => a.send(END), ["end"]],
    ["a removal", (a) => a.send(erase(0)), ["erase"]],
    ["the end of a stroke whose drawer leaves", (a) => a.ws.close(1000), ["end", "hide"]],
  ])("the order: %s whose save fails reaches nobody before saving does", async (_, change, types) => {
    const id = newId();
    const b = await join(id, newTab().query);
    await draw(id, b, 1);
    const a = await join(id, newTab().query);
    await draw(id, a, 2, false);
    await b.until(() => b.raw.at(-1)!.type === "start");
    const [na, nb] = [a.raw.length, b.raw.length];
    await failSaves(id);
    change(a);
    await b.until(() => b.raw.length >= nb + 1 + types.length);
    expect(b.raw.slice(nb).map((m) => m.type)).toEqual(["saving", ...types]);
    expect(b.raw[nb]).toEqual({ type: "saving", unsaved: true });
    if (types.includes("hide")) return;
    // The author learns that the change was applied from the answer to its next start, or from another's later change.
    a.send(END);
    a.send(start(3, 3));
    await a.until(() => a.raw.at(-1)!.type === "accepted");
    expect(a.raw.slice(na).map((m) => m.type)).toEqual(["saving", "accepted"]);
  });

  it("the order at a readmission: the save of its earlier connection's stroke fails, the others get saving before the end, and its welcome says unsaved", async () => {
    const id = newId();
    const k = newId();
    const b = await join(id);
    const a = await rejoin(id, as(k, 0));
    await draw(id, a, 1, false);
    await b.until(() => b.raw.at(-1)!.type === "start");
    const nb = b.raw.length;
    await failSaves(id);
    const again = await rejoin(id, asOf(k, 1, 0, a.wake));
    expect(again.raw[0]).toMatchObject({ type: "welcome", unsaved: true });
    expect(savings(again)).toEqual([]);
    expect(again.ready).toMatchObject({ stroke: 0, count: 1 });
    await b.until(() => b.raw.length >= nb + 3);
    expect(b.raw.slice(nb).map((m) => m.type)).toEqual(["saving", "end", "hide"]);
  });
});

describe("Saving again (spec 006 FR-19, FR-25; plan D5, D15, Q33)", () => {
  it("in a quiet room a retry comes 50 s after the last try, whatever asked for it; one that fails sends nothing, one that works ends the notice", async () => {
    const id = newId();
    const a = await join(id);
    await draw(id, a, 1);
    const saves = await controlSaves(id);
    await draw(id, a, 2);
    await tickAt(id, Date.now() + RETRY_AFTER - 10_000); // the change's own try was less than 10 s ago
    expect(saves.tries).toHaveLength(1);
    const t = Date.now() + RETRY_AFTER;
    await tickAt(id, t);
    expect(saves.tries).toHaveLength(2);
    await tickAt(id, t + RETRY_AFTER - 1);
    expect(saves.tries).toHaveLength(2);
    await tickAt(id, t + RETRY_AFTER);
    expect(saves.tries).toHaveLength(3);
    expect(savings(a)).toEqual([true]);
    saves.fails = works;
    await tickAt(id, t + 2 * RETRY_AFTER);
    expect(saves.tries).toHaveLength(4);
    await a.until(() => savings(a).length === 2);
    expect(savings(a)).toEqual([true, false]);
    expect(strokesOf(await keptOf(id))).toEqual(["s0", "s1"]);
    await tickAt(id, t + 10 * RETRY_AFTER); // nothing to retry any more
    expect(saves.tries).toHaveLength(4);
  });

  it("everything missed is written in one transaction", async () => {
    const id = newId();
    const k = newTab();
    const a = await join(id, k.query);
    const b = await join(id);
    await drawLine(a, [b], 0);
    await drawLine(a, [b], 1);
    const saves = await controlSaves(id);
    await draw(id, a, 2);
    await draw(id, b, 3);
    b.send(cut([0], [runs(0, 10)]));
    b.send(erase(1));
    await holds(id, 0, 2, 3);
    expect(saves.tries).toHaveLength(4);
    saves.fails = works;
    await tickAt(id, Date.now() + RETRY_AFTER);
    expect(saves.tries).toHaveLength(5);
    expect(saves.keys()[4]).toEqual(["s0", "s1", "s2", "s3", k.key, "visit"]);
    expect(saves.tries[4].get("s1")).toBe(null);
    const rows = await keptOf(id);
    expect(strokesOf(rows)).toEqual(["s0", "s2", "s3"]);
    expect(JSON.parse(rows.s0).r).toBe(runs(0, 10));
    expect(recordOf(rows, k.key).answers).toEqual([0, 1, 2]);
  });

  it("a small save that would fit does not end the notice, nor write part of what was missed", async () => {
    const id = newId();
    const a = await join(id);
    await draw(id, a, 1);
    const before = await keptOf(id);
    const saves = await controlSaves(id, (rows) => rows.get("s1") != null); // stroke 1 doesn't fit, anything else does
    await draw(id, a, 2);
    await draw(id, a, 3);
    a.send(erase(0));
    await holds(id, 1, 2);
    await tickAt(id, Date.now() + RETRY_AFTER);
    expect(saves.tries).toHaveLength(4);
    expect(savings(a)).toEqual([true]);
    expect(await keptOf(id)).toEqual(before);
    a.send(erase(1)); // now all of it fits
    await a.until(() => savings(a).length === 2);
    expect(strokesOf(await keptOf(id))).toEqual(["s2"]);
  });

  it("a stroke still being drawn asks for no save and does not keep the notice up", async () => {
    const id = newId();
    const k = newTab();
    const a = await join(id, k.query);
    const b = await join(id);
    const saves = await controlSaves(id);
    await draw(id, a, 1);
    await draw(id, a, 2, false);
    a.send(pts(3, 3));
    a.send(pts(4, 4));
    await handled(a, b);
    expect(saves.tries).toHaveLength(1);
    saves.fails = works;
    a.send(pts(5, 5));
    await handled(a, b);
    expect(saves.tries).toHaveLength(1);
    await tickAt(id, Date.now() + RETRY_AFTER);
    await a.until(() => savings(a).length === 2);
    expect(savings(a)).toEqual([true, false]);
    const rows = await keptOf(id);
    expect(strokesOf(rows)).toEqual(["s0"]);
    expect(recordOf(rows, k.key).answers).toEqual([0, null]);
    a.send(END);
    await holds(id, 0, 1);
    expect(strokesOf(await keptOf(id))).toEqual(["s0", "s1"]);
  });

  it("a stroke end and a removal right after the catch-up are each saved by their own save; if that one fails the notice shows again", async () => {
    for (const fails of [works, (rows: ReadonlyMap<string, Row>) => rows.get("s3") != null]) {
      const id = newId();
      const a = await join(id);
      await draw(id, a, 1);
      const saves = await controlSaves(id);
      await draw(id, a, 2);
      saves.fails = fails;
      saves.tries.length = 0;
      // All at once: the first end is the catch-up.
      for (const m of [start(3, 3), END, start(4, 4), END, erase(0)]) a.send(m);
      await holds(id, 1, 2, 3);
      if (fails === works) {
        expect(saves.keys()).toEqual([["s1", "s2", "visit"], ["s3"], ["s0"]]);
        expect(savings(a)).toEqual([true, false]);
        expect(strokesOf(await keptOf(id))).toEqual(["s1", "s2", "s3"]);
      } else {
        expect(saves.keys()).toEqual([["s1", "s2", "visit"], ["s3"], ["s0", "s3", "visit"]]);
        await a.until(() => savings(a).length === 3);
        expect(savings(a)).toEqual([true, false, true]);
        expect(strokesOf(await keptOf(id))).toEqual(["s0", "s1", "s2"]);
      }
    }
  });

  it.each([["a new room", false], ["a room with something kept", true]])(
    "a retry with nothing waiting still tries storage, in %s: the notice goes only when that works",
    async (_, kept) => {
      const id = newId();
      const a = await rejoin(id); // draws nothing unless something is to be kept
      const b = await join(id); // without a key
      const n = kept ? await draw(id, a, 1) : null;
      const before = await keptOf(id);
      const saves = await controlSaves(id);
      const lost = await draw(id, b, 2);
      b.send(erase(lost));
      await (n === null ? holds(id) : holds(id, n));
      await runInDurableObject(stubFor(id), (room) => expect(room.waiting.size).toBe(0));
      saves.tries.length = 0;
      const t = Date.now() + RETRY_AFTER;
      await tickAt(id, t);
      expect(saves.keys()).toEqual([kept ? ["visit"] : ["room", "visit"]]);
      await handled(a, b);
      expect(savings(b)).toEqual([true]);
      expect(await keptOf(id)).toEqual(before);
      saves.fails = works;
      await tickAt(id, t + RETRY_AFTER);
      await b.until(() => savings(b).length === 2);
      expect(savings(b)).toEqual([true, false]);
      expect(Object.keys(await keptOf(id)).sort()).toEqual(kept ? Object.keys(before).sort() : ["room", "visit"]);
      await abortAllDurableObjects();
      const c = await rejoin(id);
      expect([c.life, c.board]).toEqual([a.life, kept ? finished(0, 1) : []]);
    },
  );

  it("a saved board of 500 erased and 500 new strokes finished while saving fails are written in one transaction (Review 9; P10)", async () => {
    const id = newId();
    await keep(id, Object.fromEntries(Array.from({ length: 500 }, (_, n) => [`s${n}`, keptStroke(n, n)])));
    const k = newTab();
    const a = await rejoin(id, k.query);
    const saves = await controlSaves(id);
    for (let n = 0; n < 500; n += 250) {
      // Each half starts a new second for the message rate (spec 002 FR-27).
      await runInDurableObject(stubFor(id), (room) => {
        for (const p of room.participants.values()) p.strokeWindow = [];
      });
      for (let i = n; i < n + 250; i += 10) a.send(erase(...Array.from({ length: 10 }, (_, j) => i + j)));
      await vi.waitFor(() => runInDurableObject(stubFor(id), (room) => expect(room.strokes.size).toBe(250 - n)));
    }
    // 499 in the room itself, to stay under the message rate; the last one through the protocol.
    await seedStrokes(id, 499);
    await runInDurableObject(stubFor(id), (room) => {
      for (const p of room.participants.values()) p.strokeWindow = [];
      for (const n of room.strokes.keys()) room.waiting.add(`s${n}`);
    });
    await draw(id, a, 7);
    const fresh = await runInDurableObject(stubFor(id), (room) => [...room.strokes.keys()].map((n) => `s${n}`));
    expect(fresh).toHaveLength(500);
    expect(strokesOf(await keptOf(id))).toHaveLength(500);
    saves.fails = works;
    saves.tries.length = 0;
    await tickAt(id, Date.now() + RETRY_AFTER);
    expect(saves.tries).toHaveLength(1);
    const rows = [...saves.tries[0]];
    expect(rows.filter(([key, v]) => key[0] === "s" && v === null)).toHaveLength(500);
    expect(rows.filter(([key, v]) => key[0] === "s" && v !== null)).toHaveLength(500);
    expect(rows.filter(([key]) => key[0] !== "s").map(([key]) => key).sort()).toEqual([k.key, "visit"]);
    expect(strokesOf(await keptOf(id))).toEqual([...fresh].sort());
    await abortAllDurableObjects();
    expect((await rejoin(id)).board.filter((m) => m.type === "start").map((m) => `s${m.stroke}`)).toEqual(fresh);
  });
});

describe("A room that ends while saving fails (spec 006 FR-2, FR-15, FR-24, FR-25; G3)", () => {
  it.each(ENDS)("%s: what was kept before is whole, and the room brought back shows no notice until a save fails in it", async (_, v, stop) => {
    const id = newId();
    const a = await rejoin(id);
    const b = await join(id);
    await draw(id, a, 1);
    await draw(id, a, 2);
    await failSaves(id);
    await draw(id, a, 3);
    b.send(erase(0));
    await holds(id, 1, 2);
    const before = strokesOf(await keptOf(id));
    await stop(id, a, b);
    expect(strokesOf(await keptOf(id))).toEqual(before);
    await atVersion(v, async () => {
      await failSaves(id); // saves go on failing, reading works
      const c = await rejoin(id, newTab().query, v);
      expect(c.raw[0].unsaved).toBe(false);
      expect(c.board).toEqual([...finished(0, 1), ...finished(1, 2)]);
      await tickAt(id, Date.now() + 10 * RETRY_AFTER);
      expect(savings(c)).toEqual([]);
      await draw(id, c, 4);
      expect(savings(c)).toEqual([true]);
    });
  });

  it("everyone leaves once saving works again, before any change or retry: everything is saved", async () => {
    const id = newId();
    const a = await rejoin(id);
    await draw(id, a, 1);
    const saves = await controlSaves(id);
    await draw(id, a, 2);
    a.send(erase(0));
    await holds(id, 1);
    saves.fails = works;
    await leave(id, a);
    const b = await rejoin(id);
    expect([b.board, b.raw[0].unsaved]).toEqual([finished(1, 2), false]);
  });

  it("the last participant leaves while drawing and that save fails: one more try, which saves the stroke", async () => {
    const id = newId();
    const a = await rejoin(id);
    await draw(id, a, 1, false);
    const saves = await controlSaves(id, () => saves.tries.length === 1);
    await leave(id, a);
    expect(saves.tries[0].get("s0")).toBe(saves.tries[1].get("s0"));
    expect((await rejoin(id)).board).toEqual(finished(0, 1));
  });

  it("a failure that resets the room: what was kept before is whole, and nobody got saving", async () => {
    const id = newId();
    const a = await rejoin(id);
    const b = await join(id);
    await draw(id, a, 1);
    const before = await keptOf(id);
    await runInDurableObject(stubFor(id), (room) => {
      room.commit = () => {}; // writes nothing and reports nothing: the room stops before it can
    });
    await draw(id, a, 2);
    await abortAllDurableObjects();
    await a.closed();
    await b.closed();
    expect([savings(a), savings(b)]).toEqual([[], []]);
    expect(await keptOf(id)).toEqual(before);
    const c = await rejoin(id);
    expect([c.board, c.raw[0].unsaved]).toEqual([finished(0, 1), false]);
  });

  it.each(SAME_VERSION)("identities lost when %s while saving fails are never given again", async (_, __, stop) => {
    const id = newId();
    const first = await rejoin(id);
    const given = [await draw(id, first, 1)];
    await stop(id, first);
    for (let i = 0; i < 3; i++) {
      const c = await rejoin(id);
      await failSaves(id);
      given.push(await draw(id, c, 2), await draw(id, c, 3, false));
      await stop(id, c);
    }
    const c = await rejoin(id);
    expect(c.board).toEqual(finished(0, 1));
    await runInDurableObject(stubFor(id), (room) => void Reflect.deleteProperty(room, "commit"));
    given.push(await draw(id, c, 4));
    expect(new Set(given).size).toBe(given.length);
    expect(given).toEqual([...given].sort((x, y) => x - y));
  });
});

// Spec 006 (T10, first sitting): who is in the room and when each tab left, and the records' limits.
type Kept = Record<string, string>;
const MINUTE = 60_000;
const visitOf = (rows: Kept): { here: boolean; at: number } => JSON.parse(rows.visit);
const logOf = (rows: Kept, key: string): TabLog => JSON.parse(rows[key]);
// A moment after `from` and not after now: waiting for the room moves a faked date a little.
const since = (from: number) => ({
  asymmetricMatch: (v: unknown) => typeof v === "number" && v >= from && v <= Date.now(),
  toString: () => `a time from ${from} on`,
});
// Runs `f` with a date the test moves. Only Date is faked, which works across restarts (plan "Testing strategy").
async function withDate(f: (move: (ms: number) => number) => Promise<void>) {
  vi.useFakeTimers({ toFake: ["Date"] });
  try {
    await f((ms) => (vi.setSystemTime(Date.now() + ms), Date.now()));
  } finally {
    vi.useRealTimers();
  }
}
// A write given a stroke; one of `visit` or of records alone is not.
const givenStroke = (rows: ReadonlyMap<string, Row>) => [...rows].some(([key, v]) => key[0] === "s" && v !== null);
const tabsOf = (id: string) => runInDurableObject(stubFor(id), (room) => [...room.tabs.keys()]);
const recordsIn = (rows: Kept) => Object.keys(rows).filter((key) => key[0] === "t").map((key) => key.slice(1)).sort();
// `n` tabs that left, in this order, long before now, each with a record.
const goneTabs = (n: number) => Array.from({ length: n }, (_, i) => String(i).padStart(22, "0"));
const goneRows = (tabs: string[]) => Object.fromEntries(tabs.map((t, i) => [`t${t}`, keptRecord({ answers: [i], left: 1000 + i })]));
// A tab joins, draws and leaves, with `n` others in the room.
async function drawsAndLeaves(id: string, n: number, tab = newId()) {
  const c = await rejoin(id, as(tab, 0));
  await draw(id, c, 1);
  c.ws.close(1000);
  await inRoom(id, n);
  return tab;
}

describe("Who is in the room is recorded (spec 006 FR-12, FR-22, FR-30)", () => {
  it("each leaving and return of a tab with a record, everyone's leaving and the next visit, with their times", async () =>
    withDate(async (move) => {
      const id = newId();
      const k = newId();
      const o = await join(id);
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      const first = await keptOf(id);
      expect([visitOf(first).here, logOf(first, `t${k}`).left]).toEqual([true, null]);

      const left = move(MINUTE);
      a.ws.close(1000);
      await inRoom(id, 1);
      let rows = await keptOf(id);
      expect(logOf(rows, `t${k}`)).toEqual({ first: 0, answers: [0], cut: null, left: since(left), restart: false });
      expect(rows.visit).toBe(first.visit); // somebody is still there

      move(MINUTE);
      const b = await rejoin(id, as(k, 1, 1));
      rows = await keptOf(id);
      expect([logOf(rows, `t${k}`).left, rows.visit]).toEqual([null, first.visit]);

      const empty = move(MINUTE);
      await leave(id, o, b);
      rows = await keptOf(id);
      expect(visitOf(rows)).toEqual({ here: false, at: since(empty) });
      expect(logOf(rows, `t${k}`)).toMatchObject({ left: since(empty), restart: false });

      const back = move(MINUTE);
      await rejoin(id, as(k, 2, 1));
      rows = await keptOf(id);
      expect(visitOf(rows)).toEqual({ here: true, at: since(back) });
      expect(logOf(rows, `t${k}`)).toMatchObject({ left: null, restart: false });
    }));

  it("the last participant leaves while drawing its first stroke: what is kept says that nobody is there", async () => {
    const id = newId();
    const k = newTab();
    const t = Date.now();
    const a = await rejoin(id, k.query);
    await draw(id, a, 1, false);
    await leave(id, a);
    const rows = await keptOf(id);
    expect(visitOf(rows)).toEqual({ here: false, at: since(t) });
    expect(logOf(rows, k.key)).toMatchObject({ answers: [0], left: since(t), restart: false });
  });

  it("a readmission that removes the tab's own earlier connection is no leaving, and a tab that only watches writes nothing", async () => {
    const id = newId();
    const k = newId();
    const o = await join(id);
    const a = await rejoin(id, as(k, 0));
    await draw(id, a, 1);
    const before = await keptOf(id);
    const saves = await controlSaves(id, works);
    const b = await rejoin(id, as(k, 1, 1));
    const w = await rejoin(id);
    w.ws.close(1000);
    await inRoom(id, 2);
    expect(saves.keys()).toEqual([]);
    expect(await keptOf(id)).toEqual(before);
    await leave(id, o, b);
    expect(logOf(await keptOf(id), `t${k}`).left).not.toBe(null);
  });

  it("a visit and a return that can't be recorded: the tab is admitted, no notice shows, and tick records both within 60 s", async () =>
    withDate(async (move) => {
      const id = newId();
      const k = newId();
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      await leave(id, a);
      const before = await keptOf(id);
      const saves = await controlSaves(id);
      const t = move(MINUTE);
      const b = await rejoin(id, as(k, 1, 1));
      expect([b.board, b.raw[0].unsaved]).toEqual([finished(0, 1), false]);
      expect(saves.keys()).toEqual([["t" + k, "visit"]]);
      expect(await keptOf(id)).toEqual(before);
      const tried = Date.now();
      await tickAt(id, t + RETRY_AFTER - 10_000);
      expect(saves.tries).toHaveLength(1); // at most once every 50 s
      await tickAt(id, tried + RETRY_AFTER);
      expect(saves.tries).toHaveLength(2);
      saves.fails = works;
      await tickAt(id, tried + 2 * RETRY_AFTER);
      expect(saves.tries).toHaveLength(3);
      const rows = await keptOf(id);
      expect(visitOf(rows)).toEqual({ here: true, at: since(t) });
      expect(logOf(rows, `t${k}`)).toMatchObject({ left: null, restart: false });
      await tickAt(id, tried + 9 * RETRY_AFTER); // nothing pending any more
      expect(saves.tries).toHaveLength(3);
      expect(savings(b)).toEqual([]);
      const c = await join(id);
      expect(c.raw[0].unsaved).toBe(false);
    }));

  it("a save that works writes what is pending too", async () => {
    const id = newId();
    const k = newId();
    const a = await rejoin(id, as(k, 0));
    await draw(id, a, 1);
    await leave(id, a);
    const saves = await controlSaves(id);
    const b = await rejoin(id, as(k, 1, 1));
    const again = await rejoin(id, as(k, 2, 1));
    await b.closed();
    expect(saves.tries).toHaveLength(2); // one for each join, as its last step
    const o = await join(id);
    saves.fails = works;
    saves.tries.length = 0;
    const n = await draw(id, o, 2);
    expect(saves.keys()).toEqual([[`s${n}`, "t" + k, "visit"]]);
    expect(visitOf(await keptOf(id)).here).toBe(true);
    await tickAt(id, Date.now() + 9 * RETRY_AFTER);
    expect(saves.tries).toHaveLength(1);
    expect([savings(again), savings(o)]).toEqual([[], []]);
  });

  it("a tab's leaving that can't be recorded shows no notice, and tick records it with its own time", async () =>
    withDate(async (move) => {
      const id = newId();
      const k = newId();
      const o = await join(id);
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      const saves = await controlSaves(id);
      const left = move(MINUTE);
      a.ws.close(1000);
      await inRoom(id, 1);
      const upTo = Date.now();
      saves.fails = works;
      move(MINUTE);
      await tickAt(id, Date.now());
      const log = logOf(await keptOf(id), `t${k}`);
      expect(log.left).toEqual(since(left));
      expect(log.left).toBeLessThanOrEqual(upTo);
      expect(savings(o)).toEqual([]);
    }));

  it("a silent tab that tick removes left at the time of that tick", async () => {
    const id = newId();
    const k = newTab();
    await join(id);
    await draw(id, await rejoin(id, k.query), 1);
    const now = Date.now() + 20_000;
    await runInDurableObject(stubFor(id), (room) => {
      for (const p of room.participants.values()) if (p.tab === null) p.lastSeenMs = now;
      room.tick(now);
    });
    expect(logOf(await keptOf(id), k.key)).toMatchObject({ left: now, restart: false });
  });

  it("a return that could not be recorded before a restart: the tab counts as having left at its recorded leaving", async () =>
    withDate(async (move) => {
      const id = newId();
      const k = newId();
      const o = await join(id);
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      a.ws.close(1000);
      await inRoom(id, 1);
      const left = logOf(await keptOf(id), `t${k}`).left;
      await failSaves(id);
      move(MINUTE);
      await rejoin(id, as(k, 1, 1));
      expect(savings(o)).toEqual([]);
      await abortAllDurableObjects();
      await join(id);
      expect(logOf(await keptOf(id), `t${k}`)).toMatchObject({ left, restart: false });
    }));
});

describe("Nothing kept, nothing recorded (spec 006 FR-9, FR-11, FR-15; plan Storage, N1, N6, Review 2)", () => {
  it("a new board whose first save fails for the stroke only: a join, a retry and everyone leaving write no key (N1)", async () => {
    const id = newId();
    const a = await rejoin(id);
    const saves = await controlSaves(id, givenStroke);
    await draw(id, a, 1);
    expect(await keptOf(id)).toEqual({});
    const b = await rejoin(id);
    expect(await keptOf(id)).toEqual({});
    await tickAt(id, Date.now() + RETRY_AFTER);
    expect(await keptOf(id)).toEqual({});
    a.ws.close(1000);
    await inRoom(id, 1);
    expect(await keptOf(id)).toEqual({});
    await leave(id, b);
    expect(await keptOf(id)).toEqual({});
    expect(saves.tries.every(givenStroke)).toBe(true); // nothing was even tried without the stroke
    const c = await rejoin(id);
    expect(c.board).toEqual([]);
    expect(c.life).not.toBe(a.life);
  });

  it("once what was kept is gone from storage, a visit writes nothing and the next first save writes room and visit again", async () => {
    const id = newId();
    const a = await rejoin(id);
    await draw(id, a, 1);
    await leave(id, a);
    await runInDurableObject(stubFor(id), (_, s) => {
      for (const [key] of [...s.storage.kv.list()]) s.storage.kv.delete(key); // as a deletion leaves it; the room stays in memory
    });
    const b = await rejoin(id);
    expect([b.board, await keptOf(id)]).toEqual([[], {}]);
    expect(b.life).not.toBe(a.life);
    await leave(id, b);
    expect(await keptOf(id)).toEqual({});
    const c = await rejoin(id);
    const n = await draw(id, c, 2);
    expect(Object.keys(await keptOf(id))).toEqual(expect.arrayContaining(["room", `s${n}`, "visit"]));
    expect(visitOf(await keptOf(id)).here).toBe(true); // not what the last leave left unwritten
    await abortAllDurableObjects();
    expect((await rejoin(id)).board).toEqual(finished(n, 2));
  });

  it("after a new version, while saving fails only visit is written; the first save that works updates room and deletes the old records, in one transaction (N6)", async () => {
    const id = newId();
    const k = newTab();
    const a = await rejoin(id, k.query);
    await draw(id, a, 1);
    await abortAllDurableObjects();
    const before = await keptOf(id);
    await atVersion(NEXT, async () => {
      let saves = await controlSaves(id);
      const b = await rejoin(id, newTab().query, NEXT);
      await draw(id, b, 2);
      saves.fails = givenStroke;
      saves.tries.length = 0;
      const t = Date.now() + RETRY_AFTER;
      await tickAt(id, t);
      expect(saves.tries.map(givenStroke)).toEqual([true, false]);
      expect(saves.keys()[1]).toEqual(["visit"]);
      let rows = await keptOf(id);
      expect(rows.visit).not.toBe(before.visit);
      expect({ ...rows, visit: "" }).toEqual({ ...before, visit: "" });
      saves.tries.length = 0;
      await tickAt(id, t + RETRY_AFTER);
      expect(saves.keys()[0]).toEqual(expect.arrayContaining(["room", k.key])); // still to be done

      await abortAllDurableObjects();
      saves = await controlSaves(id);
      const c = await rejoin(id, asOf(k.key.slice(1), 1, 0, a.wake), NEXT); // ignored again
      expect([c.replay, c.board, c.ready]).toEqual([[], finished(0, 1), READY]);
      const o = await rejoin(id, newTab().query, NEXT);
      const n = await draw(id, o, 3);
      saves.fails = works;
      saves.tries.length = 0;
      await tickAt(id, Date.now() + RETRY_AFTER);
      expect(saves.tries).toHaveLength(1);
      expect(saves.tries[0].get(k.key)).toBe(null);
      rows = await keptOf(id);
      expect(JSON.parse(rows.room).version).toBe(NEXT);
      expect(strokesOf(rows)).toEqual(["s0", `s${n}`]);
      expect(recordsIn(rows)).not.toContain(k.key.slice(1));
    });
  });

  it("after a new version, a join's own write updates room and deletes the old records too, in one transaction (N6)", async () => {
    const id = newId();
    const k = newTab();
    await draw(id, await rejoin(id, k.query), 1);
    await abortAllDurableObjects();
    await atVersion(NEXT, async () => {
      const saves = await controlSaves(id, works);
      await rejoin(id, newTab().query, NEXT);
      expect(saves.keys()).toEqual([["room", k.key, "visit"]]);
      const rows = await keptOf(id);
      expect(Object.keys(rows).sort()).toEqual(["room", "s0", "visit"]);
      expect(JSON.parse(rows.room).version).toBe(NEXT);
    });
  });

  it("while saving fails no record is written on its own: a leaving waits for the stroke it belongs with (Review 2)", async () => {
    const id = newId();
    const k = newTab();
    const o = await join(id);
    const a = await rejoin(id, k.query);
    await draw(id, a, 1);
    const before = await keptOf(id);
    const saves = await controlSaves(id, givenStroke);
    const t = Date.now();
    await draw(id, a, 2);
    a.ws.close(1000);
    await inRoom(id, 1);
    const b = await rejoin(id);
    expect(await keptOf(id)).toEqual(before);
    await tickAt(id, Date.now() + RETRY_AFTER);
    expect((await keptOf(id))[k.key]).toBe(before[k.key]);
    saves.fails = works;
    saves.tries.length = 0;
    await tickAt(id, Date.now() + 2 * RETRY_AFTER);
    expect(saves.keys()).toEqual([["s1", k.key, "visit"]]);
    expect(logOf(await keptOf(id), k.key)).toMatchObject({ answers: [0, 1], left: since(t), restart: false });
    await leave(id, o, b);
  });

  it("everyone leaves and the last save fails: visit alone is written, with the leaving's time (Review 2)", async () =>
    withDate(async (move) => {
      const id = newId();
      const k = newTab();
      const a = await rejoin(id, k.query);
      await draw(id, a, 1);
      const before = await keptOf(id);
      await controlSaves(id, givenStroke);
      await draw(id, a, 2);
      const left = move(MINUTE);
      await leave(id, a);
      const rows = await keptOf(id);
      expect(visitOf(rows)).toEqual({ here: false, at: since(left) });
      expect({ ...rows, visit: "" }).toEqual({ ...before, visit: "" });
    }));
});

describe("Tabs that were in the room at a restart (spec 006 FR-22; plan Review 3)", () => {
  // Tab k drew and was in the room when it stopped; a join of another tab a minute later does the reading.
  async function restarted(move: (ms: number) => number) {
    const id = newId();
    const k = newTab();
    await draw(id, await rejoin(id, k.query), 1);
    await abortAllDurableObjects();
    expect(logOf(await keptOf(id), k.key).left).toBe(null);
    const at = move(MINUTE);
    return { id, k, at };
  }

  it("the join that does the reading writes that they left then, by a restart; a later reading changes nothing of it", async () =>
    withDate(async (move) => {
      const { id, k, at } = await restarted(move);
      const b = await rejoin(id);
      const marked = logOf(await keptOf(id), k.key);
      expect(marked).toMatchObject({ answers: [0], left: since(at), restart: true });
      await leave(id, b);
      move(24 * 60 * MINUTE);
      await rejoin(id);
      expect(logOf(await keptOf(id), k.key)).toEqual(marked);
      const left = await runInDurableObject(stubFor(id), (room) => room.tabs.get(k.key.slice(1))!.left);
      expect(left).toBe(marked.left);
    }));

  it("one of them that returns is in the room again, and can be read back", async () =>
    withDate(async (move) => {
      const { id, k } = await restarted(move);
      await rejoin(id);
      const a = await rejoin(id, as(k.key.slice(1), 1, 1));
      expect(logOf(await keptOf(id), k.key)).toMatchObject({ left: null, restart: false });
      await abortAllDurableObjects();
      const c = await rejoin(id, asOf(k.key.slice(1), 2, 1, a.wake)); // does the reading itself
      expect(c.ready).toEqual({ type: "ready", first: 0, saved: [0] });
      expect(logOf(await keptOf(id), k.key)).toMatchObject({ left: null, restart: false });
    }));

  it("when that write fails, tick does it within 60 s, with no notice", async () =>
    withDate(async (move) => {
      const { id, k, at } = await restarted(move);
      const saves = await controlSaves(id);
      const b = await rejoin(id);
      expect(logOf(await keptOf(id), k.key).left).toBe(null);
      const upTo = Date.now();
      saves.fails = works;
      await tickAt(id, upTo + RETRY_AFTER);
      const log = logOf(await keptOf(id), k.key);
      expect(log).toMatchObject({ left: since(at), restart: true });
      expect(log.left).toBeLessThanOrEqual(upTo);
      expect(savings(b)).toEqual([]);
    }));

  it("a tab whose leaving could not be written is marked by the next reading, once", async () =>
    withDate(async (move) => {
      const id = newId();
      const k = newTab();
      const o = await join(id);
      const a = await rejoin(id, k.query);
      await draw(id, a, 1);
      await failSaves(id);
      a.ws.close(1000);
      await inRoom(id, 1);
      expect(savings(o)).toEqual([]);
      await abortAllDurableObjects();
      const at = move(MINUTE);
      await join(id);
      const marked = logOf(await keptOf(id), k.key);
      expect(marked).toMatchObject({ left: since(at), restart: true });
      await abortAllDurableObjects();
      move(MINUTE);
      await join(id);
      expect(logOf(await keptOf(id), k.key)).toEqual(marked);
    }));

  it("60 that drew leave after the restart, then everyone, and 40 more after the next reading: its record is the one dropped", async () =>
    withDate(async (move) => {
      const { id, k } = await restarted(move);
      const w = await rejoin(id);
      const drew: string[] = [];
      for (let i = 0; i < 60; i++) drew.push(await drawsAndLeaves(id, 1));
      await leave(id, w);
      move(20 * MINUTE);
      await rejoin(id);
      for (let i = 0; i < 39; i++) drew.push(await drawsAndLeaves(id, 1));
      expect(recordsIn(await keptOf(id))).toEqual([...drew, k.key.slice(1)].sort());
      drew.push(await drawsAndLeaves(id, 1));
      expect(recordsIn(await keptOf(id))).toEqual([...drew].sort());
      expect((await tabsOf(id)).filter((t) => t === k.key.slice(1))).toEqual([]);
    }));
});

describe("The records' order and limits (spec 006 FR-22, Q24, Q26; plan 'Server: a tab leaves')", () => {
  it("at most 100 that left: each further leaving drops the one that left longest ago, whatever its record's age, in storage too", async () => {
    const id = newId();
    const k = newId();
    const gone = goneTabs(100);
    await keep(id, { s0: keptStroke(0), ...goneRows(gone), [`t${k}`]: keptRecord({ answers: [0], left: 1 }) }); // k's record is there, and it left first
    const o = await rejoin(id, as(k, 0, 1)); // it is back before the limits are applied
    const all = async () => {
      const inMemory = (await tabsOf(id)).sort();
      expect(recordsIn(await keptOf(id))).toEqual(inMemory);
      return inMemory;
    };
    expect(await all()).toEqual([k, ...gone].sort());
    const w = await join(id);
    o.ws.close(1000);
    await inRoom(id, 1);
    expect(await all()).toEqual([k, ...gone.slice(1)].sort());
    // One that returns and leaves again goes by the later time.
    const back = await rejoin(id, as(gone[1], 1, 1));
    expect(await all()).toEqual([k, ...gone.slice(1)].sort()); // in the room it counts toward nothing
    back.ws.close(1000);
    await inRoom(id, 1);
    const last = await drawsAndLeaves(id, 1);
    expect(await all()).toEqual([k, gone[1], last, ...gone.slice(3)].sort());
    await leave(id, w);
  });

  it("the tabs of a restart are kept outside the 100 for 10 minutes; then tick drops what is over, with nobody joining or leaving", async () => {
    const id = newId();
    const k = newId();
    const gone = goneTabs(100);
    await keep(id, { s0: keptStroke(0), ...goneRows(gone), [`t${k}`]: keptRecord({ answers: [0] }) });
    const saves = await controlSaves(id, works);
    await join(id);
    expect(saves.keys()).toEqual([[`t${k}`, "visit"]]); // of the records read, only the one that changed is written
    const left = logOf(await keptOf(id), `t${k}`).left!;
    const after = await drawsAndLeaves(id, 1);
    expect(recordsIn(await keptOf(id))).toEqual([...gone.slice(1), k, after].sort());
    await tickAt(id, left + 10 * MINUTE - 1);
    expect(recordsIn(await keptOf(id))).toEqual([...gone.slice(1), k, after].sort());
    await tickAt(id, left + 10 * MINUTE);
    expect(recordsIn(await keptOf(id))).toEqual([...gone.slice(2), k, after].sort());
    expect((await tabsOf(id)).sort()).toEqual([...gone.slice(2), k, after].sort());
  });

  it("never more than 210: 10 in the room, 100 that left and 100 of restarts", async () => {
    const id = newId();
    const gone = goneTabs(103);
    const inside = Array.from({ length: 105 }, () => newId());
    await keep(id, { s0: keptStroke(0), ...goneRows(gone), ...Object.fromEntries(inside.map((t) => [`t${t}`, keptRecord({ answers: [0] })])) });
    const cs = [await rejoin(id)];
    for (let i = 1; i < 10; i++) cs.push(await rejoin(id));
    for (const c of cs) await draw(id, c, 1);
    const kept = recordsIn(await keptOf(id));
    expect(kept).toHaveLength(210);
    expect(kept.filter((t) => gone.includes(t))).toEqual(gone.slice(3));
    expect(kept.filter((t) => inside.includes(t))).toHaveLength(100);
    expect((await tabsOf(id)).sort()).toEqual(kept);
  });

  it("the limits hold in a room with nothing kept, and a record dropped before it was ever written leaves nothing waiting", async () => {
    const id = newId();
    const gone = goneTabs(100);
    const o = await join(id);
    await failSaves(id);
    const k = await drawsAndLeaves(id, 1);
    await runInDurableObject(stubFor(id), (room) => {
      room.tabs.get(k)!.left = 1; // it left first
      for (const [i, t] of gone.entries()) room.tabs.set(t, { first: 0, answers: [], cut: null, left: 1000 + i, restart: false });
      room.tick(Date.now());
      expect([...room.tabs.keys()]).toEqual(gone);
      expect([room.recorded.has(k), room.waiting.has(`t${k}`)]).toEqual([false, false]);
    });
    await leave(id, o);
    expect(await keptOf(id)).toEqual({});
  });

  it("a tab whose record the limits dropped is replayed nothing, has no record after a restart, and what it sends is new (G4)", async () => {
    const id = newId();
    const gone = goneTabs(100);
    await keep(id, { s0: keptStroke(0), s1: keptStroke(1), ...goneRows(gone) });
    const o = await rejoin(id);
    await drawsAndLeaves(id, 1);
    const a = await rejoin(id, asOf(gone[0], 1, 0, o.wake));
    expect([a.replay, a.ready]).toEqual([[], READY]);
    expect((await rejoin(id, asOf(gone[1], 1, 0, o.wake))).replay).toEqual([{ type: "accepted", stroke: 1 }]); // not dropped
    await abortAllDurableObjects();
    const b = await rejoin(id, asOf(gone[0], 2, 0, o.wake));
    expect([b.life, b.replay, b.ready]).toEqual([o.life, [], READY]);
    const n = await draw(id, b, 5);
    expect((await rejoin(id, asOf(gone[0], 3, 0, b.wake))).replay).toEqual([{ type: "accepted", stroke: n }]);
    expect(logOf(await keptOf(id), `t${gone[0]}`)).toMatchObject({ first: 0, answers: [n], left: null });
  });
});

describe("Tabs that only watched (spec 006 FR-22; P10; plan Gap 3)", () => {
  it("300 that only watch, one after another, leave no entry and push out no record", async () => {
    const id = newId();
    const gone = goneTabs(100);
    await keep(id, { s0: keptStroke(0), ...goneRows(gone) });
    await join(id);
    const before = await keptOf(id);
    for (let i = 0; i < 300; i++) {
      const w = await rejoin(id);
      w.ws.close(1000);
      if (i % 9 === 8) await inRoom(id, 1); // never more than the 10 a room holds
    }
    await inRoom(id, 1);
    expect((await tabsOf(id)).sort()).toEqual(gone);
    expect(await keptOf(id)).toEqual(before);
  }, 30_000);

  it("one with another live connection keeps its entry until that one goes too", async () => {
    const id = newId();
    const k = newId();
    await join(id);
    const late = await rejoin(id, as(k, 1, 3));
    const early = await rejoin(id, as(k, 0, 3)); // arrives after conn 1, so it removes nothing
    late.ws.close(1000);
    await inRoom(id, 2);
    expect(await tabsOf(id)).toEqual([k]);
    early.ws.close(1000);
    await inRoom(id, 1);
    expect(await tabsOf(id)).toEqual([]);
  });

  it("a tab with a record and another live connection has not left", async () => {
    const id = newId();
    const k = newTab();
    await join(id);
    const tab = k.key.slice(1);
    const one = await rejoin(id, as(tab, 1));
    const two = await rejoin(id, as(tab, 0));
    await draw(id, one, 1);
    one.ws.close(1000);
    await inRoom(id, 2);
    expect(logOf(await keptOf(id), k.key).left).toBe(null);
    two.ws.close(1000);
    await inRoom(id, 1);
    expect(logOf(await keptOf(id), k.key).left).not.toBe(null);
  });

  it("one that leaves, returns and draws: its first start is answered, and replayed after a loss", async () => {
    const id = newId();
    const k = newId();
    const o = await join(id);
    await draw(id, o, 1);
    const w = await rejoin(id, as(k, 0, 2));
    w.ws.close(1000);
    await inRoom(id, 1);
    const a = await rejoin(id, as(k, 1, 2));
    expect([a.replay, a.ready]).toEqual([[], READY]);
    const n = await draw(id, a, 2);
    a.ws.close(1000);
    await inRoom(id, 1);
    expect((await rejoin(id, as(k, 2, 2))).replay).toEqual([{ type: "accepted", stroke: n }]);
  });

  it("a tab with only a refused start, or that only erased, has a record: kept when it leaves, the refusal replayed when it returns", async () => {
    const id = newId();
    const k = newTab();
    const e = newTab();
    await keep(id, Object.fromEntries(Array.from({ length: 500 }, (_, n) => [`s${n}`, keptStroke(n)])));
    await join(id);
    const a = await rejoin(id, k.query);
    a.send(start(1, 1));
    await vi.waitFor(() => expect(a.received.at(-1)).toEqual({ type: "refused" }));
    const t = Date.now();
    a.ws.close(1000);
    await inRoom(id, 1);
    expect(logOf(await keptOf(id), k.key)).toEqual({ first: 0, answers: [null], cut: null, left: since(t), restart: false });
    expect((await rejoin(id, as(k.key.slice(1), 1, 0))).replay).toEqual([{ type: "refused" }]);
    const b = await rejoin(id, e.query);
    b.send(erase(0));
    await vi.waitFor(async () => expect(strokesOf(await keptOf(id))).toHaveLength(499));
    b.ws.close(1000);
    await inRoom(id, 2);
    expect(logOf(await keptOf(id), e.key)).toEqual({ first: 0, answers: [], cut: null, left: since(t), restart: false });
    expect(await tabsOf(id)).toEqual(expect.arrayContaining([k.key.slice(1), e.key.slice(1)]));
  });

  it("a discarded start and an erase that applied nothing give no record", async () => {
    const id = newId();
    const o = await join(id);
    await draw(id, o, 1);
    const before = await keptOf(id);
    const a = await rejoin(id);
    for (const m of [END, pts(1, 1), start(1, 1, 99), erase(77)]) a.send(m);
    await handled(a, o);
    a.ws.close(1000);
    await inRoom(id, 1);
    expect(await tabsOf(id)).toEqual([]);
    expect(await keptOf(id)).toEqual(before);
  });
});

// Spec 006 (T10, second sitting): the room's alarm, and the deletion after 30 days. Only the first case waits for one:
// the others set the date and run it. Their date starts far ahead, so that no alarm set in them ever comes due by itself.
const START = Date.UTC(2040, 0, 10, 12);
const THIRTY_DAYS = 30 * 24 * 60 * MINUTE;
const inFuture = (f: (move: (ms: number) => number) => Promise<void>) =>
  withDate((move) => {
    vi.setSystemTime(START);
    return f(move);
  });
const slotAfter = (id: string, ms: number) => nextSlot(ms, slotMinute(env.ROOMS.idFromName(id).toString()));
const alarmOf = (id: string) => runInDurableObject(stubFor(id), (_, s) => s.storage.getAlarm());
// Runs the room's alarm at `now`, whatever it is set for; as when the provider runs it, none is set meanwhile.
const alarmAt = (id: string, now: number) => {
  vi.setSystemTime(now);
  return runInDurableObject(stubFor(id), async (room, s) => {
    await s.storage.deleteAlarm();
    await room.alarm();
  });
};
// Runs it at the time it is set for, and gives that time.
async function nextAlarm(id: string): Promise<number> {
  const at = await alarmOf(id);
  if (at === null) throw new Error("no alarm is set");
  vi.setSystemTime(at);
  expect(await runDurableObjectAlarm(stubFor(id))).toBe(true);
  return at;
}
// Runs every alarm on time until nothing is kept for the room, and gives the time of the last one.
async function untilDeleted(id: string): Promise<number> {
  for (let i = 0; i < 40; i++) {
    const at = await nextAlarm(id);
    if (Object.keys(await keptOf(id)).length === 0) return at;
  }
  throw new Error("never deleted");
}
// Not before 30 days after `from`, and within 24 hours after that (FR-12).
const expect30Days = (deleted: number, from: number) => {
  expect(deleted - from).toBeGreaterThanOrEqual(THIRTY_DAYS);
  expect(deleted - from).toBeLessThanOrEqual(THIRTY_DAYS + DAY_MS);
};
// Records every alarm the room asks for, and makes them fail while `fails` is true. Lost at a restart.
async function controlAlarms(id: string, fails = false) {
  const c = { fails, asked: [] as number[] };
  await runInDurableObject(stubFor(id), (room) => {
    const real = room.setAlarm.bind(room);
    room.setAlarm = async (at) => {
      c.asked.push(at);
      if (c.fails) throw new Error("made to fail");
      await real(at);
    };
  });
  return c;
}
const failDeletion = (id: string) =>
  runInDurableObject(stubFor(id), (room) => {
    room.deleteAll = async () => {
      throw new Error("made to fail");
    };
  });
const mendDeletion = (id: string) => runInDurableObject(stubFor(id), (room) => void Reflect.deleteProperty(room, "deleteAll"));
// A saved board that somebody left at `at`.
const leftAt = (at: number, rows: Kept = {}) => ({ visit: encodeVisit(false, at), s0: keptStroke(0, 1), ...rows });

describe("The room's alarm, row by row (spec 006 FR-12, FR-29, FR-30; plan 'Server: alarm')", () => {
  it("an alarm that an earlier build left: run by the provider, it finds nothing kept and removes its trace", async () => {
    const id = newId();
    const size = () => runInDurableObject(stubFor(id), (_, s) => s.storage.sql.databaseSize);
    const empty = await size();
    await runInDurableObject(stubFor(id), (_, s) => s.storage.setAlarm(Date.now() + 200)); // as spec 005's build does
    expect(await size()).toBeGreaterThan(empty);
    await vi.waitFor(async () => expect(await size()).toBe(empty), 5000);
    expect([await alarmOf(id), await keptOf(id)]).toEqual([null, {}]);
  });

  it("nothing kept and someone in the room: nothing in memory changes, and the next stroke's end is a first save", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      const b = await rejoin(id);
      await draw(id, a, 1, false);
      await runInDurableObject(stubFor(id), (_, s) => s.storage.setAlarm(START));
      const memory = () =>
        runInDurableObject(stubFor(id), (room) =>
          JSON.stringify([room.life, room.nextStroke, [...room.strokes], [...room.tabs], [...room.recorded], [...room.participants.values()], [...room.waiting]]),
        );
      const before = await memory();
      const alarms = await controlAlarms(id);
      await alarmAt(id, START);
      expect(await memory()).toBe(before);
      expect([alarms.asked, await alarmOf(id), await keptOf(id)]).toEqual([[], null, {}]);
      a.send(END);
      await holds(id, 0);
      expect(Object.keys(await keptOf(id))).toEqual(expect.arrayContaining(["room", "s0", "visit"]));
      expect(await alarmOf(id)).toBe(slotAfter(id, START));
      await abortAllDurableObjects();
      const c = await rejoin(id);
      expect([c.life, c.board]).toEqual([a.life, finished(0, 1)]);
      expect(b.life).toBe(a.life);
    }));

  it("the same after a first save that failed: what is still to be saved is saved by the next one", async () =>
    inFuture(async (move) => {
      const id = newId();
      const a = await rejoin(id);
      const saves = await controlSaves(id);
      await draw(id, a, 1);
      await alarmAt(id, slotAfter(id, START));
      expect([await alarmOf(id), await keptOf(id)]).toEqual([null, {}]);
      saves.fails = works;
      move(MINUTE);
      await draw(id, a, 2);
      const rows = await keptOf(id);
      expect(strokesOf(rows)).toEqual(["s0", "s1"]);
      expect(typeof decodeKept(Object.entries(rows))).toBe("object"); // whole, with room and visit
      expect(await alarmOf(id)).toBe(slotAfter(id, Date.now()));
    }));

  it("what the room remembers of its storage goes with a deletion: the next save is a first one again", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      await leave(id, a);
      const saves = await controlSaves(id);
      const b = await rejoin(id); // its visit can't be recorded
      await runInDurableObject(stubFor(id), (_, s) => {
        for (const [key] of [...s.storage.kv.list()]) s.storage.kv.delete(key); // the room thinks something is kept
      });
      const remembered = () => runInDurableObject(stubFor(id), (room) => [...room.stored]);
      const before = await remembered();
      expect(before).toContain("s0");
      await failDeletion(id);
      await alarmAt(id, slotAfter(id, START));
      expect(await remembered()).toEqual(before); // not with one that fails
      await mendDeletion(id);
      await alarmAt(id, slotAfter(id, START));
      expect(await remembered()).toEqual([]);
      saves.fails = works;
      saves.tries.length = 0;
      await tickAt(id, Date.now() + RETRY_AFTER);
      expect([saves.tries.length, await alarmOf(id)]).toEqual([0, null]); // nothing kept: no visit and no alarm
      const t = Date.now() + 1; // the first save's visit is its own, not the one left unrecorded
      vi.setSystemTime(t);
      const n = await draw(id, b, 2);
      const rows = await keptOf(id);
      expect(visitOf(rows)).toEqual({ here: true, at: since(t) });
      expect(Object.keys(rows)).toEqual(expect.arrayContaining(["room", `s${n}`, "visit"]));
      expect(await alarmOf(id)).toBe(slotAfter(id, t));
    }));

  it("someone in the room: nothing is deleted or written, also when what is kept says everyone left over 30 days ago", async () =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START - 90 * DAY_MS));
      const before = await keptOf(id);
      await failSaves(id); // so that the visit can't be recorded
      const a = await rejoin(id);
      const b = await join(id);
      for (let i = 0; i < 3; i++) {
        const at = await nextAlarm(id);
        expect(await alarmOf(id)).toBe(at + DAY_MS); // the same time a day later: the next slot
        expect(await keptOf(id)).toEqual(before);
      }
      expect((await rejoin(id)).board).toEqual(a.board);
      expect(b.isClosed).toBe(false);
    }));

  it.each([
    ["a restart", VERSION],
    ["a restart as a new version", NEXT],
  ])("%s nobody returns from: the next slot records the leave, and the board goes 30 days after it, not before", async (_, v) =>
    inFuture(async (move) => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      const restart = move(8 * 60 * MINUTE);
      await abortAllDurableObjects();
      await atVersion(v, async () => {
        const before = await keptOf(id);
        const at = await nextAlarm(id);
        expect(at).toBeGreaterThanOrEqual(restart);
        expect(at - restart).toBeLessThanOrEqual(DAY_MS);
        expect(await keptOf(id)).toEqual({ ...before, visit: encodeVisit(false, at) });
        expect(await alarmOf(id)).toBe(at + THIRTY_DAYS);
        await alarmAt(id, at + THIRTY_DAYS - 1); // early, as it should never run
        expect(strokesOf(await keptOf(id))).toEqual(["s0"]);
        expect(await alarmOf(id)).toBe(at + THIRTY_DAYS);
        const deleted = await untilDeleted(id);
        expect(deleted).toBe(at + THIRTY_DAYS);
        expect30Days(deleted, restart);
        expect(await alarmOf(id)).toBe(null);
      });
    }));

  it("a leave that can't be recorded at a slot is tried at the next ones, and the 30 days count from the one that records it", async () =>
    inFuture(async () => {
      const id = newId();
      await keep(id, { s0: keptStroke(0, 1), visit: encodeVisit(true, START - 60 * DAY_MS) });
      const before = await keptOf(id);
      const first = slotAfter(id, START);
      await failSaves(id);
      await alarmAt(id, first);
      expect([await keptOf(id), await alarmOf(id)]).toEqual([before, first + DAY_MS]);
      await nextAlarm(id);
      expect([await keptOf(id), await alarmOf(id)]).toEqual([before, first + 2 * DAY_MS]);
      await mendSaves(id);
      const at = await nextAlarm(id);
      expect(visitOf(await keptOf(id))).toEqual({ here: false, at });
      expect(await untilDeleted(id)).toBe(at + THIRTY_DAYS);
    }));

  it.each([
    ["a millisecond before its 30 days", THIRTY_DAYS - 1],
    ["at once", 0],
    ["with a clock that went back", -5 * DAY_MS],
  ])("left less than 30 days ago (%s): nothing is deleted, and the alarm is at the first slot after the 30 days", async (_, after) =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START));
      const before = await keptOf(id);
      await alarmAt(id, START + after);
      expect(await keptOf(id)).toEqual(before);
      expect(await alarmOf(id)).toBe(slotAfter(id, START + THIRTY_DAYS));
    }));

  it.each([
    ["30 days ago exactly", THIRTY_DAYS, {}],
    ["longer ago, its alarm being late", THIRTY_DAYS + 3 * DAY_MS, {}],
    ["30 days ago, a damaged board", THIRTY_DAYS, { s0: "{", x: "1" }],
    ["30 days ago, a board in a newer format", THIRTY_DAYS, { room: '{"format":2}' }],
  ])("left %s: everything kept is deleted and no alarm is left", async (_, after, rows) =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START, { ...rows, [`t${newId()}`]: keptRecord({ answers: [0], left: START }) }));
      await alarmAt(id, START + after);
      expect([await keptOf(id), await alarmOf(id)]).toEqual([{}, null]);
      const a = await rejoin(id);
      expect([a.board, a.ready, await keptOf(id), await alarmOf(id)]).toEqual([[], READY, {}, null]);
    }));

  it("a deletion that fails leaves the board whole and is tried at the next slot, until it works", async () =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START));
      const before = await keptOf(id);
      await failDeletion(id);
      const due = slotAfter(id, START + THIRTY_DAYS);
      await alarmAt(id, due);
      expect([await keptOf(id), await alarmOf(id)]).toEqual([before, due + DAY_MS]);
      await nextAlarm(id);
      expect([await keptOf(id), await alarmOf(id)]).toEqual([before, due + 2 * DAY_MS]);
      await mendDeletion(id);
      expect(await untilDeleted(id)).toBe(due + 2 * DAY_MS);
      expect(await alarmOf(id)).toBe(null);
    }));

  it.each<[string, (id: string) => Promise<unknown>]>([
    ["is damaged", (id) => keep(id, leftAt(START, { visit: '{"here":false,"at":-1}' }))],
    ["has another shape", (id) => keep(id, leftAt(START, { visit: '{"here":false,"at":1,"by":2}' }))],
    ["is not there, though something else is", async (id) => {
      await keep(id, leftAt(START));
      await runInDurableObject(stubFor(id), (_, s) => void s.storage.kv.delete("visit"));
    }],
    ["can't be reached, the reading failing", async (id) => {
      await keep(id, leftAt(START));
      await runInDurableObject(stubFor(id), (room) => {
        room.keptVisit = () => {
          throw new Error("made to fail");
        };
      });
    }],
  ])("a visit that %s: nothing is ever deleted or written, and the alarm goes on at each slot", async (_, put) =>
    inFuture(async () => {
      const id = newId();
      await put(id);
      const before = await keptOf(id);
      const slot = slotAfter(id, START + 400 * DAY_MS);
      await alarmAt(id, slot);
      expect([await keptOf(id), await alarmOf(id)]).toEqual([before, slot + DAY_MS]);
      await nextAlarm(id);
      expect([await keptOf(id), await alarmOf(id)]).toEqual([before, slot + 2 * DAY_MS]);
    }));

  it("the handler sets one alarm after acting, and throws only when that fails", async () =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START, { visit: encodeVisit(true, START) }));
      const alarms = await controlAlarms(id);
      const seen: unknown[] = [];
      await runInDurableObject(stubFor(id), (room, s) => {
        const real = room.setAlarm;
        room.setAlarm = (at) => {
          seen.push(JSON.parse(s.storage.kv.get<string>("visit")!));
          return real(at);
        };
      });
      const due = slotAfter(id, START);
      alarms.fails = true;
      await expect(alarmAt(id, due)).rejects.toThrow("made to fail");
      expect(seen).toEqual([{ here: false, at: due }]); // recorded first
      alarms.fails = false;
      await alarmAt(id, due + 2000); // the provider's own retry finds it done
      expect(alarms.asked).toEqual([due + THIRTY_DAYS, slotAfter(id, due + THIRTY_DAYS)]);
      // The failures of each action, and of the reading, throw nothing.
      await failDeletion(id);
      await alarmAt(id, due + THIRTY_DAYS);
      await keep(id, { visit: encodeVisit(true, START) });
      await failSaves(id);
      await alarmAt(id, due + THIRTY_DAYS);
      expect(alarms.asked.slice(2)).toEqual([due + THIRTY_DAYS + DAY_MS, due + THIRTY_DAYS + DAY_MS]);
      await runInDurableObject(stubFor(id), (_, s) => {
        for (const [key] of [...s.storage.kv.list()]) s.storage.kv.delete(key);
      });
      await alarmAt(id, due + THIRTY_DAYS); // nothing kept, and its deletion fails: no board, so no next alarm
      expect(alarms.asked).toHaveLength(4);
    }));
});

describe("The 30 days of a saved board (spec 006 FR-12, FR-30)", () => {
  it("everyone leaves: the alarm is at the first slot after the 30 days, and deletes the board then", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      await leave(id, a);
      const { at } = visitOf(await keptOf(id));
      expect(await alarmOf(id)).toBe(slotAfter(id, at + THIRTY_DAYS));
      await abortAllDurableObjects(); // the room leaves memory: nothing of this depends on it
      const deleted = await untilDeleted(id);
      expect(deleted).toBe(slotAfter(id, at + THIRTY_DAYS));
      expect30Days(deleted, at);
    }));

  it("the last participant leaves while drawing the first stroke: that one write has both, and the alarm is the one of its leaving", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1, false);
      const alarms = await controlAlarms(id);
      await leave(id, a);
      const { here, at } = visitOf(await keptOf(id));
      expect(here).toBe(false);
      expect(alarms.asked).toEqual([slotAfter(id, at), slotAfter(id, at + THIRTY_DAYS)]);
      expect(await alarmOf(id)).toBe(slotAfter(id, at + THIRTY_DAYS));
    }));

  it.each(ENDS.slice(0, 2))("a brief visit on day 29 that ends by %s: 30 days more, counted from its end", async (_, __, stop) =>
    inFuture(async (move) => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      await leave(id, a);
      move(29 * DAY_MS);
      const b = await rejoin(id);
      expect(await alarmOf(id)).toBe(slotAfter(id, Date.now()));
      const end = Date.now();
      await stop(id, b);
      const deleted = await untilDeleted(id);
      expect30Days(deleted, end);
      expect((await rejoin(id)).board).toEqual([]);
    }));

  it("a recorded visit whose leave can't be recorded, and is at a later slot: the 30 days count from there", async () =>
    inFuture(async (move) => {
      const id = newId();
      await keep(id, leftAt(START));
      move(29 * DAY_MS);
      const b = await rejoin(id);
      expect(visitOf(await keptOf(id)).here).toBe(true);
      const slot = slotAfter(id, Date.now());
      await failSaves(id);
      await leave(id, b);
      expect(visitOf(await keptOf(id)).here).toBe(true);
      expect(await alarmOf(id)).toBe(slot);
      await nextAlarm(id); // still can't
      await mendSaves(id);
      expect(await nextAlarm(id)).toBe(slot + DAY_MS);
      expect(visitOf(await keptOf(id))).toEqual({ here: false, at: slot + DAY_MS });
      expect(await untilDeleted(id)).toBe(slot + DAY_MS + THIRTY_DAYS);
    }));

  it("a room in use for 40 days is never deleted, and then goes 30 days after everyone left", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      for (let i = 0; i < 40; i++) await nextAlarm(id);
      expect((await rejoin(id)).board).toEqual(finished(0, 1));
      await runInDurableObject(stubFor(id), (room) => expect(room.participants.size).toBe(2));
      const cs = Date.now();
      await abortAllDurableObjects();
      expect30Days(await untilDeleted(id), cs);
    }));

  it("a join before the deletion gets the whole board, which is kept; one after it, an empty board in a new room life", async () =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START));
      const due = slotAfter(id, START + THIRTY_DAYS);
      vi.setSystemTime(due);
      const a = await rejoin(id);
      expect(a.board).toEqual(finished(0, 1));
      await alarmAt(id, due);
      expect(strokesOf(await keptOf(id))).toEqual(["s0"]);
      const b = await rejoin(id);
      expect([b.board, b.life]).toEqual([finished(0, 1), a.life]);
      await leave(id, a, b);
      await alarmAt(id, due + 1000);
      expect(strokesOf(await keptOf(id))).toEqual(["s0"]);
      await untilDeleted(id);
      const c = await rejoin(id);
      expect(c.board).toEqual([]);
      expect(c.life).not.toBe(a.life);
    }));

  it("joins that arrive while the alarm deletes the board: an empty board in a new room life, none of the old one in memory or in storage", async () =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START, { s1: keptStroke(1, 2) }));
      vi.setSystemTime(START + THIRTY_DAYS);
      const [, b, c] = await Promise.all([runInDurableObject(stubFor(id), (room) => room.alarm()), rejoin(id), rejoin(id)]);
      expect([b.board, c.board, c.life, await keptOf(id)]).toEqual([[], [], b.life, {}]);
      expect(b.life).not.toBe(7);
      await draw(id, b, 3);
      expect(strokesOf(await keptOf(id))).toEqual(["s0"]);
      await abortAllDurableObjects();
      expect((await rejoin(id)).board).toEqual(finished(0, 3));
    }));

  // Closer than any two events can be: the second starts before the first has ended.
  it.each([["a join and then the alarm", true], ["the alarm and then a join", false]])("%s, in the room at the same instant: all of the board or none of it", async (_, joinsFirst) =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START, { s1: keptStroke(1, 2) }));
      const before = await keptOf(id);
      const now = START + THIRTY_DAYS;
      vi.setSystemTime(now);
      await runInDurableObject(stubFor(id), async (room) => {
        const joins = () => room.fetch(new Request(`http://example.com/ws/${id}${withV(newTab().query)}`, { headers: { Upgrade: "websocket" } }));
        const both = joinsFirst ? [joins(), room.alarm()] : [room.alarm(), joins()];
        await Promise.all<unknown>(both);
        expect(room.participants.size).toBe(1);
        expect([...room.strokes.keys()]).toEqual(joinsFirst ? [0, 1] : []);
        expect(room.life === 7).toBe(joinsFirst);
      });
      expect(await keptOf(id)).toEqual(joinsFirst ? { ...before, visit: encodeVisit(true, now) } : {});
      expect(await alarmOf(id)).toBe(joinsFirst ? slotAfter(id, now + 1) : null);
    }));

  it("after a deletion a tab that returns is in a new room life with no record; what it sends whole is saved there, and its erased parts again", async () =>
    inFuture(async () => {
      const id = newId();
      const k = newId();
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      await leave(id, a);
      await untilDeleted(id);
      const b = await rejoin(id, asOf(k, 1, 1, a.wake));
      expect([b.replay, b.board, b.ready]).toEqual([[], [], READY]); // no record (spec 004 FR-17)
      expect(b.life).not.toBe(a.life); // so the tab drops its removals (spec 004 FR-18)
      b.send(erase(0)); // one that came all the same would find nothing
      b.send(start(0, 0));
      b.send(pts(...LINE.slice(2)));
      b.send(END);
      b.send(cut([0], [runs(0, 250)])); // spec 005 FR-17: under its new identity
      await vi.waitFor(async () => expect((await keptOf(id)).s0).toContain(runs(0, 250)));
      await abortAllDurableObjects();
      const c = await rejoin(id);
      expect([c.life, c.board]).toEqual([b.life, [lineStroke(0), { type: "end", stroke: 0 }, cut([0], [runs(0, 250)])]]);
      expect(await alarmOf(id)).toBe(slotAfter(id, Date.now()));
    }));

  it("a tab readmitted on day 29 whose visit can't be recorded: deleted after day 30, and on day 31 it finds a new room life with no record (G10)", async () =>
    inFuture(async (move) => {
      const id = newId();
      const k = newId();
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      await leave(id, a);
      const left = visitOf(await keptOf(id)).at;
      const before = await keptOf(id);
      await failSaves(id);
      move(29 * DAY_MS);
      const b = await rejoin(id, asOf(k, 1, 1, a.wake));
      expect([b.board, b.ready]).toEqual([finished(0, 1), { type: "ready", first: 0, saved: [0] }]);
      await leave(id, b);
      expect(await keptOf(id)).toEqual(before);
      await mendSaves(id);
      const deleted = await untilDeleted(id);
      expect30Days(deleted, left);
      vi.setSystemTime(left + 31 * DAY_MS);
      const c = await rejoin(id, asOf(k, 2, 1, b.wake));
      expect([c.replay, c.board, c.ready]).toEqual([[], [], READY]);
      expect(c.life).not.toBe(a.life);
    }));
});

describe("The alarm is set (spec 006 FR-12, FR-30; plan Review 4, D14)", () => {
  it("just before a room's first save, at each try of it and at no later save; a visit and a stroke in progress ask for none", async () =>
    inFuture(async (move) => {
      const id = newId();
      const a = await rejoin(id);
      const did: [string, number][] = [];
      let fails = true;
      await runInDurableObject(stubFor(id), (room) => {
        const { commit, setAlarm } = { commit: room.commit.bind(room), setAlarm: room.setAlarm.bind(room) };
        room.commit = (rows) => {
          did.push(["commit", rows.size]);
          if (fails) throw new Error("made to fail");
          commit(rows);
        };
        room.setAlarm = (at) => {
          did.push(["alarm", at]);
          return setAlarm(at);
        };
      });
      await draw(id, a, 1, false);
      await tickAt(id, Date.now() + 10 * RETRY_AFTER);
      expect([did, await alarmOf(id)]).toEqual([[], null]);
      a.send(END);
      await holds(id, 0);
      const first = slotAfter(id, Date.now());
      expect(did).toEqual([["alarm", first], ["commit", 4]]);
      expect(await alarmOf(id)).toBe(first);
      const later = move(DAY_MS);
      fails = false;
      await tickAt(id, later);
      expect(did.slice(2)).toEqual([["alarm", slotAfter(id, later)], ["commit", 4]]);
      await draw(id, a, 2);
      expect(did.slice(4)).toEqual([["commit", 2]]);
      expect(await alarmOf(id)).toBe(slotAfter(id, later));
    }));

  it("a restart right after the first save and nobody returns: the board still goes after 30 days", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      const restart = Date.now();
      await abortAllDurableObjects();
      const at = await nextAlarm(id);
      expect(visitOf(await keptOf(id))).toEqual({ here: false, at });
      expect30Days(await untilDeleted(id), restart);
    }));

  it("everyone leaves right after the first save and that can't be written: the same", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      await failSaves(id);
      await leave(id, a);
      const left = Date.now();
      expect(visitOf(await keptOf(id)).here).toBe(true);
      await mendSaves(id);
      const at = await nextAlarm(id);
      expect(visitOf(await keptOf(id))).toEqual({ here: false, at });
      expect30Days(await untilDeleted(id), left);
    }));

  it("the first save fails and everyone leaves: no key is kept, and the alarm removes its own trace", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      await failSaves(id);
      await draw(id, a, 1);
      await leave(id, a);
      expect(await keptOf(id)).toEqual({});
      const alarms = await controlAlarms(id);
      await nextAlarm(id);
      expect([await keptOf(id), await alarmOf(id), alarms.asked]).toEqual([{}, null, []]);
    }));

  it("when it fails at a first save that works, the save counts and nobody is told; tick asks again, at most every 50 s", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      const alarms = await controlAlarms(id, true);
      await draw(id, a, 1);
      expect(strokesOf(await keptOf(id))).toEqual(["s0"]);
      expect([alarms.asked.length, await alarmOf(id)]).toEqual([1, null]);
      const t = Date.now() + 10_000;
      await tickAt(id, t); // the timer's next run
      expect(alarms.asked).toEqual([slotAfter(id, t), slotAfter(id, t)]);
      await tickAt(id, t + RETRY_AFTER - 10_000);
      expect(alarms.asked).toHaveLength(2);
      alarms.fails = false;
      await tickAt(id, t + RETRY_AFTER);
      expect(alarms.asked).toHaveLength(3);
      expect(await alarmOf(id)).toBe(slotAfter(id, t));
      await tickAt(id, t + 9 * RETRY_AFTER);
      expect(alarms.asked).toHaveLength(3);
      expect(savings(a)).toEqual([]);
      expect((await join(id)).raw[0].unsaved).toBe(false);
    }));

  it("while nothing is kept only a first save asks for it: no join, tick or last leave does, also when it failed", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      const saves = await controlSaves(id);
      const alarms = await controlAlarms(id, true);
      await draw(id, a, 1);
      const t = Date.now();
      const b = await rejoin(id);
      await tickAt(id, t + 20_000);
      expect([saves.tries.length, alarms.asked.length]).toEqual([1, 1]);
      saves.fails = works;
      await tickAt(id, t + RETRY_AFTER + 1000);
      expect([saves.tries.length, alarms.asked.length]).toEqual([2, 2]);
      await tickAt(id, t + RETRY_AFTER + 11_000); // now something is kept: the timer's next run
      expect([saves.tries.length, alarms.asked.length]).toEqual([2, 3]);
      await leave(id, a, b);

      const other = newId();
      const c = await rejoin(other);
      const tries = await controlSaves(other);
      const asked = (await controlAlarms(other, true)).asked;
      await draw(other, c, 1);
      await leave(other, c);
      expect([tries.tries.length, asked.length, await keptOf(other)]).toEqual([2, 2, {}]); // the last leave's save asks, nothing else
    }));

  it.each([
    ["is recorded: for 30 days after it", false],
    ["can't be recorded either: for the next slot, which records it", true],
  ])("when it fails at a first save that works, the last leave asks for it again, before any tick; that leave %s", async (_, failing) =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      const alarms = await controlAlarms(id, true);
      await draw(id, a, 1);
      alarms.fails = false;
      if (failing) await failSaves(id);
      await leave(id, a);
      const left = Date.now();
      expect(alarms.asked).toHaveLength(2);
      expect(await alarmOf(id)).toBe(slotAfter(id, failing ? left : visitOf(await keptOf(id)).at + THIRTY_DAYS));
      await mendSaves(id);
      expect30Days(await untilDeleted(id), left);
    }));

  it("while saving fails in a room with something kept, tick still asks for it", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      const alarms = await controlAlarms(id, true);
      await draw(id, a, 1);
      await failSaves(id);
      await draw(id, a, 2);
      alarms.fails = false;
      const t = Date.now() + 10_000;
      await tickAt(id, t);
      expect(await alarmOf(id)).toBe(slotAfter(id, t));
      expect(savings(a)).toEqual([true]);
    }));

  it("it fails at a first save that works and the room restarts before tick: the board is kept until a tab is next admitted, whose join sets it (N2)", async () =>
    inFuture(async (move) => {
      const id = newId();
      const a = await rejoin(id);
      await controlAlarms(id, true);
      await draw(id, a, 1);
      await abortAllDurableObjects();
      const before = await keptOf(id);
      move(75 * DAY_MS);
      expect([await alarmOf(id), await keptOf(id)]).toEqual([null, before]);
      const b = await rejoin(id);
      expect([b.life, b.board]).toEqual([a.life, finished(0, 1)]);
      expect(await alarmOf(id)).toBe(slotAfter(id, Date.now()));
    }));

  it("the join that reads the room sets it again after it was lost at a slot; one into a room in use asks for none", async () =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START));
      const alarms = await controlAlarms(id, true);
      await expect(alarmAt(id, START + DAY_MS)).rejects.toThrow("made to fail"); // and so do all the provider's retries
      expect(await alarmOf(id)).toBe(null);
      alarms.fails = false;
      alarms.asked.length = 0;
      vi.setSystemTime(START + 50 * DAY_MS); // kept longer, never deleted sooner
      const a = await rejoin(id);
      expect(a.board).toEqual(finished(0, 1));
      const slot = slotAfter(id, Date.now());
      expect([alarms.asked, await alarmOf(id)]).toEqual([[slot], slot]);
      await rejoin(id);
      await join(id);
      await tickAt(id, Date.now() + 10_000);
      expect(alarms.asked).toEqual([slot]);
    }));

  it("also when that join's visit can't be recorded; if the alarm fails too, the tab is admitted all the same and tick asks again", async () =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START));
      await failSaves(id);
      const alarms = await controlAlarms(id, true);
      const a = await rejoin(id);
      expect([a.board, a.raw[0].unsaved, alarms.asked.length]).toEqual([finished(0, 1), false, 1]);
      alarms.fails = false;
      const t = Date.now() + 10_000;
      await tickAt(id, t);
      expect([alarms.asked.length, await alarmOf(id)]).toEqual([2, slotAfter(id, t)]);
      expect(savings(a)).toEqual([]);
    }));

  it("lost at a slot while the room is in use: tick asks again", async () =>
    inFuture(async () => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      const alarms = await controlAlarms(id, true);
      const slot = (await alarmOf(id))!;
      await expect(alarmAt(id, slot)).rejects.toThrow("made to fail");
      alarms.fails = false;
      await tickAt(id, slot + 10_000);
      expect(await alarmOf(id)).toBe(slot + DAY_MS);
    }));

  it("a room that was only visited never has one, whoever comes and goes", async () =>
    inFuture(async () => {
      const id = newId();
      const alarms = await controlAlarms(id);
      const a = await rejoin(id);
      const b = await join(id);
      await tickAt(id, Date.now() + 9 * RETRY_AFTER);
      await leave(id, a, b);
      await leave(id, await rejoin(id));
      expect([alarms.asked, await alarmOf(id), await keptOf(id)]).toEqual([[], null, {}]);
    }));
});

// Spec 006 (T11): joins that can't be answered.
const UNREADABLE = { type: "unreadable" };
// A join attempt answered with unreadable and nothing else, and then closed.
async function refused(id: string, query = newTab().query, cookie?: string) {
  const c = await connect(id, query, VERSION, cookie);
  await c.closed();
  expect(c.raw).toEqual([UNREADABLE]);
}
// Everything the room remembers that a join could change, its connections as their participants, and whether its timer runs.
const memoryOf = (id: string) =>
  runInDurableObject(stubFor(id), (room) => {
    const r = room as unknown as Record<string, unknown>;
    const names = ["strokes", "nextStroke", "life", "tabs", "recorded", "waiting", "stored", "kept", "failedAt", "visit", "alarmPending", "measure"];
    const memory: Record<string, unknown> = Object.fromEntries(names.map((n) => [n, r[n]]));
    return structuredClone<Record<string, unknown>>({ ...memory, participants: [...room.participants.values()], timer: r.timer !== null });
  });
const NOTHING_LOADED = {
  strokes: new Map(), nextStroke: 0, life: null, tabs: new Map(), recorded: new Set(), waiting: new Set(), stored: new Set(),
  kept: null, failedAt: null, visit: null, alarmPending: false, measure: false, participants: [], timer: false,
};
// Counts the room's readings, and makes them fail while `fails` is true. Lost at a restart.
async function controlReads(id: string, fails = false) {
  const c = { fails, readings: 0 };
  await runInDurableObject(stubFor(id), (room) => {
    const real = room.readAll.bind(room);
    room.readAll = () => {
      c.readings++;
      if (c.fails) throw new Error("made to fail");
      return real();
    };
  });
  return c;
}
const NEW_TAB = "N".repeat(22); // the key of a tab that no room has seen
// Makes every join of the room fail when it sends the board: before anything of it, or after ready. Gives their sockets.
const WHENS = ["before it sends the board", "after ready"];
const failBoard = (id: string, when: string) =>
  runInDurableObject(stubFor(id), (room) => {
    const real = room.sendBoard.bind(room);
    const sockets: WebSocket[] = [];
    room.sendBoard = (ws, ready) => {
      sockets.push(ws);
      if (when === "after ready") real(ws, ready);
      throw new Error("made to fail");
    };
    return sockets;
  });
const mendBoard = (id: string) => runInDurableObject(stubFor(id), (room) => void Reflect.deleteProperty(room, "sendBoard"));
// Runs `f` with no room answering the entry: each call to one fails as `call` does.
async function withoutRooms(call: () => Promise<Response>, f: () => Promise<void>) {
  const vars = env as { ROOMS: unknown };
  const real = env.ROOMS;
  vars.ROOMS = { idFromName: (name: string) => real.idFromName(name), get: () => ({ fetch: call }) };
  try {
    await f();
  } finally {
    vars.ROOMS = real;
  }
}
const CANT_START = () => Promise.reject(new Error("made to fail to start"));
// What a tab received since `from`, pings left out.
const newsOf = (c: Client, from: number) => c.raw.slice(from).filter((m) => m.type !== "ping");

describe("A board that can't be read (spec 006 FR-20, FR-29; plan D11)", () => {
  it("reading fails for one tab and for several joining together, then works: one reading, and everybody gets the whole board", async () => {
    const id = newId();
    await keep(id, { s0: keptStroke(0, 1), s1: keptStroke(1, 2) });
    const before = await keptOf(id);
    const reads = await controlReads(id, true);
    await refused(id);
    await Promise.all([refused(id), refused(id, ""), refused(id)]);
    expect(reads.readings).toBe(4); // a failed one is not remembered
    expect([await keptOf(id), await alarmOf(id), await memoryOf(id)]).toEqual([before, null, NOTHING_LOADED]);
    reads.fails = false;
    const all = await Promise.all([rejoin(id), rejoin(id), rejoin(id)]);
    expect(reads.readings).toBe(5);
    for (const c of all) expect(c.board).toEqual([...finished(0, 1), ...finished(1, 2)]);
  });

  // Each part that can be damaged, but for the visit.
  const damaged: [string, Kept][] = [
    ["a stroke", { s0: '{"l":0,"r":"","s":{}}' }],
    ["a record", { [`t${"k".repeat(22)}`]: "{}" }],
    ["the room", { room: "{" }],
    ["a key of no known kind", { x: "1" }],
    ["a newer format", { room: '{"format":2,"life":7,"version":"dev"}' }],
  ];
  it.each(damaged)("damage in %s: read once however many tabs try, which are no visits; once the 30 days are over and it is deleted, the same room opens empty (Review 5)", async (_, damage) =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START, damage));
      const before = await keptOf(id);
      const reads = await controlReads(id);
      await refused(id);
      await Promise.all([refused(id), refused(id, "")]);
      vi.setSystemTime(START + 29 * DAY_MS);
      await refused(id);
      expect([await keptOf(id), await alarmOf(id)]).toEqual([before, null]);
      const due = slotAfter(id, START + THIRTY_DAYS);
      await failDeletion(id);
      await alarmAt(id, due);
      await refused(id);
      await refused(id);
      expect([reads.readings, await keptOf(id), await alarmOf(id)]).toEqual([1, before, due + DAY_MS]);
      await mendDeletion(id);
      expect(await untilDeleted(id)).toBe(due + DAY_MS);
      const a = await rejoin(id);
      expect([a.board, a.ready, reads.readings]).toEqual([[], READY, 2]);
      expect(a.life).not.toBe(7);
      const n = await draw(id, a, 1);
      expect(strokesOf(await keptOf(id))).toEqual([`s${n}`]);
    }));

  it("damage in the visit: nobody is admitted and nothing is deleted, however long it is", async () =>
    inFuture(async () => {
      const id = newId();
      await keep(id, leftAt(START, { visit: "1" }));
      const before = await keptOf(id);
      const reads = await controlReads(id);
      await refused(id);
      await alarmAt(id, START + 400 * DAY_MS);
      await refused(id);
      expect([await keptOf(id), reads.readings]).toEqual([before, 1]);
    }));
});

describe("A room that can't answer, then can (spec 006 FR-12, FR-20; plan D17; Q34)", () => {
  for (const [board, saved] of [["a saved board", true], ["a new board", false]] as const) {
    for (const [who, inUse] of [["nobody in it", false], ["participants", true]] as const) {
      it.each(["a first join", "a rejoin"])(`${board}, with ${who}, %s: unreadable, nothing changes, and the next attempt is admitted`, async (kind) =>
        inFuture(async (move) => {
          const id = newId();
          const k = newId();
          const a = await rejoin(id, as(k, 0));
          if (saved) await draw(id, a, 1);
          const o = await join(id);
          a.ws.close(1000);
          await inRoom(id, 1);
          if (!inUse) await leave(id, o);
          move(DAY_MS);
          const state = async () => [await keptOf(id), await alarmOf(id), await memoryOf(id)];
          const before = await state();
          const got = o.raw.length;
          const query = (conn: number) => (kind === "a rejoin" ? asOf(k, conn, saved ? 1 : 0, a.wake) : as(NEW_TAB, conn));
          await withoutRooms(CANT_START, async () => {
            await refused(id, query(1));
            await refused(id, query(2));
          });
          expect(await state()).toEqual(before);
          if (inUse) expect([newsOf(o, got), o.isClosed]).toEqual([[], false]);
          const b = await rejoin(id, query(3));
          expect(b.board).toEqual(saved ? finished(0, 1) : []);
          expect(b.raw[0].color).toBe(0);
        }));
    }
  }

  it("whatever the failure, it is logged, without the room's ID; another version still gets outdated, and a malformed join HTTP 400", async () => {
    const id = newId();
    const log = vi.spyOn(console, "error").mockImplementation(() => {});
    try {
      const atOnce = () => {
        throw new Error("made to fail at once");
      };
      await withoutRooms(atOnce, () => refused(id));
      await withoutRooms(CANT_START, async () => {
        await refused(id, "");
        expect(log.mock.calls.map((args) => args.map(String).join(" "))).toEqual([
          expect.stringContaining("made to fail at once"),
          expect.stringContaining("made to fail to start"),
        ]);
        expect(JSON.stringify(log.mock.calls.map((args) => args.map(String)))).not.toContain(id);
        const old = await connect(id, newTab().query, "before");
        await old.closed();
        expect(old.raw).toEqual([OUTDATED]);
        const res = await exports.default.fetch(`http://example.com/ws/${id}?tab=x&v=${VERSION}`, { headers: { Upgrade: "websocket" } });
        expect(res.status).toBe(400);
        await res.body?.cancel();
      });
      expect(log).toHaveBeenCalledTimes(2);
    } finally {
      log.mockRestore();
    }
  });
});

describe("A join that fails partway (spec 006 FR-12, FR-20; plan D18; Q35)", () => {
  const KINDS = ["a first join", "a keyless join", "a rejoin into the same reading", "a rejoin from an earlier reading"];
  // A tab's attempt number `conn`: k drew one stroke, in the reading `wake`, and says that it has seen `seen` answers.
  const queryOf = (kind: string, k: string, conn: number, wake: number, seen: number) =>
    kind === "a first join" ? as(NEW_TAB, conn) : kind === "a keyless join" ? "" : asOf(k, conn, seen, kind === "a rejoin into the same reading" ? wake : EARLIER);
  const CASES = KINDS.flatMap((kind) => WHENS.map((when) => [kind, when]));

  it.each(CASES)("%s failing %s, in a room in use: the others, the tab's record and what is kept stay as they were, also later", async (kind, when) =>
    inFuture(async () => {
      const id = newId();
      const k = newId();
      const ok = newTab();
      const o = await rejoin(id, ok.query);
      const w = await join(id);
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      a.ws.close(1000);
      await inRoom(id, 2);
      await draw(id, o, 2, false);
      await w.until(() => w.raw.at(-1)!.type === "start");
      const state = async () => [await keptOf(id), await alarmOf(id), await memoryOf(id)];
      const before = await state();
      const from = [o.raw.length, w.raw.length];
      const alarms = await controlAlarms(id);
      const saves = await controlSaves(id, works);
      const sockets = await failBoard(id, when);
      for (const conn of [1, 2]) await refused(id, queryOf(kind, k, conn, a.wake, 4));
      expect(await runInDurableObject(stubFor(id), () => sockets.map((ws) => ws.readyState >= WebSocket.CLOSING))).toEqual([true, true]);
      await sleep(50); // their close events
      expect(await state()).toEqual(before);

      // Nothing of it is left for the timer or for another tab's save.
      await tickAt(id, Date.now() + 9 * RETRY_AFTER);
      expect([saves.tries, alarms.asked]).toEqual([[], []]);
      o.send(END);
      await w.until(() => w.raw.at(-1)!.type === "end");
      expect(saves.keys()).toEqual([["s1", ok.key]]);
      expect([newsOf(o, from[0]), newsOf(w, from[1])]).toEqual([[], [{ type: "end", stroke: 1 }]]);
      expect(await keptOf(id)).toEqual({ ...(before[0] as Kept), s1: keptStroke(1, 2), [ok.key]: keptRecord({ answers: [1] }) });

      await mendBoard(id);
      const b = await connect(id, queryOf(kind, k, 3, a.wake, 1));
      await b.until(() => b.raw.some((m) => m.type === "end" && m.stroke === 1));
      expect(b.raw[0].color).toBe(2);
      expect(b.received.filter((m) => m.type === "start" || m.type === "end")).toEqual([...finished(0, 1), ...finished(1, 2)]);
      await inRoom(id, 3);
    }));

  for (const [board, saved] of [["a saved board", true], ["a new board", false]] as const) {
    it.each(CASES.filter(([kind]) => kind !== "a keyless join"))(`%s failing %s, with nobody in the room and ${board}: no visit, nothing written and nothing left in memory; the next one reads again`, async (kind, when) =>
      inFuture(async (move) => {
        const id = newId();
        const k = newId();
        const a = await rejoin(id, as(k, 0));
        if (saved) await draw(id, a, 1);
        await leave(id, a);
        const before = [await keptOf(id), await alarmOf(id)];
        move(MINUTE);
        const reads = await controlReads(id);
        const saves = await controlSaves(id, works);
        const alarms = await controlAlarms(id);
        await failBoard(id, when);
        for (const conn of [1, 2]) {
          await refused(id, queryOf(kind, k, conn, a.wake, 4));
          expect(await memoryOf(id)).toEqual(NOTHING_LOADED);
        }
        await sleep(50);
        expect(await memoryOf(id)).toEqual(NOTHING_LOADED);
        expect([await keptOf(id), await alarmOf(id), saves.tries, alarms.asked]).toEqual([...before, [], []]);
        expect(reads.readings).toBe(2);

        await mendBoard(id);
        const b = await rejoin(id, queryOf(kind, k, 3, a.wake, saved ? 1 : 0));
        expect([b.board, b.raw[0].unsaved, reads.readings]).toEqual([saved ? finished(0, 1) : [], false, 3]);
        expect(b.wake).not.toBe(a.wake);
        if (saved) expect(b.life).toBe(a.life);
        if (saved && kind !== "a first join") expect(b.ready).toEqual({ type: "ready", first: 0, saved: [0] });
      }));
  }

  it.each(WHENS)("failing %s is no visit: the board still goes 30 days after everyone left, and the room that kept trying opens empty", async (when) =>
    inFuture(async (move) => {
      const id = newId();
      const a = await rejoin(id);
      await draw(id, a, 1);
      await leave(id, a);
      const left = visitOf(await keptOf(id)).at;
      move(29 * DAY_MS);
      await failBoard(id, when);
      await refused(id);
      await refused(id);
      const deleted = await untilDeleted(id);
      expect(deleted).toBe(slotAfter(id, left + THIRTY_DAYS));
      await mendBoard(id);
      const b = await rejoin(id);
      expect([b.board, b.ready]).toEqual([[], READY]);
      expect(b.life).not.toBe(a.life);
    }));

  it("the tabs of a restart get their 10 minutes from the join that is admitted, not from one that failed", async () =>
    inFuture(async (move) => {
      const id = newId();
      const k = newTab();
      await draw(id, await rejoin(id, k.query), 1);
      await abortAllDurableObjects();
      const before = await keptOf(id);
      await failBoard(id, WHENS[1]);
      await refused(id);
      expect(await keptOf(id)).toEqual(before);
      const t = move(MINUTE);
      await mendBoard(id);
      await rejoin(id);
      expect(logOf(await keptOf(id), k.key)).toMatchObject({ left: since(t), restart: true });
    }));

  it("a record over the limits is not dropped by a join that fails, but by the next timer run", async () =>
    inFuture(async (move) => {
      const id = newId();
      const k = newId();
      const tabs = goneTabs(100);
      await keep(id, { s0: keptStroke(0, 1), ...goneRows(tabs), [`t${k}`]: keptRecord({ answers: [0] }) });
      await rejoin(id); // k was in the room at a restart: for 10 minutes it is outside the 100
      move(11 * MINUTE);
      const before = [await keptOf(id), await memoryOf(id)];
      await failBoard(id, WHENS[1]);
      await refused(id);
      expect([await keptOf(id), await memoryOf(id)]).toEqual(before);
      await tickAt(id, Date.now());
      expect(recordsIn(await keptOf(id))).toEqual([...tabs.slice(1), k].sort());
    }));

  // The other steps of a join. The failure comes once, so that the undo can use the same map.
  const STEPS: [string, boolean, (room: Room) => void][] = [
    ["while it fills the room with what was read", false, (room) => failOnce(room.strokes, "set", 2)],
    ["once it has filled it", false, (room) => failOnce(room.stored, "add", 2)],
    ["once the tab is registered", true, (room) => failOnce(room.participants, "set", 1)],
    ["once the tab has its entry", true, (room) => failOnce(room.tabs, "set", 1)],
  ];
  // The n-th call works and then throws.
  function failOnce(on: object, method: string, n: number) {
    const o = on as Record<string, (...args: unknown[]) => unknown>;
    const real = o[method];
    o[method] = (...args) => {
      const result = real.apply(on, args);
      if (--n > 0) return result;
      Reflect.deleteProperty(o, method);
      throw new Error("made to fail");
    };
  }
  it.each(STEPS.flatMap(([step, also, fail]) => (also ? [false, true] : [false]).map((inUse) => [step, inUse ? "in a room in use" : "with nobody in the room", fail, inUse] as const)))(
    "failing %s, %s: nothing of it is left",
    async (_, __, fail, inUse) => {
      const id = newId();
      await keep(id, leftAt(Date.now(), { s1: keptStroke(1, 2) }));
      const o = inUse ? await rejoin(id) : null;
      const state = async () => [await keptOf(id), await alarmOf(id), await memoryOf(id)];
      const before = await state();
      await runInDurableObject(stubFor(id), (room) => fail(room));
      await refused(id);
      expect(await state()).toEqual(o === null ? [before[0], before[1], NOTHING_LOADED] : before);
      expect((await rejoin(id)).board).toEqual([...finished(0, 1), ...finished(1, 2)]);
    },
  );

  it("what was waiting to be saved for the others still is, and the room still says that saving fails", async () => {
    const id = newId();
    const k = newTab();
    const o = await rejoin(id, k.query);
    await draw(id, o, 1);
    const saves = await controlSaves(id);
    await draw(id, o, 2);
    const before = [await keptOf(id), await memoryOf(id)];
    await failBoard(id, WHENS[1]);
    await refused(id);
    expect([await keptOf(id), await memoryOf(id)]).toEqual(before);
    saves.fails = works;
    await draw(id, o, 3);
    expect(saves.keys().at(-1)).toEqual(["s1", "s2", k.key, "visit"]);
    await vi.waitFor(() => expect(savings(o)).toEqual([true, false]));
  });
});

describe("A join that fails after removing its tab's earlier connection (spec 006 FR-20, FR-22; plan D18; Q35)", () => {
  it.each(WHENS.flatMap((when) => [[when, "with others in the room"], [when, "alone in it"]]))("failing %s, %s: the stroke stays ended and saved, and the tab has left", async (when, who) =>
    inFuture(async (move) => {
      const id = newId();
      const k = newId();
      const alone = who === "alone in it";
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      const o = alone ? null : await join(id);
      await draw(id, a, 2, false);
      await o?.until(() => o.raw.at(-1)!.type === "start");
      const first = await keptOf(id);
      const from = o?.raw.length ?? 0;
      await failBoard(id, when);
      const t = move(MINUTE);
      await refused(id, asOf(k, 1, 2, a.wake));
      await a.closed();
      const upTo = Date.now();

      const rows = await keptOf(id);
      const log = { first: 0, answers: [0, 1], cut: { stroke: 1, count: 1 }, left: since(t), restart: false };
      expect([strokesOf(rows), logOf(rows, `t${k}`)]).toEqual([["s0", "s1"], log]);
      const memory = await memoryOf(id);
      if (o === null) {
        expect(visitOf(rows)).toEqual({ here: false, at: since(t) });
        expect(await alarmOf(id)).toBe(slotAfter(id, visitOf(rows).at + THIRTY_DAYS));
        expect(memory).toEqual(NOTHING_LOADED);
      } else {
        expect(rows.visit).toBe(first.visit);
        expect(memory).toMatchObject({ waiting: new Set(), timer: true, participants: [{ color: 1 }] });
        await o.until(() => o.raw.length >= from + 2);
        await tickAt(id, Date.now() + 9 * RETRY_AFTER);
        expect(newsOf(o, from)).toEqual([{ type: "end", stroke: 1 }, { type: "hide", color: 0 }]);
        expect(await keptOf(id)).toEqual(rows);
      }

      // Trying again changes nothing more: it left once, then.
      move(MINUTE);
      await refused(id, asOf(k, 2, 2, a.wake));
      expect(await keptOf(id)).toEqual(rows);
      expect(logOf(rows, `t${k}`).left).toBeLessThanOrEqual(upTo);

      await mendBoard(id);
      const b = await rejoin(id, asOf(k, 3, 2, a.wake));
      expect(b.board).toEqual([...finished(0, 1), ...finished(1, 2)]);
      expect(b.ready).toEqual({ ...READY, stroke: 1, count: 1, ...(alone ? { first: 0, saved: [0, 1] } : {}) });
      expect(logOf(await keptOf(id), `t${k}`)).toEqual({ ...log, left: null });
    }));

  it("with nothing kept yet, alone: the stroke it ended is the room's first save, and what is kept says that everyone left", async () =>
    inFuture(async () => {
      const id = newId();
      const k = newId();
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1, false);
      await failBoard(id, WHENS[0]);
      await refused(id, as(k, 1));
      const rows = await keptOf(id);
      expect([strokesOf(rows), visitOf(rows).here, logOf(rows, `t${k}`).left]).toEqual([["s0"], false, visitOf(rows).at]);
      expect([await alarmOf(id), await memoryOf(id)]).toEqual([slotAfter(id, visitOf(rows).at + THIRTY_DAYS), NOTHING_LOADED]);
    }));

  it.each([["with others in the room", false], ["alone in it", true]])("a tab that only watched, %s: no entry is left and no record written", async (_, alone) =>
    inFuture(async (move) => {
      const id = newId();
      await keep(id, leftAt(START));
      const k = newId();
      const a = await rejoin(id, as(k, 0));
      if (!alone) await join(id);
      const before = await keptOf(id);
      await failBoard(id, WHENS[1]);
      const t = move(MINUTE);
      await refused(id, asOf(k, 1, 0, a.wake));
      await a.closed();
      expect(await tabsOf(id)).toEqual([]);
      expect(await keptOf(id)).toEqual(alone ? { ...before, visit: expect.any(String) } : before);
      expect(visitOf(await keptOf(id))).toEqual(alone ? { here: false, at: since(t) } : visitOf(before));
    }));

  it("a tab that only watched and is admitted over its own earlier connection draws as any other: its answers are replayed after a loss", async () => {
    const id = newId();
    const k = newId();
    await join(id);
    await rejoin(id, as(k, 0));
    const a = await rejoin(id, as(k, 1));
    const n = await draw(id, a, 1);
    const b = await rejoin(id, asOf(k, 2, 0, a.wake));
    expect(b.replay).toEqual([{ type: "accepted", stroke: n }]);
  });

  it("a tab that still has another connection has not left", async () => {
    const id = newId();
    const k = newId();
    const late = await rejoin(id, as(k, 5));
    await draw(id, late, 1);
    const early = await rejoin(id, as(k, 1, 1));
    const before = [await keptOf(id), (await memoryOf(id)).tabs];
    await failBoard(id, WHENS[1]);
    await refused(id, as(k, 3, 1)); // removes connection 1, not 5
    await early.closed();
    expect([await keptOf(id), (await memoryOf(id)).tabs]).toEqual(before);
    expect(late.isClosed).toBe(false);
  });

  it("its leaving counts toward the 100: the one that left longest ago is dropped, in storage too", async () => {
    const id = newId();
    const tabs = goneTabs(100);
    await keep(id, { s0: keptStroke(0, 1), ...goneRows(tabs) });
    await join(id);
    const k = newId();
    const a = await rejoin(id, as(k, 0));
    await draw(id, a, 1);
    await failBoard(id, WHENS[1]);
    await refused(id, as(k, 1, 1));
    expect(recordsIn(await keptOf(id))).toEqual([...tabs.slice(1), k].sort());
    expect((await tabsOf(id)).sort()).toEqual([...tabs.slice(1), k].sort());
  });

  it("while saving fails, with others in the room: its leaving waits for the next save, which writes it with its own time", async () =>
    inFuture(async (move) => {
      const id = newId();
      const k = newId();
      const o = await join(id);
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      const before = await keptOf(id);
      const saves = await controlSaves(id, givenStroke);
      await draw(id, a, 2, false);
      await failBoard(id, WHENS[1]);
      const t = move(MINUTE);
      await refused(id, asOf(k, 1, 2, a.wake));
      const upTo = Date.now();
      expect(await keptOf(id)).toEqual(before);
      saves.fails = works;
      move(MINUTE);
      await tickAt(id, Date.now());
      const { left, answers } = logOf(await keptOf(id), `t${k}`);
      expect([left, answers]).toEqual([since(t), [0, 1]]);
      expect(left).toBeLessThanOrEqual(upTo);
      await vi.waitFor(() => expect(savings(o)).toEqual([true, false]));
    }));

  it("while saving fails, alone: a last try, then the leaving alone is recorded; what was not saved is lost, and the next admission shows no notice", async () =>
    inFuture(async (move) => {
      const id = newId();
      const k = newId();
      const a = await rejoin(id, as(k, 0));
      await draw(id, a, 1);
      const before = await keptOf(id);
      const saves = await controlSaves(id, givenStroke);
      await draw(id, a, 2, false);
      await failBoard(id, WHENS[1]);
      const t = move(MINUTE);
      await refused(id, asOf(k, 1, 2, a.wake));
      expect(saves.keys()).toEqual([["s1", "t" + k], ["s1", "t" + k, "visit"], ["visit"]]);
      const rows = await keptOf(id);
      expect(rows).toEqual({ ...before, visit: rows.visit });
      expect(visitOf(rows)).toEqual({ here: false, at: since(t) });
      expect(await memoryOf(id)).toEqual(NOTHING_LOADED);
      await mendBoard(id);
      const b = await rejoin(id, asOf(k, 2, 2, a.wake));
      expect([b.board, b.raw[0].unsaved]).toEqual([finished(0, 1), false]);
    }));
});

// Spec 006 (T12): measurement rooms. The secret here is made up, in vitest.config.ts.
const SECRET = env.MEASURE_SECRET!;
const WITH_SECRET = `measure=${SECRET}`;
// Runs `f` with this secret on the server, or with none.
async function withServerSecret(secret: string | undefined, f: () => Promise<void>) {
  const vars = env as { MEASURE_SECRET?: string };
  const real = vars.MEASURE_SECRET;
  if (secret === undefined) delete vars.MEASURE_SECRET;
  else vars.MEASURE_SECRET = secret;
  try {
    await f();
  } finally {
    vars.MEASURE_SECRET = real;
  }
}
// Everything the room asks of its storage from now on. Lost at a restart.
async function watchStorage(id: string) {
  const reads = await controlReads(id);
  const saves = await controlSaves(id, works);
  const alarms = await controlAlarms(id);
  return () => ({ readings: reads.readings, writes: saves.tries.length, alarms: alarms.asked.length });
}
const nothingIn = async (id: string) => expect([await keptOf(id), await alarmOf(id)]).toEqual([{}, null]);

describe("Measurement rooms (spec 006 FR-18; plan D12)", () => {
  it("started with the secret: everyone in it is told, and nothing of its board, its records, its visits or an alarm is ever written", async () =>
    inFuture(async (move) => {
      const id = newId();
      const used = await watchStorage(id);
      const k = newId();
      const a = await rejoin(id, as(k, 0), VERSION, WITH_SECRET);
      const o = await rejoin(id); // as someone who opens its link: no cookie
      const w = await join(id);
      for (const c of [a, o, w]) expect(c.raw[0]).toMatchObject({ measure: true, unsaved: false });

      for (const x of [1, 2, 3]) await draw(id, a, x);
      o.send(cut([1], [""]));
      await drawLine(o, [w], 3);
      a.send(cut([3], ["0:g"]));
      await o.until(() => o.raw.at(-1)!.type === "erase");
      await draw(id, a, 5, false);
      a.ws.close(1000); // mid-stroke
      await inRoom(id, 2);
      const again = await rejoin(id, asOf(k, 1, 4, a.wake), VERSION, WITH_SECRET);
      expect([again.life, again.wake, again.raw[0].measure]).toEqual([a.life, a.wake, true]);
      expect(again.ready).toEqual({ type: "ready", stroke: 4, count: 1 });
      await tickAt(id, move(MINUTE));
      await runInDurableObject(stubFor(id), (room) => room.alarm()); // one that an earlier build left
      await draw(id, o, 6);
      // What waits to be written does not pile up either (P10).
      expect((await memoryOf(id)).waiting).toEqual(new Set());
      await draw(id, o, 7, false);
      await leave(id, again, w, o); // the last one while drawing
      expect(await memoryOf(id)).toEqual(NOTHING_LOADED);
      expect(used()).toEqual({ readings: 1, writes: 0, alarms: 0 });
      await nothingIn(id);
      for (const c of [a, o, w, again]) expect(savings(c)).toEqual([]);
    }));

  it.each(ENDS)("its room life ends with %s, as before spec 006: a new one, an empty board, nothing replayed or said to be saved, identities from 0", async (_, v, stop) => {
    const id = newId();
    const k = newId();
    const a = await rejoin(id, as(k, 0), VERSION, WITH_SECRET);
    await drawLine(a, [], 0);
    a.send(cut([0], ["0:g"]));
    const same = await rejoin(id, asOf(k, 1, 0, a.wake), VERSION, WITH_SECRET);
    expect([same.life, same.replay]).toEqual([a.life, [{ type: "accepted", stroke: 0 }]]);
    expect(same.board).toEqual([lineStroke(0), { type: "end", stroke: 0 }, cut([0], ["0:g"])]);
    await stop(id, same);
    await nothingIn(id);

    await atVersion(v, async () => {
      const b = await rejoin(id, asOf(k, 2, 0, a.wake), v, WITH_SECRET);
      expect([b.board, b.replay, b.ready, b.raw[0].measure, b.raw[0].unsaved]).toEqual([[], [], READY, true, false]);
      expect(b.life).not.toBe(a.life);
      expect(b.wake).not.toBe(a.wake);
      // Spec 005 FR-17: what the tab sends whole is a new stroke there, and its parts are erased again.
      await drawLine(b, [], 0);
      b.send(cut([0], ["0:g"]));
      const c = await rejoin(id, newTab().query, v);
      expect(c.board).toEqual([lineStroke(0), { type: "end", stroke: 0 }, cut([0], ["0:g"])]);
      await leave(id, b, c);
      await nothingIn(id);
    });
  });

  // An ordinary room: the join is told nothing of measuring, and what it draws is saved, with an alarm.
  const ordinary = async (id: string, cookie?: string) => {
    const a = await rejoin(id, newTab().query, VERSION, cookie);
    expect(a.raw[0]).not.toHaveProperty("measure");
    const stroke = await draw(id, a, 9);
    expect(Object.keys(await keptOf(id))).toEqual(expect.arrayContaining(["room", "visit", `s${stroke}`]));
    expect(await alarmOf(id)).not.toBeNull();
    await leave(id, a);
    const b = await rejoin(id);
    expect(b.board.slice(-2)).toEqual(finished(stroke, 9));
    expect(b.life).toBe(a.life);
    await leave(id, b);
  };

  it("once it has ended, the same link starts an ordinary room", async () => {
    const id = newId();
    const a = await rejoin(id, newTab().query, VERSION, WITH_SECRET);
    await draw(id, a, 1);
    await leave(id, a);
    await ordinary(id);
  });

  it("the secret is found among other cookies", async () => {
    const a = await rejoin(newId(), newTab().query, VERSION, `a=1; ${WITH_SECRET}; b=${SECRET}x`);
    expect(a.raw[0].measure).toBe(true);
  });

  it.each<[string, string | undefined]>([
    ["no cookie", undefined],
    ["an empty value", "measure="],
    ["a cookie with no value", "measure"],
    ["a wrong value as long as the secret", `measure=${SECRET.slice(0, -1)}X`],
    ["the secret cut short", `measure=${SECRET.slice(0, -1)}`],
    ["the secret and more", `measure=${SECRET}X`],
    ["the secret in another cookie", `measured=${SECRET}; xmeasure=${SECRET}`],
    ["the secret alone", SECRET],
  ])("%s starts an ordinary room, saved as any other", async (_, cookie) => ordinary(newId(), cookie));

  it.each<[string, string | undefined, (string | undefined)[]]>([
    ["no secret", undefined, [undefined, "measure=", "measure", "measure=undefined", "measure=null", WITH_SECRET]],
    ["an empty secret", "", [undefined, "measure=", "measure", WITH_SECRET]],
  ])("with %s on the server no join starts one", async (_, secret, cookies) =>
    withServerSecret(secret, async () => {
      for (const cookie of cookies) await ordinary(newId(), cookie);
    }));

  it("a room with something kept never becomes one, a board whose every stroke was erased included", async () => {
    const id = newId();
    await keep(id, { s0: keptStroke(0, 1) });
    const a = await rejoin(id, newTab().query, VERSION, WITH_SECRET);
    expect([a.board, a.life]).toEqual([finished(0, 1), 7]);
    await leave(id, a);
    await ordinary(id, WITH_SECRET);

    const empty = newId();
    await keep(empty, {});
    await ordinary(empty, WITH_SECRET);
  });

  it("nor does one that can't be read: nobody is admitted, and what is kept stays", async () => {
    const id = newId();
    await keep(id, { s0: "{" });
    const before = await keptOf(id);
    await refused(id, newTab().query, WITH_SECRET);
    expect(await keptOf(id)).toEqual(before);
  });

  it("nor does a room in use in which nothing is kept yet", async () => {
    const id = newId();
    const o = await rejoin(id);
    const a = await rejoin(id, newTab().query, VERSION, WITH_SECRET);
    expect(a.raw[0]).not.toHaveProperty("measure");
    await draw(id, o, 1);
    expect(Object.keys(await keptOf(id))).toEqual(expect.arrayContaining(["room", "s0", "visit"]));
  });

  // D18 (T11): a join that fails partway.
  for (const kind of ["a first join", "a rejoin"]) {
    it.each(WHENS)(`${kind} that would start one and fails %s leaves nothing: the next one starts the room its own cookie says`, async (when) => {
      const id = newId();
      const k = newId();
      const a = await rejoin(id, as(k, 0), VERSION, WITH_SECRET);
      await draw(id, a, 1);
      await leave(id, a);
      const used = await watchStorage(id);
      await failBoard(id, when);
      const query = (conn: number) => (kind === "a rejoin" ? asOf(k, conn, 1, a.wake) : as(NEW_TAB, conn));
      const log = vi.spyOn(console, "error").mockImplementation(() => {});
      try {
        for (const conn of [1, 2]) {
          await refused(id, query(conn), WITH_SECRET);
          expect(await memoryOf(id)).toEqual(NOTHING_LOADED);
        }
        expect(log).toHaveBeenCalledTimes(2);
        expect(log.mock.calls.flat().map((x) => (x instanceof Error ? `${x.stack}` : String(x))).join()).not.toContain(SECRET);
      } finally {
        log.mockRestore();
      }
      await mendBoard(id);
      expect(used()).toEqual({ readings: 2, writes: 0, alarms: 0 });
      await nothingIn(id);
      const b = await rejoin(id, query(3), VERSION, WITH_SECRET);
      expect([b.board, b.ready, b.raw[0].measure]).toEqual([[], READY, true]);
      await leave(id, b);
      await ordinary(id);
    });
  }

  it.each(WHENS)("a join that fails %s in one in use changes nothing for the others, and it stays one", async (when) => {
    const id = newId();
    const k = newId();
    const used = await watchStorage(id);
    const o = await rejoin(id, newTab().query, VERSION, WITH_SECRET);
    const a = await rejoin(id, as(k, 0), VERSION, WITH_SECRET);
    await draw(id, a, 1);
    a.ws.close(1000);
    await inRoom(id, 1);
    const before = await memoryOf(id);
    const from = o.raw.length;
    await failBoard(id, when);
    for (const q of [asOf(k, 1, 1, a.wake), as(NEW_TAB, 0)]) for (const cookie of [WITH_SECRET, undefined]) await refused(id, q, cookie);
    expect([await memoryOf(id), newsOf(o, from)]).toEqual([before, []]);
    await mendBoard(id);

    // Over the tab's own earlier connection: its stroke stays ended, it has left, and nothing of that is written.
    const b = await rejoin(id, asOf(k, 2, 1, a.wake), VERSION, WITH_SECRET);
    await draw(id, b, 2, false);
    await failBoard(id, when);
    await refused(id, asOf(k, 3, 2, a.wake), WITH_SECRET);
    await vi.waitFor(() => expect(newsOf(o, from).slice(-2)).toEqual([{ type: "end", stroke: 1 }, { type: "hide", color: 1 }]));
    await mendBoard(id);
    const c = await rejoin(id, asOf(k, 4, 2, a.wake), VERSION, WITH_SECRET);
    expect([c.board, c.raw[0].measure]).toEqual([[...finished(0, 1), ...finished(1, 2)], true]);
    await tickAt(id, Date.now() + RETRY_AFTER);
    await leave(id, o, c);
    expect(used()).toEqual({ readings: 1, writes: 0, alarms: 0 });
    await nothingIn(id);
  });
});
