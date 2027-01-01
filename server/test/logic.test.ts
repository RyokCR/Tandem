import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import {
  addLength,
  allowUpdate,
  encodeRuns,
  MAX_LINE_LENGTH,
  MAX_MARKS,
  parseParts,
  partsFit,
  unionRuns,
  isStale,
  isValidRoomId,
  logAnswer,
  MAX_ANSWERS,
  MAX_DEPARTED_TABS,
  padAnswers,
  parseJoin,
  replayFrom,
  savedAnswers,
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

describe("parseClientMessage, erase messages (spec 003 FR-20, FR-29; spec 005 FR-22)", () => {
  it("limits match the spec's numbers", () => {
    expect(MAX_ERASE_STROKES).toBe(10);
    expect(MAX_STROKE_ID).toBe(9007199254740991);
  });

  // Spec 005 FR-22 changes spec 003's cases: `parts` is now required (same length as `strokes`),
  // and an identity may repeat (the former "a duplicate" rejection is now accepted, below).
  it.each([
    ['{"type":"erase","strokes":[3],"parts":[""]}', { type: "erase", strokes: [3], parts: [""] }],
    [
      '{"type":"erase","strokes":[0,1,2,3,4,5,6,7,8,9],"parts":["","","","","","","","","",""]}',
      { type: "erase", strokes: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], parts: ["", "", "", "", "", "", "", "", "", ""] },
    ],
    ['{"type":"erase","strokes":[0],"parts":[""]}', { type: "erase", strokes: [0], parts: [""] }],
    ['{"type":"erase","strokes":[9007199254740991],"parts":[""]}', { type: "erase", strokes: [9007199254740991], parts: [""] }],
    ['{"type":"erase","strokes":[1.0],"parts":[""]}', { type: "erase", strokes: [1], parts: [""] }],
    ['{"parts":["",""],"strokes":[7,2],"type":"erase"}', { type: "erase", strokes: [7, 2], parts: ["", ""] }],
  ])("accepts %s", (raw, expected) => expect(parseClientMessage(raw)).toEqual(expected));

  it("accepts an erase of exactly 1024 bytes", () => {
    const raw = '{"type":"erase","strokes":[1],"parts":[""]}'.padEnd(1024, " ");
    expect(parseClientMessage(raw)).toEqual({ type: "erase", strokes: [1], parts: [""] });
  });

  // Spec 005 FR-22: removals of parts, several of one stroke, 1 to 10 in all.
  it.each([
    ["a repeated identity (was rejected as a duplicate, FR-22)", [4, 5, 4], ["", "", ""]],
    ["one part", [3], ["0:g"]],
    ["two parts of one stroke", [3, 3], ["0:g", "998:w"]],
    ["a whole and a part of one stroke", [3, 3], ["5:B", ""]],
    ["ten removals of one stroke", Array(10).fill(9), Array(10).fill("999:g")],
    ["the longest entry", [0], [`0:${"_".repeat(167)}`]],
    ["well-formed entries that fit no stroke (ignored by the room, FR-12)", [1, 2, 3], ["0:A", "999:_", "998:Ag"]],
  ])("accepts %s", (_, strokes, parts) =>
    expect(parseClientMessage(JSON.stringify({ type: "erase", strokes, parts }))).toEqual({ type: "erase", strokes, parts }),
  );

  it.each(cases.parts.wellFormed.map((c) => [c.entry] as const))("accepts the shared well-formed entry %j", (entry) =>
    expect(parseClientMessage(JSON.stringify({ type: "erase", strokes: [1], parts: [entry] }))).toEqual({ type: "erase", strokes: [1], parts: [entry] }),
  );

  it.each(cases.parts.malformed.map((entry) => [entry] as const))("rejects the shared malformed entry %j", (entry) =>
    expect(parseClientMessage(JSON.stringify({ type: "erase", strokes: [1, 2], parts: ["", entry] }))).toBeNull(),
  );

  it("rejects five longest removals plus one byte past 1024, accepts them at 1024 or under", () => {
    const longest = `0:${"_".repeat(167)}`;
    const raw = JSON.stringify({ type: "erase", strokes: [0, 1, 2, 3, 4], parts: Array(5).fill(longest) });
    expect(new TextEncoder().encode(raw).length).toBeLessThanOrEqual(1024);
    expect(parseClientMessage(raw)).not.toBeNull();
    const six = JSON.stringify({ type: "erase", strokes: [0, 1, 2, 3, 4, 5], parts: Array(6).fill(longest) });
    expect(new TextEncoder().encode(six).length).toBeGreaterThan(1024);
    expect(parseClientMessage(six)).toBeNull();
  });

  const erase = (ids: string, parts?: string) =>
    `{"type":"erase","strokes":${ids},"parts":${parts ?? JSON.stringify(Array.isArray(JSON.parse(ids)) ? JSON.parse(ids).map(() => "") : [""])}}`;
  it.each([
    ["0 identities", erase("[]", "[]")],
    ["11 identities", erase("[0,1,2,3,4,5,6,7,8,9,10]")],
    ["-1", erase("[-1]")],
    ["1.5", erase("[1.5]")],
    ['"1"', erase('["1"]')],
    ["9007199254740992", erase("[9007199254740992]")],
    ["null identity", erase("[null]")],
    ["strokes null", erase("null")],
    ["not finite (1e999)", erase("[1e999]")],
    ["nested array", erase("[[1]]")],
    ["extra key stroke", '{"type":"erase","strokes":[1],"parts":[""],"stroke":1}'],
    ["extra key points", '{"type":"erase","strokes":[1],"parts":[""],"points":[1,2]}'],
    ["missing strokes", '{"type":"erase","parts":[""]}'],
    ["missing strokes and parts", '{"type":"erase"}'],
    ["strokes not an array (number)", erase("1")],
    ["strokes not an array (object)", erase('{"0":1}')],
    ["1025 bytes", erase("[1]").padEnd(1025, " ")],
    ["strokes on another type", '{"type":"end","strokes":[1]}'],
    ["parts on another type", '{"type":"end","parts":[""]}'],
    // Spec 005 FR-22: a spec 003 erase (no parts) is now malformed.
    ["missing parts (spec 003's erase, FR-22)", '{"type":"erase","strokes":[1]}'],
    ["parts null", erase("[1]", "null")],
    ["parts not an array", erase("[1]", '""')],
    ["parts shorter than strokes", erase("[1,2]", '[""]')],
    ["parts longer than strokes", erase("[1]", '["",""]')],
    ["parts empty, strokes not", erase("[1]", "[]")],
    ["a part not a string (number)", erase("[1]", "[0]")],
    ["a part not a string (null)", erase("[1]", "[null]")],
    ["a part not a string (array)", erase("[1]", '[["0:g"]]')],
    ["one bad entry among good ones", erase("[1,2,3]", '["0:g","","01:g"]')],
    ["11 parts of one stroke", erase(JSON.stringify(Array(11).fill(1)), JSON.stringify(Array(11).fill("0:g")))],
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

describe("strokeDecision with the line length (spec 005 FR-31, D3)", () => {
  const pts = (...points: number[]) => ({ type: "points", points }) as const;
  const drawing = (drawingLength: number, x: number, y: number, drawingPoints = 1) => ({
    drawingPoints,
    drawingLength,
    drawingLast: [x, y] as [number, number],
    strokes: 1,
  });

  it("accepts points that bring the line to exactly 10,000 px, discards past it", () => {
    expect(strokeDecision(drawing(0, 0, 0), pts(6000, 8000))).toBe("accept");
    expect(strokeDecision(drawing(0, 0, 0), pts(3000, 4000, 6000, 8000))).toBe("accept");
    expect(strokeDecision(drawing(0, 0, 0), pts(10000.1, 0))).toBe("discard");
    expect(strokeDecision(drawing(0, 0, 0), pts(6000, 8000.1))).toBe("discard");
  });

  it("adds from the stroke's running length and its last point", () => {
    expect(strokeDecision(drawing(5, 3, 4, 2), pts(6000, 8000))).toBe("accept"); // 5 + 9995
    expect(strokeDecision(drawing(5.1, 3, 4, 2), pts(6000, 8000))).toBe("discard");
    expect(strokeDecision(drawing(10_000, 7, 7, 2), pts(7, 7))).toBe("accept"); // a repeated point adds 0
    expect(strokeDecision(drawing(10_000, 7, 7, 2), pts(7, 7.1))).toBe("discard");
    expect(strokeDecision(drawing(9_999.9, 0, 0, 2), pts(0.1, 0))).toBe("accept");
  });

  it("each shared lineLength case sent as start + points in any split: accepted iff ≤ 10,000 (the tab's own sum)", () => {
    for (const { points: p, length } of cases.lineLength) {
      if (p.length < 4) continue;
      for (let cut = 4; cut <= p.length; cut += 2) {
        // The first points message carries points 2..cut/2, then the rest are sent and checked.
        const first = addLength(0, p[0], p[1], p.slice(2, cut));
        const firstOk = strokeDecision(drawing(0, p[0], p[1]), pts(...p.slice(2, cut)));
        if (cut === p.length) {
          expect(firstOk, `whole at ${cut}`).toBe(length <= MAX_LINE_LENGTH ? "accept" : "discard");
        } else if (first <= MAX_LINE_LENGTH) {
          const d = strokeDecision(drawing(first, p[cut - 2], p[cut - 1], cut / 2), pts(...p.slice(cut)));
          expect(d, `split at ${cut}`).toBe(length <= MAX_LINE_LENGTH ? "accept" : "discard");
        }
      }
    }
  });

  it("the 500-point rule and the end are unchanged: an end is never discarded for length", () => {
    expect(strokeDecision(drawing(10_000, 0, 0, 500), pts(0, 0))).toBe("discard");
    expect(strokeDecision(drawing(10_000, 0, 0, 2), { type: "end" })).toBe("accept");
    expect(strokeDecision({ ...drawing(0, 0, 0), drawingPoints: null }, pts(1, 1))).toBe("discard");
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

describe("parseJoin (spec 004 FR-22, P10; plan D1; spec 005 FR-32, plan D7)", () => {
  const key = "ABCDEFGHIJKLMNOPQRSTUV";
  // Spec 005: every join states its version as v (spec 004's cases below gain it).
  const q = (tab: string, conn: string, seen: string, v = "dev") => `?tab=${tab}&conn=${conn}&seen=${seen}&v=${v}`;

  it("a keyless join is exactly ?v=<version>", () => {
    expect(parseJoin("?v=dev")).toEqual({ tab: null, v: "dev" });
    expect(parseJoin("?v=123456789-1")).toEqual({ tab: null, v: "123456789-1" });
  });

  it.each([
    [q(key, "0", "0"), { tab: key, conn: 0, seen: 0, wake: 0, v: "dev" }],
    [q(key, "9007199254740991", "9007199254740991"), { tab: key, conn: 9007199254740991, seen: 9007199254740991, wake: 0, v: "dev" }],
    [q(key, "12", "3"), { tab: key, conn: 12, seen: 3, wake: 0, v: "dev" }],
    [`?seen=3&v=x&conn=12&tab=${key}`, { tab: key, conn: 12, seen: 3, wake: 0, v: "x" }],
    [`?v=x&seen=3&conn=12&tab=${key}`, { tab: key, conn: 12, seen: 3, wake: 0, v: "x" }],
  ])("accepts %s", (search, expected) => expect(parseJoin(search)).toEqual(expected));

  const v64 = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_";
  it("accepts a v of 1 to 64 characters of A-Z a-z 0-9 - _", () => {
    expect(v64).toHaveLength(64);
    for (const v of ["a", "-", "_", "0", v64]) {
      expect(parseJoin(`?v=${v}`), v).toEqual({ tab: null, v });
      expect(parseJoin(q(key, "1", "2", v)), v).toEqual({ tab: key, conn: 1, seen: 2, wake: 0, v });
    }
  });

  it.each(fixture.valid)("accepts the valid room ID %j as a key", (id) =>
    expect(parseJoin(q(id, "0", "0"))).toEqual({ tab: id, conn: 0, seen: 0, wake: 0, v: "dev" }),
  );

  // Spec 005 FR-32: a join without v (spec 001-003's empty query and spec 004's keyed query,
  // both accepted before) is now refused.
  it.each([
    ["no query (spec 001-003's keyless join)", ""],
    ["spec 004's keyed query without v", `?tab=${key}&conn=0&seen=0`],
    ["v empty (keyless)", "?v="],
    ["v empty (keyed)", q(key, "0", "0", "")],
    ["v of 65 characters (keyless)", `?v=${v64}a`],
    ["v of 65 characters (keyed)", q(key, "0", "0", `${v64}a`)],
    ["v with a bad character (.)", "?v=1.0"],
    ["v with a bad character (keyed, +)", q(key, "0", "0", "a+b")],
    ["v percent-encoded", "?v=%41"],
    ["v repeated (keyless)", "?v=dev&v=dev"],
    ["v repeated (keyed)", `${q(key, "0", "0")}&v=dev`],
    ["v without =", "?v"],
    ["v with a second =", "?v=a=b"],
    ["keyless v and an extra key", "?v=dev&x=1"],
    ["v with tab only", `?tab=${key}&v=dev`],
    ["v with tab and conn only", `?tab=${key}&conn=0&v=dev`],
    ["v with conn and seen only", "?conn=0&seen=0&v=dev"],
  ])("rejects %s", (_, search) => expect(parseJoin(search)).toBeNull());

  it.each([
    ["missing tab", "?conn=0&seen=0&v=dev"],
    ["missing conn", `?tab=${key}&seen=0&v=dev`],
    ["missing seen", `?tab=${key}&conn=0&v=dev`],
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
    ["key without =", `?tab&conn=0&seen=0&v=dev`],
    ["value with a second =", q(key, "0=0", "0")],
    ["empty pair", `${q(key, "0", "0")}&`],
    ["no ?", "&" + q(key, "0", "0").slice(1)],
    ["only ?", "?"],
  ])("rejects %s", (_, search) => expect(parseJoin(search)).toBeNull());

  // Spec 006 FR-31, plan D8, D10: the number of the tab's last full connection, optional.
  it.each([
    ["0", `?tab=${key}&conn=1&seen=2&wake=0&v=dev`, 0],
    ["2^53 - 1", `?tab=${key}&conn=1&seen=2&wake=9007199254740991&v=dev`, 9007199254740991],
    ["in any place", `?wake=7&v=dev&seen=2&conn=1&tab=${key}`, 7],
    ["left out (a spec 005 tab): 0", q(key, "1", "2"), 0],
  ])("wake %s", (_, search, wake) => expect(parseJoin(search)).toEqual({ tab: key, conn: 1, seen: 2, wake, v: "dev" }));

  it.each([
    ...["", "-1", "+1", "01", "1.0", "1e3", "a", "%31", "9007199254740992", "1=1"].map((w) => [`wake "${w}"`, `${q(key, "0", "0")}&wake=${w}`]),
    ["wake without =", `${q(key, "0", "0")}&wake`],
    ["wake repeated", `${q(key, "0", "0")}&wake=1&wake=1`],
    ["wake and an extra key", `${q(key, "0", "0")}&wake=1&x=1`],
    ["wake in place of seen", `?tab=${key}&conn=0&wake=1&v=dev`],
    ["wake without tab (keyless)", "?wake=1&v=dev"],
    ["wake without tab (conn and seen there)", "?conn=0&seen=0&wake=1&v=dev"],
    ["wake without v", `?tab=${key}&conn=0&seen=0&wake=1`],
  ])("rejects %s", (_, search) => expect(parseJoin(search)).toBeNull());
});

describe("answer log (spec 004 FR-13, FR-23; plan D4)", () => {
  const log = (first: number, answers: (number | null)[]): TabLog => ({ first, answers, cut: null, left: null, restart: false });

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
    expect(logAnswer({ first: 0, answers: [], cut, left: null, restart: false }, 1).cut).toEqual(cut);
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

  // Spec 006 FR-31, plan Protocol (ready).
  it("savedAnswers of an empty log is empty, from the log's first", () => {
    expect(savedAnswers(log(0, []))).toEqual({ first: 0, saved: [] });
    expect(savedAnswers(log(4, []))).toEqual({ first: 4, saved: [] });
  });

  it("savedAnswers gives -1 for a null answer and keeps identity 0, without changing its input", () => {
    const l = log(0, [0, null, 12, null]);
    expect(savedAnswers(l)).toEqual({ first: 0, saved: [0, -1, 12, -1] });
    expect(l).toEqual(log(0, [0, null, 12, null]));
  });

  it("savedAnswers counts from a first above 0", () => {
    expect(savedAnswers(log(3, [null, 9]))).toEqual({ first: 3, saved: [-1, 9] });
  });

  // Spec 006 plan Q13: a join fills the log up to its seen.
  describe("padAnswers (spec 006 FR-22, FR-31, P10)", () => {
    const full = () => log(5, Array.from({ length: 1000 }, (_, i) => (i % 7 === 0 ? null : i))); // starts 5 to 1004
    // One at a time, as the plan defines it.
    const oneByOne = (l: TabLog, seen: number) => {
      while (l.first + l.answers.length < seen) l = logAnswer(l, null);
      return l;
    };

    it("gives the same log when it already reaches seen", () => {
      for (const l of [log(0, []), log(4, []), log(2, [7, null, 9]), full()]) {
        const end = l.first + l.answers.length;
        for (const seen of [0, l.first, end - 1, end]) expect(padAnswers(l, seen)).toBe(l);
      }
    });

    it.each([1, 2, 999, 1000, 1001, 2500])("%i ahead: the same as logAnswer with null, one at a time", (ahead) => {
      for (const l of [log(0, []), log(4, []), log(2, [7, null, 9]), full()]) {
        const seen = l.first + l.answers.length + ahead;
        const padded = padAnswers(l, seen);
        expect(padded).toEqual(oneByOne(l, seen));
        expect(padded.first + padded.answers.length).toBe(seen);
      }
    });

    it("keeps the answers that are still among the last 1000, in their places", () => {
      expect(padAnswers(log(2, [7, null, 9]), 7)).toEqual(log(2, [7, null, 9, null, null]));
      const l = padAnswers(log(0, [7, null, 9]), 1002);
      expect([l.first, l.answers.length, l.answers[0], l.answers[1]]).toEqual([2, 1000, 9, null]);
    });

    it("never builds more than 1000 entries, whatever seen is", () => {
      for (const l of [log(0, []), log(2, [7, null, 9]), full()]) {
        expect(padAnswers(l, 2 ** 53 - 1)).toEqual(log(2 ** 53 - 1001, Array(1000).fill(null)));
      }
    });

    it("keeps cut, left and restart, and does not change the log given", () => {
      const l: TabLog = { first: 3, answers: [8], cut: { stroke: 8, count: 2 }, left: 99, restart: true };
      const before = structuredClone(l);
      expect(padAnswers(l, 6)).toEqual({ ...before, answers: [8, null, null] });
      expect(padAnswers(l, 5000)).toEqual({ ...before, first: 4000, answers: Array(1000).fill(null) });
      expect(l).toEqual(before);
    });
  });
});

// Spec 005 (plan D1 to D3): line length, the parts codec and unions of runs, checked against
// protocol/cases.json, which test/stretches_test.dart runs too. The `minus` cases are Dart's
// (minusRuns, plan "Pure functions"); the server has no difference.
type Cases = {
  lineLength: { points: number[]; length: number }[];
  parts: {
    wellFormed: ({ entry: string; whole: true } | { entry: string; runs: number[]; fits: boolean })[];
    malformed: string[];
  };
  encode: { runs: number[]; entry: string }[];
  union: { a: number[]; b: number[]; union: number[] }[];
};
const cases: Cases = JSON.parse(readFileSync("protocol/cases.json", "utf8"));

// Runs as the plan defines them: sorted pairs i < j, no two overlapping or meeting.
const isCanonical = (r: number[]) =>
  r.length % 2 === 0 && r.every((m, k) => Number.isInteger(m) && (k === 0 || m > r[k - 1]));

// Seeded, so a failure repeats (P9).
function rng(seed: number) {
  let s = seed >>> 0;
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0;
    return s / 2 ** 32;
  };
}

describe("spec 005 constants", () => {
  it("MAX_LINE_LENGTH is 10,000 px (FR-31) and MAX_MARKS 1000 (Definitions: cut marks)", () => {
    expect(MAX_LINE_LENGTH).toBe(10_000);
    expect(MAX_MARKS).toBe(1000);
  });
});

describe("addLength (protocol/cases.json lineLength; FR-31, D3)", () => {
  it.each(cases.lineLength.map((c) => [c.points.length / 2, c.length, c] as const))(
    "%i points: %d",
    (_n, length, c) => {
      const p = c.points;
      expect(Object.is(addLength(0, p[0], p[1], p.slice(2)), length)).toBe(true);
    },
  );

  it("a running total over messages gives the same bits as one call (the server adds per points message)", () => {
    for (const { points: p, length } of cases.lineLength) {
      for (let cut = 2; cut < p.length; cut += 2) {
        const first = addLength(0, p[0], p[1], p.slice(2, cut));
        const total = addLength(first, p[cut - 2], p[cut - 1], p.slice(cut));
        expect(Object.is(total, length), `split at ${cut}`).toBe(true);
      }
    }
  });

  it("the shared cases include exactly 10,000 (accepted) and 10,000.1 (past the cap)", () => {
    const lengths = cases.lineLength.map((c) => c.length);
    expect(lengths).toContain(MAX_LINE_LENGTH);
    expect(lengths.filter((l) => l > MAX_LINE_LENGTH)).toEqual([10_000.1]);
  });

  it("adds to the given total and starts from the given last point", () => {
    expect(addLength(7, 1, 1, [4, 5])).toBe(12);
    expect(addLength(7, 1, 1, [])).toBe(7);
  });

  it("uses sqrt(dx*dx + dy*dy), never hypot (D3)", () => {
    // Fails if the formula changes: these differ between the two in V8.
    const r = rng(5);
    let differs = false;
    for (let i = 0; i < 2000 && !differs; i++) {
      const p = [0, 0, Math.round(r() * 1e5) / 10, Math.round(r() * 1e5) / 10];
      const viaSqrt = Math.sqrt(p[2] * p[2] + p[3] * p[3]);
      expect(addLength(0, 0, 0, p.slice(2))).toBe(viaSqrt);
      differs = viaSqrt !== Math.hypot(p[2], p[3]);
    }
    expect(differs, "no point found where hypot differs; the check above proves nothing").toBe(true);
  });
});

describe("parseParts and partsFit (protocol/cases.json parts; FR-12, FR-22)", () => {
  it.each(cases.parts.wellFormed.map((c) => [c.entry.length > 24 ? c.entry.slice(0, 24) + "…" : c.entry, c] as const))(
    "well-formed %j",
    (_label, c) => {
      if ("whole" in c) {
        expect(parseParts(c.entry)).toEqual({ whole: true });
        return;
      }
      expect(parseParts(c.entry)).toEqual({ runs: c.runs });
      expect(partsFit(c.runs, 1)).toBe(c.fits);
      expect(partsFit(c.runs, MAX_LINE_LENGTH)).toBe(c.fits);
      expect(partsFit(c.runs, 0), "a stroke whose line length is 0").toBe(false);
    },
  );

  it.each(cases.parts.malformed.map((e) => [e.length > 24 ? e.slice(0, 24) + "…" : e, e] as const))(
    "malformed %j",
    (_label, e) => expect(parseParts(e)).toBeNull(),
  );

  it("the longest well-formed entry is 169 characters (Protocol, Sizes)", () => {
    expect(parseParts("0:" + "_".repeat(167))).not.toBeNull();
    expect(parseParts("999:" + "_".repeat(167))).not.toBeNull();
    expect(parseParts("0:" + "_".repeat(168))).toBeNull();
  });
});

describe("encodeRuns (protocol/cases.json encode; FR-10, canonical entries)", () => {
  it.each(cases.encode.map((c) => [c.runs.join(","), c] as const))("[%s]", (_label, c) => {
    expect(encodeRuns(c.runs)).toBe(c.entry);
    expect(parseParts(c.entry)).toEqual({ runs: c.runs });
    expect(partsFit(c.runs, 1)).toBe(true);
  });

  it("round-trips random runs within the 1000 marks, at most 169 characters", () => {
    const r = rng(11);
    for (let i = 0; i < 500; i++) {
      const marks = [...new Set(Array.from({ length: 2 + 2 * Math.floor(r() * 20) }, () => Math.floor(r() * 1001)))]
        .sort((x, y) => x - y);
      if (marks.length % 2 === 1) marks.pop();
      if (marks.length === 0) continue;
      const entry = encodeRuns(marks);
      expect(entry.length).toBeLessThanOrEqual(169);
      expect(parseParts(entry), entry).toEqual({ runs: marks });
      expect(entry.slice(entry.indexOf(":") + 1)[0]).not.toBe("A"); // canonical: s is the first erased stretch
      expect(entry.endsWith("A")).toBe(false); // canonical: the last character holds the last one
    }
  });
});

describe("unionRuns (protocol/cases.json union; FR-9, FR-23, P3)", () => {
  it.each(cases.union.map((c) => [JSON.stringify(c.a), JSON.stringify(c.b), c] as const))(
    "%s ∪ %s",
    (_a, _b, c) => {
      expect(unionRuns(c.a, c.b)).toEqual(c.union);
      expect(unionRuns(c.b, c.a)).toEqual(c.union);
      expect(unionRuns(unionRuns(c.a, c.b), c.b)).toEqual(c.union);
      expect(unionRuns(unionRuns(c.a, c.b), c.a)).toEqual(c.union);
      expect(unionRuns(c.union, c.union)).toEqual(c.union);
    },
  );

  it("does not change its arguments", () => {
    const a = [0, 2], b = [1, 5];
    unionRuns(a, b);
    expect(a).toEqual([0, 2]);
    expect(b).toEqual([1, 5]);
  });

  it("gives the same canonical runs whatever order removals are combined in, and when repeated", () => {
    const r = rng(23);
    for (let t = 0; t < 300; t++) {
      const removals = Array.from({ length: 1 + Math.floor(r() * 8) }, () => {
        const i = Math.floor(r() * 1000);
        return [i, i + 1 + Math.floor(r() * Math.min(30, 1000 - i))];
      });
      const fold = (rs: number[][]) => rs.reduce((acc, x) => unionRuns(acc, x), [] as number[]);
      const expected = fold(removals);
      expect(isCanonical(expected)).toBe(true);
      const shuffled = [...removals, ...removals].sort(() => r() - 0.5);
      expect(fold(shuffled)).toEqual(expected);
      // Every stretch erased by some removal is erased in the union, and no other.
      for (let s = 0; s < 1000; s++) {
        const inSome = removals.some(([i, j]) => i <= s && s < j);
        let inUnion = false;
        for (let k = 0; k < expected.length; k += 2) if (expected[k] <= s && s < expected[k + 1]) inUnion = true;
        expect(inUnion, `stretch ${s}`).toBe(inSome);
      }
    }
  });
});
