import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { allowUpdate, isStale, isValidRoomId, parseClientMessage, pickColor } from "../src/logic";

const fixture: { valid: string[]; invalid: string[] } = JSON.parse(
  readFileSync("protocol/room-ids.json", "utf8"),
);

describe("isValidRoomId (protocol/room-ids.json)", () => {
  it.each(fixture.valid)("valid: %j", (id) => expect(isValidRoomId(id)).toBe(true));
  it.each(fixture.invalid)("invalid: %j", (id) => expect(isValidRoomId(id)).toBe(false));
});

describe("parseClientMessage (FR-16)", () => {
  it.each([
    ['{"type":"cursor","x":10,"y":20}', { type: "cursor", x: 10, y: 20 }],
    ['{"type":"cursor","x":0,"y":0}', { type: "cursor", x: 0, y: 0 }],
    ['{"type":"cursor","x":100000,"y":100000}', { type: "cursor", x: 100000, y: 100000 }],
    ['{"type":"cursor","x":0.5,"y":99999.999}', { type: "cursor", x: 0.5, y: 99999.999 }],
    ['{"y":2,"type":"cursor","x":1}', { type: "cursor", x: 1, y: 2 }],
    ['{"type":"hide"}', { type: "hide" }],
    ['{"type":"pong"}', { type: "pong" }],
  ])("accepts %s", (raw, expected) => expect(parseClientMessage(raw)).toEqual(expected));

  it("accepts exactly 1024 UTF-8 bytes", () => {
    const raw = '{"type":"hide"}'.padEnd(1024, " ");
    expect(parseClientMessage(raw)).toEqual({ type: "hide" });
  });

  it("accepts 1024 UTF-8 bytes in 1023 chars", () => {
    const raw = '{"type":"é","type":"hide"}'.padEnd(1023, " ");
    expect(parseClientMessage(raw)).toEqual({ type: "hide" });
  });

  it.each([
    ["1025 bytes", '{"type":"hide"}'.padEnd(1025, " ")],
    // "é" is 1 UTF-16 unit but 2 UTF-8 bytes; the duplicate "type" key (last one wins
    // in JSON.parse) keeps it inside an otherwise valid message.
    ["1025 UTF-8 bytes in 1024 chars", '{"type":"é","type":"hide"}'.padEnd(1024, " ")],
    ["not JSON", "{type:hide}"],
    ["empty", ""],
    ["JSON null", "null"],
    ["JSON number", "42"],
    ["JSON string", '"hide"'],
    ["JSON array", '["hide"]'],
    ["unknown type", '{"type":"leave"}'],
    ["server-only type welcome", '{"type":"welcome"}'],
    ["server-only type ping", '{"type":"ping"}'],
    ["missing type", '{"x":1,"y":2}'],
    ["type not a string", '{"type":1}'],
    ["extra key on hide", '{"type":"hide","x":1}'],
    ["extra key on pong", '{"type":"pong","color":1}'],
    ["extra key on cursor", '{"type":"cursor","x":1,"y":2,"color":3}'],
    ["null-valued extra key", '{"type":"hide","color":null}'],
    ["__proto__ key", '{"type":"hide","__proto__":{}}'],
    ["missing x", '{"type":"cursor","y":2}'],
    ["missing y", '{"type":"cursor","x":1}'],
    ["x null", '{"type":"cursor","x":null,"y":2}'],
    ["x string", '{"type":"cursor","x":"1","y":2}'],
    ["x not finite (1e999)", '{"type":"cursor","x":1e999,"y":2}'],
    ["y not finite (-1e999)", '{"type":"cursor","x":1,"y":-1e999}'],
    ["x below 0", '{"type":"cursor","x":-0.0001,"y":2}'],
    ["y below 0", '{"type":"cursor","x":1,"y":-0.0001}'],
    ["x above 100000", '{"type":"cursor","x":100000.0001,"y":2}'],
    ["y above 100000", '{"type":"cursor","x":1,"y":100000.0001}'],
  ])("rejects %s", (_, raw) => expect(parseClientMessage(raw)).toBeNull());

  it("rejects binary", () => {
    expect(parseClientMessage(new TextEncoder().encode('{"type":"hide"}').buffer as ArrayBuffer)).toBeNull();
  });
});

describe("pickColor (FR-4, FR-10)", () => {
  it("gives 0..9 in order, then null (room full)", () => {
    const used: number[] = [];
    for (let i = 0; i < 10; i++) {
      const c = pickColor(used);
      expect(c).toBe(i);
      used.push(c!);
    }
    expect(pickColor(used)).toBeNull();
  });

  it("reuses the lowest free color", () => {
    expect(pickColor([0, 1, 3, 2, 5])).toBe(4);
    expect(pickColor([1, 2, 3, 4, 5, 6, 7, 8, 9])).toBe(0);
  });
});

describe("allowUpdate (FR-17)", () => {
  const fill = (n: number, nowMs: number) => {
    let w: number[] = [];
    for (let i = 0; i < n; i++) w = allowUpdate(w, nowMs)!;
    return w;
  };

  it("allows the 30th update and adds its timestamp", () => {
    const w = allowUpdate(fill(29, 0), 500);
    expect(w).toHaveLength(30);
    expect(w![29]).toBe(500);
  });

  it("refuses the 31st within 1 s", () => {
    expect(allowUpdate(fill(30, 0), 999)).toBeNull();
    expect(allowUpdate(fill(30, 0), 1000)).toBeNull();
  });

  it("allows again once the window slides past the oldest", () => {
    const w = allowUpdate(fill(30, 0), 1001);
    expect(w).toEqual([1001]);
  });

  it("slides one at a time", () => {
    let w: number[] = [];
    for (let i = 0; i < 30; i++) w = allowUpdate(w, i * 10)!; // 0, 10, ..., 290
    expect(allowUpdate(w, 1000)).toBeNull(); // nothing older than 0: 30 remain
    const next = allowUpdate(w, 1001)!; // 0 dropped, 29 kept, 1001 added
    expect(next).toHaveLength(30);
    expect(next[0]).toBe(10);
    expect(allowUpdate(next, 1010)).toBeNull(); // 10 is not older than 10
    expect(allowUpdate(next, 1011)).toHaveLength(30); // 10 dropped
  });

  it("does not change the window it is given", () => {
    const w = fill(30, 0);
    allowUpdate(w, 5000);
    expect(w).toHaveLength(30);
  });
});

describe("isStale (FR-15, FR-25)", () => {
  it("is false up to 15 s, true after", () => {
    expect(isStale(1000, 1000)).toBe(false);
    expect(isStale(1000, 16000)).toBe(false);
    expect(isStale(1000, 16001)).toBe(true);
  });
});
