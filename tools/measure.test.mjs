import { describe, expect, it } from "vitest";
import { matchLatencies, median, parseLine, percentile } from "./measure.mjs";

describe("parseLine", () => {
  it("reads the three tandem: kinds", () => {
    expect(parseLine("tandem:sent 1000.5 100.0 200.5")).toEqual({ kind: "sent", t: 1000.5, x: 100, y: 200.5 });
    expect(parseLine("tandem:shown 1010.0 100.0 200.5")).toEqual({ kind: "shown", t: 1010, x: 100, y: 200.5 });
    expect(parseLine("tandem:status 900.2 connected")).toEqual({ kind: "status", t: 900.2, status: "connected" });
  });
  it("ignores every other console line", () => {
    for (const s of ["hello", "tandem:other 1 2 3", "tandem:sent 1 2", "tandem:sent a 2 3", "xtandem:sent 1 2 3"]) {
      expect(parseLine(s)).toBeNull();
    }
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
