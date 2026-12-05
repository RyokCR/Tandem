import { env, exports } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { describe, expect, it, vi } from "vitest";
import type { Message } from "../src/protocol";

const newId = () => crypto.randomUUID().replaceAll("-", "").slice(0, 22);
const stubFor = (id: string) => env.ROOMS.get(env.ROOMS.idFromName(id));
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

type Client = Awaited<ReturnType<typeof connect>>;

// A test-side WebSocket that records every message it receives.
async function connect(roomId: string) {
  const res = await exports.default.fetch(`http://example.com/ws/${roomId}`, {
    headers: { Upgrade: "websocket" },
  });
  expect(res.status).toBe(101);
  const ws = res.webSocket!;
  ws.accept();
  const received: Message[] = [];
  let wake = () => {};
  let isClosed = false;
  ws.addEventListener("message", (e) => {
    received.push(JSON.parse(e.data as string));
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
async function join(roomId: string): Promise<Client & { color: number }> {
  const c = await connect(roomId);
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
  it("the alarm pings participants, removes stale ones with a hide, and stops when the room is empty", async () => {
    const id = newId();
    const stub = stubFor(id);
    const a = await join(id);
    const b = await join(id);
    expect(await runInDurableObject(stub, (_, s) => s.storage.getAlarm())).not.toBeNull();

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

    expect(await runDurableObjectAlarm(stub)).toBe(true);
    const got = (await b.count(3)).slice(1);
    expect(got).toHaveLength(2);
    expect(got).toContainEqual({ type: "ping" });
    expect(got).toContainEqual({ type: "hide", color: a.color });
    await a.closed();
    expect(a.received).toHaveLength(1);
    expect(await runInDurableObject(stub, (_, s) => s.storage.getAlarm())).not.toBeNull();

    // The last participant goes stale: removed, and no further alarm.
    await runInDurableObject(stub, (room) => {
      for (const p of room.participants.values()) p.lastSeenMs = Date.now() - 16_000;
    });
    expect(await runDurableObjectAlarm(stub)).toBe(true);
    await b.closed();
    expect(await runInDurableObject(stub, (_, s) => s.storage.getAlarm())).toBeNull();
  });
});
