import { describe, expect, it } from "vitest";
import { JOIN_MAX_MS, formatBreakdown, joinBreakdown, matchLatencies, median, parseLine, percentile, strokeMessages } from "./measure.mjs";

describe("parseLine", () => {
  it("reads the three tandem: kinds", () => {
    expect(parseLine("tandem:sent 1000.5 100.0 200.5")).toEqual({ kind: "sent", t: 1000.5, x: 100, y: 200.5 });
    expect(parseLine("tandem:shown 1010.0 100.0 200.5")).toEqual({ kind: "shown", t: 1010, x: 100, y: 200.5 });
    expect(parseLine("tandem:status 900.2 connected")).toEqual({ kind: "status", t: 900.2, status: "connected" });
  });
  it("reads the spec 002 kinds: point, point-shown, board", () => {
    expect(parseLine("tandem:point 1000.5 50.0 300.5")).toEqual({ kind: "point", t: 1000.5, x: 50, y: 300.5 });
    expect(parseLine("tandem:point-shown 1020.0 50.0 300.5")).toEqual({ kind: "point-shown", t: 1020, x: 50, y: 300.5 });
    expect(parseLine("tandem:board 1100.0 500 250000")).toEqual({ kind: "board", t: 1100, strokes: 500, points: 250000 });
  });
  it("reads the NFR-2 diagnosis kinds: ws-open, welcome, join", () => {
    expect(parseLine("tandem:ws-open 1000.5")).toEqual({ kind: "ws-open", t: 1000.5 });
    expect(parseLine("tandem:welcome 1001.0")).toEqual({ kind: "welcome", t: 1001 });
    expect(parseLine("tandem:join 7000.0 1000 1100.0 6900.5 812.3 120 4100.2")).toEqual({
      kind: "join",
      t: 7000,
      msgs: 1000,
      first: 1100,
      last: 6900.5,
      handle: 812.3,
      frames: 120,
      frameMs: 4100.2,
    });
  });
  it("ignores every other console line", () => {
    for (const s of [
      "hello",
      "tandem:other 1 2 3",
      "tandem:sent 1 2",
      "tandem:sent a 2 3",
      "xtandem:sent 1 2 3",
      "tandem:point 1 2",
      "tandem:point-shown 1 2 x",
      "tandem:board 1 500",
      "tandem:board 1 500 x",
      "tandem:board 1 500 2 3",
      "tandem:ws-open 1 2",
      "tandem:welcome x",
      "tandem:join 1 2 3",
      "tandem:join 1 2 3 4 5 6 x",
      "tandem:join 1 2 3 4 5 6 7 8",
    ]) {
      expect(parseLine(s)).toBeNull();
    }
  });
});

describe("joinBreakdown", () => {
  const origin = 1000;
  const lines = [
    { kind: "ws-open", t: 1400 },
    { kind: "welcome", t: 1450 },
    { kind: "status", t: 1500, status: "connected" },
    { kind: "board", t: 1500, strokes: 0, points: 0 },
    { kind: "join", t: 1501, msgs: 0, first: 0, last: 0, handle: 0, frames: 1, frameMs: 5 },
    { kind: "board", t: 7000, strokes: 500, points: 250000 },
    { kind: "join", t: 7001, msgs: 999, first: 1460, last: 6900, handle: 800, frames: 40, frameMs: 4000 },
    { kind: "board", t: 7100, strokes: 500, points: 250000 },
    { kind: "join", t: 7101, msgs: 1000, first: 1460, last: 7050, handle: 801, frames: 41, frameMs: 4050 },
  ];
  const full = lines[5];

  it("gives each phase in ms since navigation start, from the join line of the full frame", () => {
    expect(joinBreakdown(lines, origin, full)).toEqual({
      open: 400,
      welcome: 450,
      connected: 500,
      first: 460,
      last: 5900,
      full: 6000,
      msgs: 999,
      handle: 800,
      frames: 40,
      frameMs: 4000,
    });
  });
  it("gives null for what is missing", () => {
    expect(joinBreakdown([lines[2], full], origin, full)).toEqual({
      open: null,
      welcome: null,
      connected: 500,
      first: null,
      last: null,
      full: 6000,
      msgs: null,
      handle: null,
      frames: null,
      frameMs: null,
    });
  });
  it("formats one line, n/a for what is missing", () => {
    expect(formatBreakdown(joinBreakdown(lines, origin, full))).toBe(
      "open 400, welcome 450, connected 500, board msgs 460..5900 (999), full 6000 ms after navigation; handling 800 ms, 40 frames 4000 ms",
    );
    expect(formatBreakdown(joinBreakdown([full], origin, full))).toBe(
      "open n/a, welcome n/a, connected n/a, board msgs n/a..n/a (n/a), full 6000 ms after navigation; handling n/a ms, n/a frames n/a ms",
    );
  });
});

describe("matchLatencies", () => {
  const sent = (t, x, y) => ({ kind: "sent", t, x, y });
  const shown = (t, x, y) => ({ kind: "shown", t, x, y });

  it("measures each shown position from the latest sent line with that position before it", () => {
    expect(
      matchLatencies(
        [sent(0, 1, 1), sent(10, 2, 2), sent(20, 1, 1), sent(30, 3, 3)],
        [shown(45, 1, 1), shown(70, 3, 3)],
      ),
    ).toEqual([25, 40]);
  });
  it("skips shown positions with no earlier sent line", () => {
    expect(matchLatencies([sent(50, 1, 1)], [shown(40, 1, 1), shown(60, 2, 2)])).toEqual([]);
  });
  it("matches positions numerically (100 and 100.0)", () => {
    expect(matchLatencies([sent(0, 100, 200)], [shown(5, 100.0, 200.0)])).toEqual([5]);
  });
});

describe("percentile and median", () => {
  const ten = [10, 1, 9, 2, 8, 3, 7, 4, 6, 5];
  it("percentile uses nearest rank", () => {
    expect(percentile(ten, 95)).toBe(10);
    expect(percentile(ten, 50)).toBe(5);
    expect(percentile(ten, 90)).toBe(9);
    expect(percentile([...ten, 11], 95)).toBe(11); // rank ceil(10.45) = 11
    expect(percentile([7], 95)).toBe(7);
  });
  it("median of odd and even counts, Infinity kept", () => {
    expect(median([5, 1, 3])).toBe(3);
    expect(median([4, 1, 3, 2])).toBe(2.5);
    expect(median([1, Infinity, 2, Infinity, Infinity])).toBe(Infinity);
  });
  it("does not reorder its input", () => {
    const v = [3, 1, 2];
    median(v);
    percentile(v, 95);
    expect(v).toEqual([3, 1, 2]);
  });
});

describe("strokeMessages", () => {
  const parsed = (i, n) => strokeMessages(i, n).map((m) => JSON.parse(m));

  it("is one start with the first point, points messages of at most 10 points, one end", () => {
    for (const i of [0, 7, 499]) {
      const ms = parsed(i, 500);
      expect(ms.length).toBe(52); // 1 + ceil(499 / 10) + 1
      expect(Object.keys(ms[0]).sort()).toEqual(["color", "points", "type", "width"]);
      expect(ms[0].type).toBe("start");
      expect(ms[0].points.length).toBe(2);
      expect(Number.isInteger(ms[0].color) && ms[0].color >= 0 && ms[0].color <= 9).toBe(true);
      expect([2, 4, 8]).toContain(ms[0].width);
      expect(ms.at(-1)).toEqual({ type: "end" });
      for (const m of ms.slice(1, -1)) {
        expect(Object.keys(m).sort()).toEqual(["points", "type"]);
        expect(m.type).toBe("points");
        expect(m.points.length % 2).toBe(0);
        expect(m.points.length).toBeGreaterThan(0);
        expect(m.points.length).toBeLessThanOrEqual(20);
      }
      expect(ms.flatMap((m) => m.points ?? []).length).toBe(1000);
    }
  });
  it("uses only the stroke colors 0..9 and the widths 2, 4, 8, all of them", () => {
    const starts = Array.from({ length: 500 }, (_, i) => JSON.parse(strokeMessages(i, 1)[0]));
    expect([...new Set(starts.map((m) => m.color))].sort((x, y) => x - y)).toEqual([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
    expect([...new Set(starts.map((m) => m.width))].sort((x, y) => x - y)).toEqual([2, 4, 8]);
  });
  it("gives a one-point stroke as start and end", () => {
    expect(parsed(3, 1).map((m) => m.type)).toEqual(["start", "end"]);
  });
  it("keeps every message within 1024 bytes and every coordinate one-decimal inside 1240 x 640", () => {
    for (let i = 0; i < 500; i += 37) {
      const raw = strokeMessages(i, 500);
      for (const m of raw) expect(new TextEncoder().encode(m).length).toBeLessThanOrEqual(1024);
      const ps = raw.flatMap((m) => JSON.parse(m).points ?? []);
      for (let k = 0; k < ps.length; k++) {
        expect(Math.round(ps[k] * 10) / 10).toBe(ps[k]);
        expect(ps[k]).toBeGreaterThanOrEqual(0);
        expect(ps[k]).toBeLessThanOrEqual(k % 2 ? 640 : 1240);
      }
    }
  });
  it("is the same for the same stroke and differs between strokes", () => {
    expect(strokeMessages(5, 500)).toEqual(strokeMessages(5, 500));
    expect(strokeMessages(5, 500)).not.toEqual(strokeMessages(6, 500));
  });
});

describe("JOIN_MAX_MS", () => {
  it("is 002 NFR-2's target: 10 s (Q14)", () => {
    expect(JOIN_MAX_MS).toBe(10_000);
  });
});
