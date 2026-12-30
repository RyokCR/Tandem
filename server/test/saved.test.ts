import { describe, expect, it } from "vitest";
import { addLength, encodeRuns, MAX_LINE_LENGTH, MAX_STROKE_ID, type TabLog } from "../src/logic";
import {
  alarmStep,
  atRestart,
  BOARD_KEPT_MS,
  DAY_MS,
  decodeKept,
  encodeRecord,
  encodeRoom,
  encodeStroke,
  encodeVisit,
  firstIdentity,
  type Kept,
  nextSlot,
  readVisit,
  RESTART_GRACE_MS,
  RETRY_MS,
  slotMinute,
  toDrop,
} from "../src/saved";

const NOW = Date.UTC(2026, 11, 30, 15, 0, 0);
const HOUR = 60 * 60 * 1000;
const MINUTE = 60 * 1000;
const LIFE = 2 ** 53 - 1;
const all = () => true;
const tabKey = (n: number) => String(n).padStart(22, "k");

// A finished stroke as the room holds it.
const stroke = (id: number, points = [1, 2, 4, 6], runs: number[] = [], color = 3, width = 4) => ({
  color,
  width,
  points: null,
  json: JSON.stringify({ type: "start", stroke: id, color, width, points }),
  length: addLength(0, points[0], points[1], points.slice(2)),
  runs,
});
const log = (o: Partial<TabLog> = {}): TabLog => ({ first: 0, answers: [], cut: null, left: null, restart: false, ...o });

type Entries = [string, unknown][];
const base = (): Entries => [["room", encodeRoom(LIFE, "50577049748-1")], ["visit", encodeVisit(true, NOW)]];
const kept = (entries: Entries): Kept => {
  const k = decodeKept(entries);
  if (typeof k === "string") throw new Error(k);
  return k;
};

describe("constants (spec 006 FR-12, FR-22, FR-30)", () => {
  it("match the spec", () => {
    expect(DAY_MS).toBe(86_400_000);
    expect(BOARD_KEPT_MS).toBe(2_592_000_000);
    expect(RESTART_GRACE_MS).toBe(600_000);
    expect(RETRY_MS).toBe(60_000);
  });
});

describe("saved format 1 (plan Storage)", () => {
  it("writes exactly the plan's values", () => {
    expect(encodeVisit(false, 5)).toBe('{"here":false,"at":5}');
    expect(encodeRoom(7, "dev")).toBe('{"format":1,"life":7,"version":"dev"}');
    expect(encodeStroke(stroke(9, [1, 2, 4, 6], [2, 4]))).toBe(
      `{"l":5,"r":"${encodeRuns([2, 4])}","s":{"type":"start","stroke":9,"color":3,"width":4,"points":[1,2,4,6]}}`,
    );
    expect(encodeStroke(stroke(0, [1, 2]))).toBe('{"l":0,"r":"","s":{"type":"start","stroke":0,"color":3,"width":4,"points":[1,2]}}');
    expect(encodeRecord(log({ first: 2, answers: [4, null], cut: { stroke: 4, count: 2 }, left: 8, restart: true }), all)).toBe(
      '{"first":2,"answers":[4,null],"cut":{"stroke":4,"count":2},"left":8,"restart":true}',
    );
  });

  it("encodeRecord writes what was not saved as null, the cut included, and does not change the log", () => {
    const l = log({ answers: [0, 1, null, 2], cut: { stroke: 2, count: 3 } });
    const saved = (id: number) => id !== 2 && id !== 1;
    expect(JSON.parse(encodeRecord(l, saved))).toEqual(log({ answers: [0, null, null, null] }));
    expect(l).toEqual(log({ answers: [0, 1, null, 2], cut: { stroke: 2, count: 3 } }));
  });

  it("brings back strokes, records, room and visit as they were (FR-1, FR-4, FR-22)", () => {
    const strokes = new Map([
      [0, stroke(0, [0, 0])],
      [2, stroke(2, [0.1, 0.2, 100.30000000000001, 7.7, 3, 100_000 / 3000], [0, 1, 500, 1000], 9, 8)],
      [9, stroke(9, [5, 5, 6, 6], [999, 1000], 0, 2)],
    ]);
    const records = new Map([
      [tabKey(1), log()],
      [tabKey(2), log({ first: 7, answers: [0, null, 9], cut: { stroke: 9, count: 2 }, left: NOW - 5, restart: true })],
      [tabKey(3), log({ answers: Array(1000).fill(2), left: NOW })],
    ]);
    const k = kept([
      ...base(),
      ...[...strokes].map(([id, s]): [string, string] => [`s${id}`, encodeStroke(s)]),
      ...[...records].map(([t, l]): [string, string] => [`t${t}`, encodeRecord(l, all)]),
    ]);
    expect(k).toEqual({ strokes, records, life: LIFE, version: "50577049748-1", visit: { here: true, at: NOW } });
    // What is read is written again as the same value (one row per change, D16).
    for (const [id, s] of k.strokes) expect(encodeStroke(s)).toBe(encodeStroke(strokes.get(id)!));
  });

  it("gives the strokes in identity order whatever order they are read in (FR-5)", () => {
    // Storage lists keys as text: s10 before s9.
    const ids = [10, 100, 9, 1_798_000_000_000_000, 0];
    const k = kept([...ids.map((id): [string, string] => [`s${id}`, encodeStroke(stroke(id))]), ...base()]);
    expect([...k.strokes.keys()]).toEqual([0, 9, 10, 100, 1_798_000_000_000_000]);
  });

  it("brings back a full board of 500, and no more than a room holds (FR-6, FR-13)", () => {
    const rows = (n: number) => Array.from({ length: n }, (_, id): [string, string] => [`s${id}`, encodeStroke(stroke(id))]);
    expect(kept([...base(), ...rows(500)]).strokes.size).toBe(500);
    expect(decodeKept([...base(), ...rows(501)])).toBe("unreadable");
  });

  it("nothing kept is nothing; a board with no strokes is still a room (FR-11)", () => {
    expect(decodeKept([])).toBe("nothing");
    expect(kept(base()).strokes.size).toBe(0);
  });

  it("accepts the limits: 500 points, the longest line, the largest numbers", () => {
    const points = Array.from({ length: 1000 }, (_, i) => (i % 4 < 2 ? 0 : 1));
    const longest = { ...stroke(MAX_STROKE_ID, points), length: MAX_LINE_LENGTH };
    const k = kept([
      ...base(),
      [`s${MAX_STROKE_ID}`, encodeStroke(longest)],
      // A tab may join with seen 2^53 - 1; logAnswer then moves first on to 2^53 (P10: it must not close the board).
      [`t${tabKey(1)}`, encodeRecord(log({ first: 2 ** 53, answers: [MAX_STROKE_ID], cut: { stroke: 0, count: 500 } }), all)],
    ]);
    expect(k.strokes.get(MAX_STROKE_ID)).toEqual(longest);
    expect(k.records.get(tabKey(1))!.first).toBe(2 ** 53);
  });
});

describe("damage and newer formats are unreadable (FR-29, P10)", () => {
  const S = (o: object = {}, l: unknown = 5, r: unknown = "") =>
    JSON.stringify({ l, r, s: { type: "start", stroke: 1, color: 3, width: 4, points: [1, 2, 4, 6], ...o } });
  const T = (o: object = {}) => JSON.stringify({ ...log({ first: 1, answers: [1, null], cut: { stroke: 1, count: 2 }, left: 5 }), ...o });
  const good = (): Map<string, unknown> => new Map([...base(), ["s1", S()], [`t${tabKey(1)}`, T()]]);
  const without = (json: string, key: string) => {
    const o = JSON.parse(json);
    delete o[key];
    return JSON.stringify(o);
  };
  const room = (o: object) => JSON.stringify({ format: 1, life: 1, version: "dev", ...o });
  const visit = (o: object) => JSON.stringify({ here: true, at: 1, ...o });

  it("the board these cases damage can be read", () => {
    const k = kept([...good()]);
    expect([k.strokes.size, k.records.size]).toEqual([1, 1]);
  });

  const cases: [string, string, unknown][] = [
    ...["room", "visit", "s1", `t${tabKey(1)}`].flatMap((key): [string, string, unknown][] => [
      [`${key} not a string`, key, 5],
      [`${key} an object, not its JSON`, key, {}],
      [`${key} empty`, key, ""],
      [`${key} cut short`, key, String(good().get(key)).slice(0, -1)],
      [`${key} with more after it`, key, `${good().get(key)}}`],
      [`${key} null`, key, "null"],
      [`${key} an array`, key, "[]"],
      [`${key} with an extra field`, key, String(good().get(key)).replace(/\}$/, ',"x":1}')],
    ]),
    ["an unknown key", "x", "1"],
    ["an empty key", "", "1"],
    ["room missing", "room", undefined],
    ["visit missing", "visit", undefined],
    ["a newer format", "room", room({ format: 2 })],
    ["a newer format with other fields", "room", JSON.stringify({ format: 2, y: 1 })],
    ["format 0", "room", room({ format: 0 })],
    ["format as text", "room", room({ format: "1" })],
    ["no format", "room", without(room({}), "format")],
    ["no life", "room", without(room({}), "life")],
    ["no version", "room", without(room({}), "version")],
    ["life negative", "room", room({ life: -1 })],
    ["life a fraction", "room", room({ life: 1.5 })],
    ["life too large", "room", room({ life: 2 ** 53 })],
    ["version empty", "room", room({ version: "" })],
    ["version not text", "room", room({ version: 1 })],
    ["version with a space", "room", room({ version: "a b" })],
    ["visit without here", "visit", without(visit({}), "here")],
    ["visit without at", "visit", without(visit({}), "at")],
    ["visit here not a boolean", "visit", visit({ here: 1 })],
    ["visit at null", "visit", visit({ at: null })],
    ["visit at negative", "visit", visit({ at: -1 })],
    ["visit at a fraction", "visit", visit({ at: 0.5 })],
    ["a stroke under another identity", "s2", S()],
    ["a stroke key with a leading zero", "s01", S()],
    ["a stroke key without a number", "s", S()],
    ["a stroke key past 2^53 - 1", "s9007199254740992", S({ stroke: 9007199254740992 })],
    ["a stroke without l", "s1", without(S(), "l")],
    ["a stroke without r", "s1", without(S(), "r")],
    ["a stroke without s", "s1", without(S(), "s")],
    ["length negative", "s1", S({}, -1)],
    ["length over the limit", "s1", S({}, 10_000.1)],
    ["length as text", "s1", S({}, "5")],
    ["length null", "s1", S({}, null)],
    ["length not as it is written", "s1", S().replace('"l":5', '"l":5.0')],
    ["start null", "s1", '{"l":5,"r":"","s":null}'],
    ["start as escaped text", "s1", JSON.stringify({ l: 5, r: "", s: JSON.stringify({ type: "start" }) })],
    ["start twice", "s1", S().replace('"s":', '"s":{},"s":')],
    ["start of another type", "s1", S({ type: "end" })],
    ["start with an extra field", "s1", S({ x: 1 })],
    ["start without color", "s1", S({ color: undefined })],
    ["color 10", "s1", S({ color: 10 })],
    ["color -1", "s1", S({ color: -1 })],
    ["color a fraction", "s1", S({ color: 1.5 })],
    ["color as text", "s1", S({ color: "3" })],
    ["width 3", "s1", S({ width: 3 })],
    ["width as text", "s1", S({ width: "4" })],
    ["no points", "s1", S({ points: [] })],
    ["half a point", "s1", S({ points: [1, 2, 3] })],
    ["501 points", "s1", S({ points: Array(1002).fill(1) })],
    ["a point out of range", "s1", S({ points: [1, 100_001] })],
    ["a point below 0", "s1", S({ points: [1, -1] })],
    ["a point null", "s1", S({ points: [1, null] })],
    ["points not a list", "s1", S({ points: "12" })],
    ["parts malformed", "s1", S({}, 5, "x")],
    ["parts null", "s1", S({}, 5, null)],
    ["parts with nothing erased", "s1", S({}, 5, "0:A")],
    ["parts not in canonical form", "s1", S({}, 5, "0:gA")],
    ["parts from an earlier stretch than the first erased", "s1", S({}, 5, "0:Q")],
    ["parts past the last mark", "s1", S({}, 5, "999:w")],
    ["parts of the whole line (the stroke would be gone)", "s1", S({}, 5, encodeRuns([0, 1000]))],
    ["parts of a line of no length", "s1", S({}, 0, "0:g")],
    ["a record under a malformed tab key", "tshort", T()],
    ...["first", "answers", "cut", "left", "restart"].map((f): [string, string, unknown] => [`a record without ${f}`, `t${tabKey(1)}`, without(T(), f)]),
    ...(
      [
        ["first negative", { first: -1 }],
        ["first a fraction", { first: 0.5 }],
        ["first null", { first: null }],
        ["answers not a list", { answers: {} }],
        ["1001 answers", { answers: Array(1001).fill(1) }],
        ["an answer negative", { answers: [-1] }],
        ["an answer a fraction", { answers: [1.5] }],
        ["an answer past 2^53 - 1", { answers: [2 ** 53] }],
        ["an answer as text", { answers: ["1"] }],
        ["cut a number", { cut: 1 }],
        ["cut without count", { cut: { stroke: 1 } }],
        ["cut with an extra field", { cut: { stroke: 1, count: 1, x: 1 } }],
        ["cut of no stroke", { cut: { stroke: -1, count: 1 } }],
        ["cut at 0 points", { cut: { stroke: 1, count: 0 } }],
        ["cut at 501 points", { cut: { stroke: 1, count: 501 } }],
        ["left negative", { left: -1 }],
        ["left as text", { left: "5" }],
        ["restart a number", { restart: 1 }],
        ["restart of a tab that did not leave", { left: null, restart: true }],
      ] as [string, object][]
    ).map(([name, o]): [string, string, unknown] => [name, `t${tabKey(1)}`, T(o)]),
  ];
  it.each(cases)("%s", (_, key, value) => {
    const entries = good();
    if (value === undefined) entries.delete(key);
    else entries.set(key, value);
    expect(decodeKept(entries)).toBe("unreadable");
  });

  it("room and visit are needed even when only the other is there", () => {
    expect(decodeKept([base()[0]])).toBe("unreadable");
    expect(decodeKept([base()[1]])).toBe("unreadable");
  });

  it("the parts these cases start from can be read when written in canonical form", () => {
    expect(kept([...base(), ["s1", S({}, 5, "0:g")]]).strokes.get(1)!.runs).toEqual([0, 1]);
    expect(kept([...base(), ["s1", S({}, 5, "999:g")]]).strokes.get(1)!.runs).toEqual([999, 1000]);
  });

  it("readVisit reads a visit on its own, or null (FR-12 for a damaged board)", () => {
    expect(readVisit(encodeVisit(true, NOW))).toEqual({ here: true, at: NOW });
    expect(readVisit(encodeVisit(false, 0))).toEqual({ here: false, at: 0 });
    for (const v of [undefined, null, 5, {}, "", "null", "[]", '{"here":true}', '{"at":1}', '{"here":true,"at":1,"x":1}', '{"here":true,"at":"1"}', '{"here":true,"at":1'])
      expect(readVisit(v), String(v)).toBeNull();
  });
});

describe("firstIdentity (FR-24, D6)", () => {
  const with_ = (ids: number[], logs: TabLog[] = []) =>
    kept([
      ...base(),
      ...ids.map((id): [string, string] => [`s${id}`, encodeStroke(stroke(id))]),
      ...logs.map((l, i): [string, string] => [`t${tabKey(i)}`, encodeRecord(l, all)]),
    ]);

  it("is the time in ms x 1000, with and without strokes", () => {
    expect(firstIdentity(with_([]), NOW)).toBe(NOW * 1000);
    expect(firstIdentity(with_([0, 499]), NOW)).toBe(NOW * 1000);
    expect(Number.isSafeInteger(NOW * 1000)).toBe(true);
  });

  it("after a clock that went back, is above every stroke kept", () => {
    const id = NOW * 1000 + 7;
    expect(firstIdentity(with_([id, 3]), NOW - DAY_MS)).toBe(id + 1);
    expect(firstIdentity(with_([NOW * 1000]), NOW)).toBe(NOW * 1000 + 1);
    expect(firstIdentity(with_([NOW * 1000 - 1]), NOW)).toBe(NOW * 1000);
  });

  it("and above every identity the records name, whose stroke may be erased", () => {
    const id = NOW * 1000 + 7;
    expect(firstIdentity(with_([1], [log({ answers: [id, null, 4] }), log()]), NOW - DAY_MS)).toBe(id + 1);
    expect(firstIdentity(with_([], [log({ cut: { stroke: id, count: 1 } })]), NOW - DAY_MS)).toBe(id + 1);
  });
});

describe("the records' order and limits (FR-22)", () => {
  const left = (from: number, n: number, at: (i: number) => number, restart = false): [string, TabLog][] =>
    Array.from({ length: n }, (_, i) => [tabKey(from + i), log({ left: at(i), restart })]);
  const keys = (from: number, n: number) => Array.from({ length: n }, (_, i) => tabKey(from + i));
  const nobody = new Set<string>();
  const ago = (i: number) => NOW - HOUR + i; // tab `from` left first

  it("atRestart marks a record still in the room as left at the restart, and only that one", () => {
    const records = new Map([
      [tabKey(1), log({ first: 3, answers: [5], cut: { stroke: 5, count: 1 } })],
      [tabKey(2), log({ left: NOW - 5 })],
      [tabKey(3), log({ left: NOW - 9, restart: true })],
    ]);
    const before = structuredClone(records);
    expect(atRestart(records, NOW)).toEqual(
      new Map([
        [tabKey(1), log({ first: 3, answers: [5], cut: { stroke: 5, count: 1 }, left: NOW, restart: true })],
        [tabKey(2), log({ left: NOW - 5 })],
        [tabKey(3), log({ left: NOW - 9, restart: true })],
      ]),
    );
    expect(records).toEqual(before);
  });

  it.each([
    [99, 0],
    [100, 0],
    [101, 1],
    [103, 3],
  ])("of %i that left, drops the %i that left longest ago", (n, dropped) => {
    // Kept in the reverse order: how old a record is does not count (Q26).
    const records = new Map(left(0, n, ago).reverse());
    expect(toDrop(records, nobody, NOW)).toEqual(keys(0, dropped));
    expect(records.size).toBe(n);
  });

  it("tabs in the room count toward nothing and are never dropped, however old their record", () => {
    const here = new Set(keys(500, 10));
    const records = new Map([...[...here].map((t): [string, TabLog] => [t, log()]), ...left(0, 100, ago)]);
    expect(toDrop(records, here, NOW)).toEqual([]);
    records.set(...left(100, 1, () => NOW)[0]);
    expect(toDrop(records, here, NOW)).toEqual([tabKey(0)]);
  });

  it("a tab that left again goes by the later time", () => {
    const records = new Map(left(0, 101, ago));
    records.set(tabKey(0), log({ left: NOW }));
    expect(toDrop(records, nobody, NOW)).toEqual([tabKey(1)]);
  });

  it("a tab in the room whose return was not recorded stays while it is there; after a restart it goes by its recorded leaving", () => {
    const records = new Map(left(0, 101, ago)); // the kept record of tab 0 still says it left
    expect(toDrop(records, new Set([tabKey(0)]), NOW)).toEqual([]);
    const back = atRestart(records, NOW);
    expect(back.get(tabKey(0))).toEqual(log({ left: ago(0) }));
    expect(toDrop(back, nobody, NOW)).toEqual([tabKey(0)]);
  });

  it("keeps the tabs of a restart outside the 100 for 10 minutes, however many left since", () => {
    const restart = NOW;
    const records = new Map([...left(500, 10, () => restart, true), ...left(0, 100, (i) => restart + 1 + i)]);
    expect(toDrop(records, nobody, restart + RESTART_GRACE_MS - 1)).toEqual([]);
    // Then they count, as tabs that left at the restart: 100 have left since, so they go at once.
    expect(toDrop(records, nobody, restart + RESTART_GRACE_MS).sort()).toEqual(keys(500, 10));
  });

  it("after the 10 minutes, a tab of the restart goes after those that left before it and before those that left since", () => {
    const restart = NOW;
    const now = restart + RESTART_GRACE_MS;
    const before = left(0, 50, (i) => restart - 100 + i), since = left(100, 50, (i) => restart + 1 + i);
    const order = (extra: number) => toDrop(new Map([...since, ...left(500, 1, () => restart, true), ...before, ...left(200, extra, () => now)]), nobody, now);
    expect(order(0)).toEqual([tabKey(0)]);
    expect(order(49)).toEqual(keys(0, 50));
    expect(order(50)).toEqual([...keys(0, 50), tabKey(500)]);
    expect(order(51)).toEqual([...keys(0, 50), tabKey(500), tabKey(100)]);
  });

  it("keeps at most 100 because of a restart, the earliest restarts going first", () => {
    const records = new Map([...left(100, 60, () => NOW - 1000, true), ...left(0, 50, () => NOW - 2000, true)]);
    const dropped = toDrop(records, nobody, NOW);
    expect(dropped).toHaveLength(10);
    for (const t of dropped) expect(keys(0, 50)).toContain(t);
  });

  it("never keeps more than 210: 10 in the room, 100 that left, 100 of a restart", () => {
    const here = new Set(keys(900, 10));
    const records = new Map([
      ...[...here].map((t): [string, TabLog] => [t, log()]),
      ...left(300, 130, (i) => NOW - 1000 + i, true),
      ...left(0, 130, ago),
    ]);
    const dropped = toDrop(records, here, NOW);
    expect(dropped).toEqual([...keys(0, 30), ...keys(300, 30)]); // longest gone first, over both limits
    expect(records.size - dropped.length).toBe(210);
  });
});

describe("the daily slot (D14)", () => {
  it("slotMinute is always 5 to 59, the same for the same object, and spreads over all of them", () => {
    const minutes = Array.from({ length: 5000 }, (_, i) => slotMinute(i.toString(16).padStart(64, "0")));
    expect(new Set(minutes)).toEqual(new Set(Array.from({ length: 55 }, (_, i) => i + 5)));
    expect(slotMinute("ab".repeat(32))).toBe(slotMinute("ab".repeat(32)));
    expect(minutes.every(Number.isInteger)).toBe(true);
  });

  it.each([
    ["before the slot, the same day", Date.UTC(2026, 11, 30, 0, 4, 59, 999), Date.UTC(2026, 11, 30, 0, 5)],
    ["at midnight", Date.UTC(2026, 11, 30), Date.UTC(2026, 11, 30, 0, 5)],
    ["at the slot itself", Date.UTC(2026, 11, 30, 0, 5), Date.UTC(2026, 11, 30, 0, 5)],
    ["just after the slot", Date.UTC(2026, 11, 30, 0, 5, 0, 1), Date.UTC(2026, 11, 31, 0, 5)],
    ["just before midnight", Date.UTC(2026, 11, 30, 23, 59, 59, 999), Date.UTC(2026, 11, 31, 0, 5)],
    ["the last day of the year", Date.UTC(2026, 11, 31, 12), Date.UTC(2027, 0, 1, 0, 5)],
    ["the end of a month of 30 days", Date.UTC(2026, 10, 30, 12), Date.UTC(2026, 11, 1, 0, 5)],
    ["the end of February", Date.UTC(2027, 1, 28, 12), Date.UTC(2027, 2, 1, 0, 5)],
    ["the end of February in a leap year", Date.UTC(2028, 1, 28, 12), Date.UTC(2028, 1, 29, 0, 5)],
  ])("nextSlot %s", (_, now, slot) => expect(nextSlot(now, 5)).toBe(slot));
});

describe("alarmStep: the plan's table (FR-12, FR-29, FR-30)", () => {
  const minute = 17;
  const slot = Date.UTC(2026, 11, 30, 0, minute);
  const next = slot + DAY_MS;

  it.each([false, true])("nothing kept: wipes what an old alarm left and sets none (occupied: %s)", (occupied) =>
    expect(alarmStep("nothing", occupied, slot, minute)).toEqual({ do: "wipe", nextMs: null, onFailureMs: null }));

  it.each([
    ["in it since a day ago", { here: true, at: slot - DAY_MS }],
    ["in it for over 30 days", { here: true, at: slot - 2 * BOARD_KEPT_MS }],
    ["the visit not recorded, 30 days over", { here: false, at: slot - BOARD_KEPT_MS }],
    ["the visit unreadable", null],
  ])("someone in the room, %s: nothing, and the next slot", (_, visit) =>
    expect(alarmStep(visit, true, slot, minute)).toEqual({ do: "nothing", nextMs: next, onFailureMs: null }));

  it.each([slot - 1, slot - 2 * BOARD_KEPT_MS])("here since %i but nobody there: records the leave now; 30 days from now", (at) =>
    expect(alarmStep({ here: true, at }, false, slot, minute)).toEqual({ do: "recordLeft", nextMs: slot + BOARD_KEPT_MS, onFailureMs: next }));

  it("left less than 30 days ago: nothing, and the first slot after the 30 days", () => {
    expect(alarmStep({ here: false, at: slot - BOARD_KEPT_MS + 1 }, false, slot, minute)).toEqual({ do: "nothing", nextMs: next, onFailureMs: null });
    const at = slot - 5 * DAY_MS - HOUR;
    expect(alarmStep({ here: false, at }, false, slot, minute)).toEqual({ do: "nothing", nextMs: slot + 25 * DAY_MS, onFailureMs: null });
  });

  it.each([0, 1, DAY_MS, 400 * DAY_MS])("left 30 days and %i ms ago: deletes; a failure is tried again at the next slot", (more) =>
    expect(alarmStep({ here: false, at: slot - BOARD_KEPT_MS - more }, false, slot, minute)).toEqual({ do: "delete", nextMs: null, onFailureMs: next }));

  it("the visit can't be read: deletes nothing, and looks again at the next slot", () =>
    expect(alarmStep(null, false, slot, minute)).toEqual({ do: "nothing", nextMs: next, onFailureMs: null }));

  it("an alarm that runs late works from the time it runs at", () => {
    const late = slot + 109 * MINUTE;
    expect(alarmStep({ here: true, at: 0 }, false, late, minute)).toEqual({ do: "recordLeft", nextMs: late + BOARD_KEPT_MS, onFailureMs: next });
    expect(alarmStep(null, false, late, minute).nextMs).toBe(next);
  });

  // FR-12: from when the alarm is first set until the deletion, each alarm on time.
  const deletedAt = (visit: { here: boolean; at: number }, first: number, m: number): number => {
    let now = first;
    for (let runs = 0; runs < 5; runs++) {
      const step = alarmStep(visit, false, now, m);
      if (step.do === "delete") return now;
      if (step.do === "recordLeft") visit = { here: false, at: now };
      now = step.nextMs!;
    }
    throw new Error("never deleted");
  };
  const hours = Array.from({ length: 24 }, (_, h) => [h]);

  it.each(hours)("a leave at %i h UTC: deleted 30 days later, within 24 hours, never sooner", (h) => {
    for (const m of [5, 17, 59])
      for (const at of [0, m * MINUTE - 1, m * MINUTE, m * MINUTE + 1, HOUR - 1].map((ms) => Date.UTC(2026, 11, 30, h) + ms)) {
        const late = deletedAt({ here: false, at }, nextSlot(at + BOARD_KEPT_MS, m), m) - at - BOARD_KEPT_MS;
        expect(late).toBeGreaterThanOrEqual(0);
        expect(late).toBeLessThan(DAY_MS);
      }
  });

  it.each(hours)("a restart at %i h UTC nobody returned from: deleted 30 days later, within 24 hours, never sooner", (h) => {
    for (const m of [5, 17, 59])
      for (const at of [0, m * MINUTE - 1, m * MINUTE, m * MINUTE + 1, HOUR - 1].map((ms) => Date.UTC(2026, 11, 30, h) + ms)) {
        const late = deletedAt({ here: true, at: at - 3 * HOUR }, nextSlot(at, m), m) - at - BOARD_KEPT_MS;
        expect(late).toBeGreaterThanOrEqual(0);
        expect(late).toBeLessThan(DAY_MS);
      }
  });
});
