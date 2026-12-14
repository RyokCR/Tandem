import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import {
  allowUpdate,
  isStale,
  isValidRoomId,
  logAnswer,
  MAX_ANSWERS,
  MAX_DEPARTED_TABS,
  parseJoin,
  replayFrom,
  type TabLog,
  MAX_ERASE_STROKES,
  MAX_STROKE_ID,
  MAX_STROKE_POINTS,
  MAX_STROKES,
  parseClientMessage,
  pickColor,
  STROKE_WIDTHS,
  strokeDecision,
} from "../src/logic";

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

describe("stroke limits (spec 002 Definitions, FR-22, FR-26)", () => {
  it("match the spec's numbers", () => {
    expect(MAX_STROKE_POINTS).toBe(500);
    expect(MAX_STROKES).toBe(500);
    expect(STROKE_WIDTHS).toEqual([2, 4, 8]);
  });
});

describe("parseClientMessage, stroke messages (spec 002 FR-25)", () => {
  it.each([
    ['{"type":"start","color":3,"width":4,"points":[10,20]}', { type: "start", color: 3, width: 4, points: [10, 20] }],
    ['{"type":"start","color":0,"width":2,"points":[0,0]}', { type: "start", color: 0, width: 2, points: [0, 0] }],
    ['{"type":"start","color":9,"width":8,"points":[100000,100000]}', { type: "start", color: 9, width: 8, points: [100000, 100000] }],
    ['{"type":"start","color":1,"width":4.0,"points":[0.5,1234.5]}', { type: "start", color: 1, width: 4, points: [0.5, 1234.5] }],
    ['{"points":[1,2],"width":2,"color":5,"type":"start"}', { type: "start", color: 5, width: 2, points: [1, 2] }],
    ['{"type":"points","points":[1,2]}', { type: "points", points: [1, 2] }],
    ['{"type":"points","points":[0,0,100000,100000,0.1,99999.9]}', { type: "points", points: [0, 0, 100000, 100000, 0.1, 99999.9] }],
    ['{"type":"end"}', { type: "end" }],
  ])("accepts %s", (raw, expected) => expect(parseClientMessage(raw)).toEqual(expected));

  it.each([0, 1, 2, 3, 4, 5, 6, 7, 8, 9])("accepts color %i", (c) =>
    expect(parseClientMessage(`{"type":"start","color":${c},"width":4,"points":[1,2]}`)).not.toBeNull(),
  );

  it.each([2, 4, 8])("accepts width %i", (w) =>
    expect(parseClientMessage(`{"type":"start","color":0,"width":${w},"points":[1,2]}`)).not.toBeNull(),
  );

  it("accepts a points message of exactly 1024 bytes", () => {
    const raw = '{"type":"points","points":[1,2]}'.padEnd(1024, " ");
    expect(parseClientMessage(raw)).toEqual({ type: "points", points: [1, 2] });
  });

  const start = (fields: string) => `{"type":"start",${fields}}`;
  it.each([
    ["bad JSON", '{"type":"start","color":0,"width":4,"points":[1,2]'],
    ["points message over 1024 bytes", '{"type":"points","points":[1,2]}'.padEnd(1025, " ")],
    ["start, extra key", start('"color":0,"width":4,"points":[1,2],"stroke":0')],
    ["start, extra key x", start('"color":0,"width":4,"points":[1,2],"x":1')],
    ["start, missing color", start('"width":4,"points":[1,2]')],
    ["start, missing width", start('"color":0,"points":[1,2]')],
    ["start, missing points", start('"color":0,"width":4')],
    ["start, color 10", start('"color":10,"width":4,"points":[1,2]')],
    ["start, color -1", start('"color":-1,"width":4,"points":[1,2]')],
    ["start, color 1.5", start('"color":1.5,"width":4,"points":[1,2]')],
    ['start, color "1"', start('"color":"1","width":4,"points":[1,2]')],
    ["start, color null", start('"color":null,"width":4,"points":[1,2]')],
    ["start, width 3", start('"color":0,"width":3,"points":[1,2]')],
    ["start, width 0", start('"color":0,"width":0,"points":[1,2]')],
    ["start, width 4.5", start('"color":0,"width":4.5,"points":[1,2]')],
    ['start, width "4"', start('"color":0,"width":"4","points":[1,2]')],
    ["start, 0 points", start('"color":0,"width":4,"points":[]')],
    ["start, 2 points", start('"color":0,"width":4,"points":[1,2,3,4]')],
    ["start, half a point", start('"color":0,"width":4,"points":[1]')],
    ["start, points not an array", start('"color":0,"width":4,"points":{"0":1,"1":2}')],
    ['start, coordinate "1"', start('"color":0,"width":4,"points":["1",2]')],
    ["start, coordinate null", start('"color":0,"width":4,"points":[1,null]')],
    ["start, x below 0", start('"color":0,"width":4,"points":[-0.0001,2]')],
    ["start, y above 100000", start('"color":0,"width":4,"points":[1,100000.0001]')],
    ["start, x not finite (1e999)", start('"color":0,"width":4,"points":[1e999,2]')],
    ["points, empty", '{"type":"points","points":[]}'],
    ["points, odd length", '{"type":"points","points":[1,2,3]}'],
    ["points, missing points", '{"type":"points"}'],
    ["points, extra key stroke", '{"type":"points","points":[1,2],"stroke":0}'],
    ["points, not an array", '{"type":"points","points":1}'],
    ["points, nested pairs", '{"type":"points","points":[[1,2]]}'],
    ['points, coordinate "1"', '{"type":"points","points":[1,"2"]}'],
    ["points, coordinate below 0", '{"type":"points","points":[1,2,-0.0001,4]}'],
    ["points, coordinate above 100000", '{"type":"points","points":[1,2,3,100000.0001]}'],
    ["points, coordinate not finite (-1e999)", '{"type":"points","points":[1,-1e999]}'],
    ["end, extra key stroke", '{"type":"end","stroke":0}'],
    ["end, extra key points", '{"type":"end","points":[]}'],
    ["server-only type accepted", '{"type":"accepted","stroke":0}'],
    ["server-only type refused", '{"type":"refused"}'],
  ])("rejects %s", (_, raw) => expect(parseClientMessage(raw)).toBeNull());
});

describe("parseClientMessage, erase messages (spec 003 FR-20, FR-29)", () => {
  it("limits match the spec's numbers", () => {
    expect(MAX_ERASE_STROKES).toBe(10);
    expect(MAX_STROKE_ID).toBe(9007199254740991);
  });

  it.each([
    ['{"type":"erase","strokes":[3]}', { type: "erase", strokes: [3] }],
    ['{"type":"erase","strokes":[0,1,2,3,4,5,6,7,8,9]}', { type: "erase", strokes: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9] }],
    ['{"type":"erase","strokes":[0]}', { type: "erase", strokes: [0] }],
    ['{"type":"erase","strokes":[9007199254740991]}', { type: "erase", strokes: [9007199254740991] }],
    ['{"type":"erase","strokes":[1.0]}', { type: "erase", strokes: [1] }],
    ['{"strokes":[7,2],"type":"erase"}', { type: "erase", strokes: [7, 2] }],
  ])("accepts %s", (raw, expected) => expect(parseClientMessage(raw)).toEqual(expected));

  it("accepts an erase of exactly 1024 bytes", () => {
    const raw = '{"type":"erase","strokes":[1]}'.padEnd(1024, " ");
    expect(parseClientMessage(raw)).toEqual({ type: "erase", strokes: [1] });
  });

  const erase = (ids: string) => `{"type":"erase","strokes":${ids}}`;
  it.each([
    ["0 identities", erase("[]")],
    ["11 identities", erase("[0,1,2,3,4,5,6,7,8,9,10]")],
    ["a duplicate", erase("[4,5,4]")],
    ["-1", erase("[-1]")],
    ["1.5", erase("[1.5]")],
    ['"1"', erase('["1"]')],
    ["9007199254740992", erase("[9007199254740992]")],
    ["null identity", erase("[null]")],
    ["strokes null", erase("null")],
    ["not finite (1e999)", erase("[1e999]")],
    ["nested array", erase("[[1]]")],
    ["extra key stroke", '{"type":"erase","strokes":[1],"stroke":1}'],
    ["extra key points", '{"type":"erase","strokes":[1],"points":[1,2]}'],
    ["missing strokes", '{"type":"erase"}'],
    ["strokes not an array (number)", erase("1")],
    ["strokes not an array (object)", erase('{"0":1}')],
    ["1025 bytes", erase("[1]").padEnd(1025, " ")],
    ["strokes on another type", '{"type":"end","strokes":[1]}'],
  ])("rejects %s", (_, raw) => expect(parseClientMessage(raw)).toBeNull());
});

describe("strokeDecision (spec 002 FR-25, FR-26)", () => {
  const startMsg = { type: "start" as const, color: 0, width: 4, points: [1, 2] };
  const pts = (n: number) => ({ type: "points", points: Array<number>(2 * n).fill(1) }) as const;
  const end = { type: "end" } as const;

  it("accepts a start when not drawing and below 500 strokes", () => {
    expect(strokeDecision({ drawingPoints: null, strokes: 0 }, startMsg)).toBe("accept");
    expect(strokeDecision({ drawingPoints: null, strokes: 499 }, startMsg)).toBe("accept");
  });

  it("discards a start while drawing", () => {
    expect(strokeDecision({ drawingPoints: 1, strokes: 0 }, startMsg)).toBe("discard");
  });

  it("discards points and end while not drawing", () => {
    expect(strokeDecision({ drawingPoints: null, strokes: 3 }, pts(1))).toBe("discard");
    expect(strokeDecision({ drawingPoints: null, strokes: 3 }, end)).toBe("discard");
  });

  it("accepts points and end while drawing", () => {
    expect(strokeDecision({ drawingPoints: 1, strokes: 1 }, pts(10))).toBe("accept");
    expect(strokeDecision({ drawingPoints: 1, strokes: 1 }, end)).toBe("accept");
    expect(strokeDecision({ drawingPoints: 500, strokes: 1 }, end)).toBe("accept");
  });

  it("accepts points up to 500 in the stroke, discards past it", () => {
    expect(strokeDecision({ drawingPoints: 499, strokes: 1 }, pts(1))).toBe("accept");
    expect(strokeDecision({ drawingPoints: 490, strokes: 1 }, pts(10))).toBe("accept");
    expect(strokeDecision({ drawingPoints: 500, strokes: 1 }, pts(1))).toBe("discard");
    expect(strokeDecision({ drawingPoints: 491, strokes: 1 }, pts(10))).toBe("discard");
  });

  it("refuses a start at 500 strokes", () => {
    expect(strokeDecision({ drawingPoints: null, strokes: 500 }, startMsg)).toBe("refuse");
  });

  it("checks discard before refuse", () => {
    expect(strokeDecision({ drawingPoints: 3, strokes: 500 }, startMsg)).toBe("discard");
  });

  it("points and end are never refused at 500 strokes", () => {
    expect(strokeDecision({ drawingPoints: 3, strokes: 500 }, pts(1))).toBe("accept");
    expect(strokeDecision({ drawingPoints: 3, strokes: 500 }, end)).toBe("accept");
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

describe("parseJoin (spec 004 FR-22, P10; plan D1)", () => {
  const key = "ABCDEFGHIJKLMNOPQRSTUV";
  const q = (tab: string, conn: string, seen: string) => `?tab=${tab}&conn=${conn}&seen=${seen}`;

  it("a join with no query is keyless", () => expect(parseJoin("")).toEqual({ tab: null }));

  it.each([
    [q(key, "0", "0"), { tab: key, conn: 0, seen: 0 }],
    [q(key, "9007199254740991", "9007199254740991"), { tab: key, conn: 9007199254740991, seen: 9007199254740991 }],
    [q(key, "12", "3"), { tab: key, conn: 12, seen: 3 }],
    [`?seen=3&conn=12&tab=${key}`, { tab: key, conn: 12, seen: 3 }],
  ])("accepts %s", (search, expected) => expect(parseJoin(search)).toEqual(expected));

  it.each(fixture.valid)("accepts the valid room ID %j as a key", (id) =>
    expect(parseJoin(q(id, "0", "0"))).toEqual({ tab: id, conn: 0, seen: 0 }),
  );

  it.each([
    ["missing tab", "?conn=0&seen=0"],
    ["missing conn", `?tab=${key}&seen=0`],
    ["missing seen", `?tab=${key}&conn=0`],
    ["extra key", `${q(key, "0", "0")}&x=1`],
    ["repeated tab", `${q(key, "0", "0")}&tab=${key}`],
    ["repeated conn", `${q(key, "0", "0")}&conn=0`],
    ["repeated seen", `${q(key, "0", "0")}&seen=0`],
    ["21-character key", q(key.slice(1), "0", "0")],
    ["23-character key", q(key + "W", "0", "0")],
    ["bad key character", q(key.slice(1) + ".", "0", "0")],
    ["percent-encoded key character", q(key.slice(3) + "%41", "0", "0")],
    ["conn -1", q(key, "-1", "0")],
    ["seen -1", q(key, "0", "-1")],
    ["conn 01", q(key, "01", "0")],
    ["seen 01", q(key, "0", "01")],
    ["conn 1.0", q(key, "1.0", "0")],
    ["seen 1.0", q(key, "0", "1.0")],
    ["conn 1e3", q(key, "1e3", "0")],
    ["seen 1e3", q(key, "0", "1e3")],
    ["conn +1", q(key, "+1", "0")],
    ["conn 9007199254740992", q(key, "9007199254740992", "0")],
    ["seen 9007199254740992", q(key, "0", "9007199254740992")],
    ["empty tab", q("", "0", "0")],
    ["empty conn", q(key, "", "0")],
    ["empty seen", q(key, "0", "")],
    ["key without =", `?tab&conn=0&seen=0`],
    ["value with a second =", q(key, "0=0", "0")],
    ["empty pair", `${q(key, "0", "0")}&`],
    ["no ?", "&" + q(key, "0", "0").slice(1)],
    ["only ?", "?"],
  ])("rejects %s", (_, search) => expect(parseJoin(search)).toBeNull());
});

describe("answer log (spec 004 FR-13, FR-23; plan D4)", () => {
  const log = (first: number, answers: (number | null)[]): TabLog => ({ first, answers, cut: null });

  it("caps match the plan", () => {
    expect(MAX_ANSWERS).toBe(1000);
    expect(MAX_DEPARTED_TABS).toBe(100);
  });

  it("logAnswer appends identities and refusals without changing its input", () => {
    const a = log(2, [7]);
    const b = logAnswer(logAnswer(a, null), 9);
    expect(b).toEqual(log(2, [7, null, 9]));
    expect(a).toEqual(log(2, [7]));
  });

  it("logAnswer keeps the cut", () => {
    const cut = { stroke: 4, count: 12 };
    expect(logAnswer({ first: 0, answers: [], cut }, 1).cut).toEqual(cut);
  });

  it("logAnswer keeps the last 1000 answers and advances first past the dropped ones", () => {
    let l = log(5, []);
    for (let i = 0; i < 1000; i++) l = logAnswer(l, i);
    expect(l.first).toBe(5);
    expect(l.answers).toHaveLength(1000);
    l = logAnswer(l, 1000);
    expect(l.first).toBe(6);
    expect(l.answers).toHaveLength(1000);
    expect(l.answers[0]).toBe(1);
    expect(l.answers[999]).toBe(1000);
    l = logAnswer(l, null);
    expect(l.first).toBe(7);
    expect(l.answers[0]).toBe(2);
    expect(l.answers[999]).toBeNull();
  });

  it("replayFrom gives the answers numbered seen and up", () => {
    const l = log(2, [10, null, 12, 13]); // starts 2, 3, 4, 5
    expect(replayFrom(l, 2)).toEqual([10, null, 12, 13]);
    expect(replayFrom(l, 3)).toEqual([null, 12, 13]);
    expect(replayFrom(l, 5)).toEqual([13]);
  });

  it("replayFrom below first gives everything the log still holds", () => {
    expect(replayFrom(log(2, [10, null, 12, 13]), 0)).toEqual([10, null, 12, 13]);
  });

  it("replayFrom at or beyond the end gives nothing", () => {
    expect(replayFrom(log(2, [10, null, 12, 13]), 6)).toEqual([]);
    expect(replayFrom(log(2, [10, null, 12, 13]), 1000)).toEqual([]);
    expect(replayFrom(log(0, []), 0)).toEqual([]);
  });
});
