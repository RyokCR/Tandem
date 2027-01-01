import { env, exports } from "cloudflare:workers";
import { abortAllDurableObjects, runInDurableObject } from "cloudflare:test";
import { describe, expect, it, vi } from "vitest";
import { encodeRuns, PING_INTERVAL_MS } from "../src/logic";
import type { Message } from "../src/protocol";
import { decodeKept } from "../src/saved";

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
// version (spec 005, checked in "Versions") left out, so spec 001-004 assertions stay as they were.
async function connect(roomId: string, query = "", v = VERSION) {
  const res = await exports.default.fetch(`http://example.com/ws/${roomId}${withV(query, v)}`, {
    headers: { Upgrade: "websocket" },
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
      const { version: _, ...rest } = m;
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

  it("after everyone leaves, a rejoin gets only welcome: no strokes", async () => {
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
    await sleep(100);
    expect(d.received).toEqual([{ type: "welcome", color: 0 }]);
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
  it("after everyone leaves, identities start at 0 again", async () => {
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
    expect(await d.count(2)).toEqual([
      { type: "welcome", color: 0 },
      { type: "accepted", stroke: 0 },
    ]);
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

  it("a lone tab's readmission keeps the board and the room life; after everyone leaves a new life starts, identities from 0, nothing replayed", async () => {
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
    const a2 = await join(id, as(k, 2, 0)); // seen 0: an old log would replay accepted(0)
    a2.send(start(2, 2));
    const got = await a2.count(3);
    expect(got).toEqual([{ type: "welcome", color: 0, life: got[0].life }, READY, { type: "accepted", stroke: 0 }]);
    expect(Number.isSafeInteger(got[0].life)).toBe(true);
    expect(got[0].life).not.toBe(life);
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

    // 101 departed tabs' logs, newer than a's: a new tab's join drops only the oldest one with no live connection.
    const departed = Array.from({ length: 101 }, () => newId());
    await runInDurableObject(stub, (room) => {
      for (const t of departed) room.tabs.set(t, { first: 0, answers: [], cut: null, left: null, restart: false });
    });
    const kb = newId();
    await join(id, as(kb, 0));
    expect(await runInDurableObject(stub, (room) => [...room.tabs.keys()])).toEqual([k, ...departed.slice(1), kb]);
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
    expect(a.raw[0]).toEqual({ type: "welcome", color: 0, version: VERSION });
    expect(b.raw[0]).toEqual({ type: "welcome", color: 1, life: welcomeOf(b).life, version: VERSION });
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
    expect((await b.count(seen + 4)).slice(seen)).toEqual([
      { type: "start", stroke: 1, color: 0, width: 4, points: [0, 0] },
      { type: "points", stroke: 1, points: LINE.slice(2) },
      { type: "end", stroke: 1 },
      cut([0], [runs(0, 10)]),
    ]);
    expect(Object.keys(await keptOf(id))).toEqual(Object.keys(before));
    expect((await keptOf(id)).s0).toBe(before.s0);

    await mendSaves(id);
    b.send(start(5, 5));
    b.send(END);
    await holds(id, 0, 1, 2);
    const rows = await keptOf(id);
    expect(strokesOf(rows)).toEqual(["s0", "s1", "s2"]);
    expect(JSON.parse(rows.s0).r).toBe(runs(0, 10));
    expect(recordOf(rows, k.key).answers).toEqual([0, 1]);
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
