import { describe, expect, it } from "vitest";
import {
  CUT_MS,
  JOIN_MAX_MS,
  RECONNECTED_MAX_MS,
  RECONNECT_TRIALS,
  SYNCED_MAX_MS,
  formatBreakdown,
  gridCenter,
  gridStrokeMessages,
  joinBreakdown,
  matchByStroke,
  matchLatencies,
  median,
  parseLine,
  percentile,
  strokeMessages,
  trialVerdict,
} from "./measure.mjs";

describe("parseLine", () => {
  it("reads the three tandem: kinds", () => {
    expect(parseLine("tandem:sent 1000.5 100.0 200.5")).toEqual({ kind: "sent", t: 1000.5, x: 100, y: 200.5 });
    expect(parseLine("tandem:shown 1010.0 100.0 200.5")).toEqual({ kind: "shown", t: 1010, x: 100, y: 200.5 });
    expect(parseLine("tandem:status 900.2 connected")).toEqual({ kind: "status", t: 900.2, status: "connected" });
  });
  it("reads spec 004's status reconnecting", () => {
    expect(parseLine("tandem:status 1200.7 reconnecting")).toEqual({ kind: "status", t: 1200.7, status: "reconnecting" });
  });
  it("reads the spec 002 kinds: point, point-shown, board", () => {
    expect(parseLine("tandem:point 1000.5 50.0 300.5")).toEqual({ kind: "point", t: 1000.5, x: 50, y: 300.5 });
    expect(parseLine("tandem:point-shown 1020.0 50.0 300.5")).toEqual({ kind: "point-shown", t: 1020, x: 50, y: 300.5 });
    expect(parseLine("tandem:board 1100.0 500 250000")).toEqual({ kind: "board", t: 1100, strokes: 500, points: 250000 });
  });
  it("reads the spec 003 kinds: erase, erased-shown", () => {
    expect(parseLine("tandem:erase 1000.5 7")).toEqual({ kind: "erase", t: 1000.5, identity: 7 });
    expect(parseLine("tandem:erased-shown 1020.0 9007199254740991")).toEqual({ kind: "erased-shown", t: 1020, identity: 9007199254740991 });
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
      "tandem:erase 1",
      "tandem:erase 1 2 3",
      "tandem:erase 1 x",
      "tandem:erase 1 1.5",
      "tandem:erase 1 -1",
      "tandem:erased-shown 1",
      "tandem:erased-shown 1 2 3",
      "tandem:erased-shown x 2",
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

describe("matchByStroke", () => {
  const erase = (t, identity) => ({ kind: "erase", t, identity });
  const shown = (t, identity) => ({ kind: "erased-shown", t, identity });

  it("gives each erase line the time to the first erased-shown line with the same identity at or after it", () => {
    expect(
      matchByStroke(
        [erase(0, 3), erase(10, 4), erase(20, 5)],
        [shown(30, 5), shown(40, 3), shown(50, 4), shown(60, 3)],
      ),
    ).toEqual([40, 40, 10]); // id 3: shown(40), not the later shown(60); id 4: 50 - 10
  });
  it("skips erase lines whose identity is never shown at or after them", () => {
    expect(matchByStroke([erase(50, 1), erase(10, 2)], [shown(20, 2), shown(5, 1)])).toEqual([10]);
  });
  it("without an erase line, gives nothing", () => {
    expect(matchByStroke([], [shown(10, 0)])).toEqual([]);
  });
});

describe("gridCenter", () => {
  it("gives the centre of stroke i's cell in a 25 x 20 grid of 48 x 32 cells from (20, 20)", () => {
    expect(gridCenter(0)).toEqual({ x: 44, y: 36 });
    expect(gridCenter(24)).toEqual({ x: 1196, y: 36 });
    expect(gridCenter(25)).toEqual({ x: 44, y: 68 });
    expect(gridCenter(499)).toEqual({ x: 1196, y: 644 });
  });
});

describe("gridStrokeMessages", () => {
  const parsed = (i) => gridStrokeMessages(i).map((m) => JSON.parse(m));
  const points = (i) => parsed(i).flatMap((m) => m.points ?? []);
  const pairs = (i) => {
    const ps = points(i);
    return Array.from({ length: ps.length / 2 }, (_, j) => [ps[2 * j], ps[2 * j + 1]]);
  };

  it("is one start with the first point, points messages of at most 10 points, one end, 500 points", () => {
    for (const i of [0, 7, 499]) {
      const ms = parsed(i);
      expect(ms.length).toBe(52); // 1 + ceil(999 / 20) + 1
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

  it("draws a one-decimal 32 x 16 px spiral inside each cell, with no repeated point and no turn sharper than 45 degrees", () => {
    const bad = [];
    let maxTurn = 0;
    for (let i = 0; i < 500 && bad.length === 0; i++) {
      const c = gridCenter(i);
      const ps = pairs(i);
      if (ps.length !== 500) bad.push(`stroke ${i}: ${ps.length} points`);
      for (let j = 0; j < ps.length && bad.length === 0; j++) {
        const [x, y] = ps[j];
        if (Math.round(x * 10) / 10 !== x || Math.round(y * 10) / 10 !== y) bad.push(`stroke ${i} point ${j}: not one decimal`);
        if (x < c.x - 16 || x > c.x + 16 || y < c.y - 8 || y > c.y + 8) bad.push(`stroke ${i} point ${j}: outside its 32 x 16 box`);
        if (j > 0 && x === ps[j - 1][0] && y === ps[j - 1][1]) bad.push(`stroke ${i} point ${j}: repeated`);
        if (j > 1) {
          const a1 = Math.atan2(ps[j - 1][1] - ps[j - 2][1], ps[j - 1][0] - ps[j - 2][0]);
          const a2 = Math.atan2(ps[j][1] - ps[j - 1][1], ps[j][0] - ps[j - 1][0]);
          let turn = Math.abs(a2 - a1);
          if (turn > Math.PI) turn = 2 * Math.PI - turn;
          maxTurn = Math.max(maxTurn, turn);
        }
      }
    }
    expect(bad).toEqual([]);
    expect(maxTurn).toBeLessThanOrEqual(Math.PI / 4);
  });

  it("keeps every message within 1024 bytes and uses the colors 0..9 and the widths 2, 4, 8", () => {
    for (let i = 0; i < 500; i += 37) {
      for (const m of gridStrokeMessages(i)) expect(new TextEncoder().encode(m).length).toBeLessThanOrEqual(1024);
    }
    const starts = Array.from({ length: 500 }, (_, i) => parsed(i)[0]);
    expect([...new Set(starts.map((m) => m.color))].sort((x, y) => x - y)).toEqual([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
    expect([...new Set(starts.map((m) => m.width))].sort((x, y) => x - y)).toEqual([2, 4, 8]);
  });

  it("leaves every other target's box more than 16 px from each centre, its own stroke within 12 + width / 2 of it, and every stroke's bounds inside its cell", () => {
    const boxes = [];
    for (let i = 0; i < 500; i++) {
      let l = Infinity, t = Infinity, r = -Infinity, b = -Infinity;
      for (const [x, y] of pairs(i)) {
        l = Math.min(l, x);
        t = Math.min(t, y);
        r = Math.max(r, x);
        b = Math.max(b, y);
      }
      boxes.push({ l, t, r, b });
    }
    const fromBox = (p, b) => Math.hypot(Math.max(b.l - p.x, 0, p.x - b.r), Math.max(b.t - p.y, 0, p.y - b.b));
    const bad = [];
    let minClearance = Infinity;
    for (let i = 0; i < 500 && bad.length === 0; i++) {
      const c = gridCenter(i);
      const width = [2, 4, 8][i % 3];
      // Its own stroke is reachable by a Medium (12) press at the centre.
      const own = Math.min(...pairs(i).map(([x, y]) => Math.hypot(x - c.x, y - c.y)));
      if (own > 12 + width / 2) bad.push(`stroke ${i}: own stroke ${own.toFixed(1)} px from the centre`);
      // Its bounds (+ width / 2) stay inside its 48 x 32 px cell (D7).
      if (boxes[i].l - width / 2 < c.x - 24 || boxes[i].r + width / 2 > c.x + 24) bad.push(`stroke ${i}: bounds cross its cell horizontally`);
      if (boxes[i].t - width / 2 < c.y - 16 || boxes[i].b + width / 2 > c.y + 16) bad.push(`stroke ${i}: bounds cross its cell vertically`);
      // No other stroke's points come within a Medium's reach (12 + width / 2 <= 16).
      for (let j = 0; j < 500; j++) {
        if (j === i) continue;
        const d = fromBox(c, boxes[j]);
        minClearance = Math.min(minClearance, d);
        if (d <= 16) bad.push(`stroke ${i}: stroke ${j} is ${d.toFixed(1)} px from the centre`);
      }
    }
    expect(bad).toEqual([]);
    expect(minClearance).toBeGreaterThan(16);
  });

  it("is the same for the same stroke and differs between strokes", () => {
    expect(gridStrokeMessages(5)).toEqual(gridStrokeMessages(5));
    expect(gridStrokeMessages(5)).not.toEqual(gridStrokeMessages(6));
  });
});

describe("JOIN_MAX_MS", () => {
  it("is 002 NFR-2's target: 10 s (Q14)", () => {
    expect(JOIN_MAX_MS).toBe(10_000);
  });
});

describe("trialVerdict (004 NFR-1, NFR-2)", () => {
  it("passes when there is one sample per trial and each is within the limit, the limit included", () => {
    expect(trialVerdict([100, 15_000, 2000, 0, 14_999.9], 15_000, 5)).toBe(true);
    expect(trialVerdict([3000, 3000, 3000, 3000, 3000], 3000, 5)).toBe(true);
  });
  it("fails when one sample is over the limit, or missing (Infinity)", () => {
    expect(trialVerdict([100, 15_000.1, 2000, 0, 1], 15_000, 5)).toBe(false);
    expect(trialVerdict([100, 200, Infinity, 300, 400], 3000, 5)).toBe(false);
  });
  it("fails with fewer or more samples than trials", () => {
    expect(trialVerdict([1, 2, 3, 4], 3000, 5)).toBe(false);
    expect(trialVerdict([1, 2, 3, 4, 5, 6], 3000, 5)).toBe(false);
    expect(trialVerdict([], 3000, 5)).toBe(false);
  });
  it("does not reorder its input", () => {
    const samples = [5, 1, 4, 2, 3];
    trialVerdict(samples, 3000, 5);
    expect(samples).toEqual([5, 1, 4, 2, 3]);
  });
});

describe("spec 004 run constants", () => {
  it("are NFR-1's and NFR-2's targets: 5 trials, a 60 s cut, Connected within 15 s, shown within 3 s", () => {
    expect(RECONNECT_TRIALS).toBe(5);
    expect(CUT_MS).toBe(60_000);
    expect(RECONNECTED_MAX_MS).toBe(15_000);
    expect(SYNCED_MAX_MS).toBe(3000);
  });
});
