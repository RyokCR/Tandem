import { afterEach, describe, expect, it, vi } from "vitest";
import {
  CUT_MS,
  ERASER_CONTROL,
  JOIN_MAX_MS,
  RECONNECTED_MAX_MS,
  RECONNECT_TRIALS,
  STROKE_ERASER_CONTROL,
  SYNCED_MAX_MS,
  blockStrayEvents,
  formatBreakdown,
  fullRoomsProblem,
  gridCenter,
  gridStrokeMessages,
  joinBreakdown,
  lineLengthOf,
  matchByStroke,
  matchLatencies,
  measureCookie,
  measurementRoomProblem,
  median,
  parseLine,
  percentile,
  readFromStorage,
  savedJoinsVerdict,
  serpentineStrokeMessages,
  strokeMessages,
  trialVerdict,
  worstCaseRemovals,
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
  it("reads the spec 005 kinds: cut, cut-shown, and the status updated", () => {
    expect(parseLine("tandem:cut 1000.5 7")).toEqual({ kind: "cut", t: 1000.5, identity: 7 });
    expect(parseLine("tandem:cut-shown 1020.0 499")).toEqual({ kind: "cut-shown", t: 1020, identity: 499 });
    expect(parseLine("tandem:status 1300.0 updated")).toEqual({ kind: "status", t: 1300, status: "updated" });
  });
  it("ignores malformed spec 005 lines", () => {
    for (const s of ["tandem:cut 1", "tandem:cut 1 2 3", "tandem:cut 1 x", "tandem:cut 1 1.5", "tandem:cut 1 -1", "tandem:cut-shown 1", "tandem:cut-shown x 2", "tandem:cuts 1 2"]) {
      expect(parseLine(s)).toBeNull();
    }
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

// Spec 005 (plan D14).
const pairsOf = (flat) => Array.from({ length: flat.length / 2 }, (_, j) => [flat[2 * j], flat[2 * j + 1]]);
const pointsOf = (messages) => messages.flatMap((m) => JSON.parse(m).points ?? []);
// Distance from p to the segment a-b.
const toSegment = ([px, py], [ax, ay], [bx, by]) => {
  const dx = bx - ax, dy = by - ay;
  const l2 = dx * dx + dy * dy;
  const t = l2 === 0 ? 0 : Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / l2));
  return Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
};
const toLine = (p, ps) => (ps.length === 1 ? Math.hypot(p[0] - ps[0][0], p[1] - ps[0][1]) : Math.min(...ps.slice(1).map((q, k) => toSegment(p, ps[k], q))));
// Spec 003 FR-24, spec 005 Definitions: Medium hits within 12 px of the ink, so a line within 12 + width / 2.
const mediumCut = (width) => 12 + width / 2;

describe("ERASER_CONTROL and STROKE_ERASER_CONTROL (005 FR-25)", () => {
  it("are the centres of the 14th and 15th 40 px toolbar controls at the 8 px inset", () => {
    expect(ERASER_CONTROL).toEqual({ x: 8 + 13 * 40 + 20, y: 28 });
    expect(STROKE_ERASER_CONTROL).toEqual({ x: 8 + 14 * 40 + 20, y: 28 });
  });
});

describe("serpentineStrokeMessages (005 NFR-1, NFR-2)", () => {
  const parsed = (i) => serpentineStrokeMessages(i).map((m) => JSON.parse(m));
  const pairs = (i) => pairsOf(pointsOf(serpentineStrokeMessages(i)));

  it("is one start with the first point, points messages of at most 10 points, one end, 500 points", () => {
    for (const i of [0, 1, 2, 7, 499]) {
      const ms = parsed(i);
      expect(ms.length).toBe(52);
      expect(Object.keys(ms[0]).sort()).toEqual(["color", "points", "type", "width"]);
      expect(ms[0]).toMatchObject({ type: "start", color: i % 10, width: [2, 4, 8][i % 3] });
      expect(ms[0].points.length).toBe(2);
      expect(ms.at(-1)).toEqual({ type: "end" });
      for (const m of ms.slice(1, -1)) {
        expect(Object.keys(m).sort()).toEqual(["points", "type"]);
        expect(m.points.length % 2).toBe(0);
        expect(m.points.length).toBeGreaterThan(0);
        expect(m.points.length).toBeLessThanOrEqual(20);
      }
      expect(pairs(i).length).toBe(500);
    }
  });

  it("keeps every message within 1024 bytes and every point one-decimal, distinct from the previous, inside its 48 x 32 cell", () => {
    const bad = [];
    for (let i = 0; i < 500 && bad.length === 0; i++) {
      for (const m of serpentineStrokeMessages(i)) if (new TextEncoder().encode(m).length > 1024) bad.push(`stroke ${i}: a message over 1024 bytes`);
      const c = gridCenter(i);
      const ps = pairs(i);
      ps.forEach(([x, y], j) => {
        if (Math.round(x * 10) / 10 !== x || Math.round(y * 10) / 10 !== y) bad.push(`stroke ${i} point ${j}: not one decimal`);
        if (x < c.x - 24 || x > c.x + 24 || y < c.y - 16 || y > c.y + 16) bad.push(`stroke ${i} point ${j}: outside its cell`);
        if (j > 0 && x === ps[j - 1][0] && y === ps[j - 1][1]) bad.push(`stroke ${i} point ${j}: repeated`);
      });
    }
    expect(bad).toEqual([]);
  });

  it("is five horizontal passes 44 px long at y - 8, - 4, 0, 4, 8 joined by half-circles of radius 2: about 245 px of line", () => {
    for (const i of [0, 1, 2, 260]) {
      const c = gridCenter(i);
      const ps = pairs(i);
      for (const dy of [-8, -4, 0, 4, 8]) {
        const pass = ps.filter(([, y]) => Math.abs(y - (c.y + dy)) < 0.06);
        const xs = pass.map(([x]) => x);
        expect(Math.min(...xs)).toBeLessThanOrEqual(c.x - 21.5);
        expect(Math.max(...xs)).toBeGreaterThanOrEqual(c.x + 21.5);
      }
      expect(Math.min(...ps.map(([x]) => x))).toBeGreaterThanOrEqual(c.x - 24.05);
      expect(Math.max(...ps.map(([x]) => x))).toBeLessThanOrEqual(c.x + 24.05);
      const length = lineLengthOf(ps.flat());
      expect(length).toBeGreaterThan(240);
      expect(length).toBeLessThan(250);
    }
  });

  it("for every width, a Medium press at the centre is within cutting distance of its line, leaves at least 6 runs farther than it (2 pieces or more) and is farther than cutting distance from every other stroke", () => {
    const lines = Array.from({ length: 500 }, (_, i) => pairs(i));
    const bad = [];
    let nearest = Infinity;
    for (let i = 0; i < 500 && bad.length === 0; i++) {
      const c = gridCenter(i);
      const p = [c.x, c.y];
      const cut = mediumCut([2, 4, 8][i % 3]);
      if (toLine(p, lines[i]) > cut) bad.push(`stroke ${i}: its line is beyond cutting distance`);
      let runs = 0;
      lines[i].forEach((q, j) => {
        const far = Math.hypot(q[0] - c.x, q[1] - c.y) > cut;
        const wasFar = j > 0 && Math.hypot(lines[i][j - 1][0] - c.x, lines[i][j - 1][1] - c.y) > cut;
        if (far && !wasFar) runs++;
      });
      if (runs < 6) bad.push(`stroke ${i}: ${runs} runs of its line beyond cutting distance, expected at least 6`);
      const col = i % 25, row = Math.floor(i / 25);
      for (let r = row - 1; r <= row + 1; r++) {
        for (let k = col - 1; k <= col + 1; k++) {
          const j = r * 25 + k;
          if (r < 0 || r >= 20 || k < 0 || k >= 25 || j === i) continue;
          const d = toLine(p, lines[j]);
          nearest = Math.min(nearest, d);
          if (d <= mediumCut([2, 4, 8][j % 3])) bad.push(`stroke ${i}: stroke ${j}'s line is ${d.toFixed(1)} px from the centre`);
        }
      }
    }
    expect(bad).toEqual([]);
    expect(nearest).toBeGreaterThan(16);
  });

  it("uses the colors 0..9 and the widths 2, 4, 8 in turn, the same for the same stroke and different between strokes", () => {
    const starts = Array.from({ length: 500 }, (_, i) => parsed(i)[0]);
    expect([...new Set(starts.map((m) => m.color))].sort((x, y) => x - y)).toEqual([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
    expect(starts.slice(0, 6).map((m) => m.width)).toEqual([2, 4, 8, 2, 4, 8]);
    expect(serpentineStrokeMessages(5)).toEqual(serpentineStrokeMessages(5));
    expect(serpentineStrokeMessages(5)).not.toEqual(serpentineStrokeMessages(6));
  });
});

describe("lineLengthOf (005 FR-31, plan D3, D14)", () => {
  it("adds sqrt(dx * dx + dy * dy) segment by segment from 0", () => {
    expect(lineLengthOf([])).toBe(0);
    expect(lineLengthOf([5, 5])).toBe(0);
    expect(lineLengthOf([0, 0, 3, 4])).toBe(5);
    expect(lineLengthOf([0, 0, 3, 4, 3, 4, 3, 0])).toBe(9);
    expect(lineLengthOf([0, 0, 0.1, 0.2])).toBe(Math.sqrt(0.1 * 0.1 + 0.2 * 0.2));
  });
  it("keeps every seeded stroke within 10,000 px: spec 002's shape, the spiral grid, the serpentine grid", () => {
    let longest = 0;
    for (let i = 0; i < 500; i++) {
      for (const messages of [strokeMessages(i, 500), gridStrokeMessages(i), serpentineStrokeMessages(i)]) {
        longest = Math.max(longest, lineLengthOf(pointsOf(messages)));
      }
    }
    expect(longest).toBeLessThanOrEqual(10_000);
    expect(longest).toBeGreaterThan(1000); // spec 002's shape is the long one
  });
});

describe("worstCaseRemovals (005 FR-23, worst case)", () => {
  const BASE64URL = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  // The erased stretches of a "<s>:<d>" entry (plan Protocol).
  const stretches = (entry) => {
    const [s, d] = entry.split(":");
    const out = [];
    [...d].forEach((ch, k) => {
      for (let b = 0; b < 6; b++) if (BASE64URL.indexOf(ch) & (32 >> b)) out.push(Number(s) + 6 * k + b);
    });
    return out;
  };
  const ids = Array.from({ length: 500 }, (_, i) => i);

  it("removes every odd stretch of each stroke, leaving 500 pieces, as one canonical entry of 169 characters", () => {
    const entry = `1:${"q".repeat(166)}o`;
    expect(entry.length).toBe(169);
    expect(stretches(entry)).toEqual(Array.from({ length: 500 }, (_, k) => 2 * k + 1));
    for (const m of worstCaseRemovals(ids)) for (const p of JSON.parse(m).parts) expect(p).toBe(entry);
  });
  it("names every identity once, in order, 5 per erase message, each within 1024 bytes", () => {
    const ms = worstCaseRemovals(ids);
    expect(ms.length).toBe(100);
    for (const m of ms) {
      expect(new TextEncoder().encode(m).length).toBeLessThanOrEqual(1024);
      const parsed = JSON.parse(m);
      expect(Object.keys(parsed).sort()).toEqual(["parts", "strokes", "type"]);
      expect(parsed.type).toBe("erase");
      expect(parsed.strokes.length).toBe(5);
      expect(parsed.parts.length).toBe(5);
    }
    expect(ms.flatMap((m) => JSON.parse(m).strokes)).toEqual(ids);
    expect(worstCaseRemovals([7, 3, 9]).map((m) => JSON.parse(m).strokes)).toEqual([[7, 3, 9]]);
  });
});

describe("measureCookie (006 FR-18, D12)", () => {
  it("is the cookie the server looks for, and null without a secret", () => {
    expect(measureCookie("Made-up_1")).toBe("measure=Made-up_1");
    expect(measureCookie(undefined)).toBeNull();
    expect(measureCookie("")).toBeNull();
  });
  it("refuses a value a cookie can't carry as it is, without showing it", () => {
    for (const bad of ["made up", "made;up", "made-up\n", "made\u00fcp", '"made-up"', "a".repeat(1025)]) {
      let message = null;
      try {
        measureCookie(bad);
      } catch (e) {
        message = e.message;
      }
      expect(message, JSON.stringify(bad)).toMatch(/^MEASURE_SECRET /);
      expect(message).not.toContain(bad.trim());
    }
  });
});

// Spec 006 G7: the tool's reaction to a room that is not a measurement room, or that ended during the measurement.
describe("measurementRoomProblem (006 FR-18, G7)", () => {
  const join = (life = 7, measure = true) => ({ type: "welcome", color: 0, life, measure });
  it("is null while every join found the measurement room the first one started", () => {
    expect(measurementRoomProblem([join()])).toBeNull();
    expect(measurementRoomProblem([join(0), join(0), join(0)])).toBeNull();
  });
  it("names the join whose welcome lacks measure: the first one, or a later one", () => {
    const { measure, ...ordinary } = join();
    expect(measurementRoomProblem([ordinary])).toMatch(/join 1 .*not a measurement room/);
    expect(measurementRoomProblem([join(), ordinary, join()])).toMatch(/join 2 .*not a measurement room/);
    expect(measurementRoomProblem([join(7, false)])).toMatch(/join 1 .*not a measurement room/);
  });
  it("names the later join that shows another life, even when the last one shows the first life again", () => {
    expect(measurementRoomProblem([join(), join(), join(8)])).toMatch(/join 3 .*another room life/);
    expect(measurementRoomProblem([join(0), join(8), join(0)])).toMatch(/join 2 .*another room life/);
  });
  it("names the rejoin that found the room gone", () => {
    expect(measurementRoomProblem([join(), null])).toMatch(/join 2 .*no welcome/);
    expect(measurementRoomProblem([join(), null, join()])).toMatch(/join 2 .*no welcome/);
  });
  it("is a problem when nobody joined", () => {
    expect(measurementRoomProblem([])).toMatch(/no join/);
  });
});

describe("readFromStorage (006 NFR-1, the evidence for each join)", () => {
  it("holds when the join's wake is not the one before the room emptied or the deploy", () => {
    expect(readFromStorage(5, 6)).toBe(true);
    expect(readFromStorage(6, 5)).toBe(true);
  });
  it("does not hold when the wake is the same: the board was still in memory", () => {
    expect(readFromStorage(5, 5)).toBe(false);
  });
  it("does not hold when either wake is missing", () => {
    expect(readFromStorage(undefined, 5)).toBe(false);
    expect(readFromStorage(5, undefined)).toBe(false);
    expect(readFromStorage(null, 5)).toBe(false);
    expect(readFromStorage(undefined, undefined)).toBe(false);
  });
});

describe("savedJoinsVerdict (006 NFR-1)", () => {
  // Five joins, each after the one before: wakes 1, 2, 3...
  const joins = (...ms) => ms.map((t, i) => ({ ms: t, before: i, wake: i + 1 }));
  it("is the median of 5 joins, within 10 s, the limit included", () => {
    expect(savedJoinsVerdict(joins(9000, 1000, 10_000, 20_000, 30_000))).toEqual({ counted: 5, median: 10_000, ok: true });
    expect(savedJoinsVerdict(joins(9000, 1000, 10_001, 20_000, 30_000))).toEqual({ counted: 5, median: 10_001, ok: false });
  });
  it("leaves out a join without its evidence, and fails with fewer than 5 that count", () => {
    const five = joins(1000, 2000, 3000, 4000, 5000);
    five[0] = { ...five[0], wake: five[0].before };
    expect(savedJoinsVerdict(five)).toEqual({ counted: 4, median: 3500, ok: false });
    expect(savedJoinsVerdict(joins(1000, 2000, 3000, 4000))).toEqual({ counted: 4, median: 2500, ok: false });
    expect(savedJoinsVerdict([])).toEqual({ counted: 0, median: Infinity, ok: false });
  });
  it("counts a join that read the board but never showed it as Infinity", () => {
    expect(savedJoinsVerdict(joins(1000, Infinity, 2000, Infinity, 3000))).toEqual({ counted: 5, median: 3000, ok: true });
    expect(savedJoinsVerdict(joins(1000, Infinity, 2000, Infinity, Infinity))).toEqual({ counted: 5, median: Infinity, ok: false });
  });
});

// Spec 006 D13: what --full-before recorded, read after the upload; a skip is not asked about here.
describe("fullRoomsProblem (006 NFR-1 (b); tasks, Open question 2 (a))", () => {
  const rooms = [1, 2, 3, 4, 5].map((wake) => ({ id: `room-${wake}`, wake }));
  it("is null for five full rooms drawn on another version", () => {
    expect(fullRoomsProblem({ version: "100-1", rooms }, "200-1")).toBeNull();
  });
  it("gives the reason of a drawing that failed or did not finish, whatever else was recorded", () => {
    expect(fullRoomsProblem({ version: "100-1", rooms, reason: "the drawing did not finish" }, "200-1")).toContain("the drawing did not finish");
  });
  it("is a problem when the version is the one running now: no deploy in between", () => {
    expect(fullRoomsProblem({ version: "200-1", rooms }, "200-1")).toContain("no deploy in between");
  });
  it("is a problem with fewer than 5 rooms, or a record that says nothing", () => {
    expect(fullRoomsProblem({ version: "100-1", rooms: rooms.slice(1) }, "200-1")).toContain("4 rooms");
    expect(fullRoomsProblem({}, "200-1")).toBeTruthy();
  });
});

// The real pointer's events in the tool's windows (002 plan D11, 2027-01-01).
describe("blockStrayEvents (002 D11)", () => {
  // The filter goes in first, then the app's listeners, as in a page; what the app gets.
  const page = () => {
    const log = vi.spyOn(console, "log").mockImplementation(() => {});
    const target = new EventTarget();
    blockStrayEvents("stray!", target);
    const app = [];
    for (const type of ["pointerdown", "pointermove", "pointerleave", "pointerup", "pointercancel"]) {
      target.addEventListener(type, (e) => app.push(`${type.slice(7)} ${e.buttons}`), true);
    }
    const send = (...events) => {
      app.length = 0;
      for (const e of events) {
        const [type, buttons] = e.split(" ");
        target.dispatchEvent(Object.assign(new Event(`pointer${type}`), { buttons: Number(buttons) }));
      }
      return [...app];
    };
    return { send, target, blocked: () => log.mock.calls };
  };
  afterEach(() => vi.restoreAllMocks());

  it("stops and counts a move or a leave without the primary button between the press and the release", () => {
    const { send, blocked } = page();
    expect(send("down 1", "move 0", "move 1", "leave 0", "move 2", "up 0")).toEqual(["down 1", "move 1", "up 0"]);
    expect(blocked()).toEqual([["stray!"], ["stray!"], ["stray!"]]);
  });
  it("lets everything else through, uncounted: with the button held, and before the press and after the release", () => {
    const { send, blocked } = page();
    const all = ["move 0", "leave 0", "down 1", "move 1", "move 3", "leave 1", "up 0", "move 0", "leave 0"];
    expect(send(...all)).toEqual(all);
    expect(blocked()).toEqual([]);
  });
  it("works the same way in a second press", () => {
    const { send, blocked } = page();
    send("down 1", "move 0", "up 0");
    expect(send("move 0", "down 1", "move 0", "move 1", "up 0", "move 0")).toEqual(["move 0", "down 1", "move 1", "up 0", "move 0"]);
    expect(blocked().length).toBe(2);
  });
  it("does not stay on: a cancel ends the press, and after a release never seen the next one does", () => {
    const { send, blocked } = page();
    expect(send("down 1", "cancel 0", "move 0")).toEqual(["down 1", "cancel 0", "move 0"]);
    expect(send("down 1", "down 1", "up 0", "move 0")).toEqual(["down 1", "down 1", "up 0", "move 0"]);
    expect(blocked()).toEqual([]);
  });
  it("is only for the primary button: a press of another one stops nothing", () => {
    const { send, blocked } = page();
    expect(send("down 2", "move 0", "move 2")).toEqual(["down 2", "move 0", "move 2"]);
    expect(blocked()).toEqual([]);
  });
  it("listens in the capture phase, so that it comes before the app's own elements", () => {
    const target = new EventTarget();
    const add = vi.spyOn(target, "addEventListener");
    blockStrayEvents("stray!", target);
    expect(add.mock.calls.length).toBeGreaterThan(0);
    for (const [type, , capture] of add.mock.calls) expect(capture, type).toBe(true);
  });
});
