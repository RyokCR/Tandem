import { expect, it } from "vitest";
import { addLength, type TabLog } from "../src/logic";
import { decodeKept, encodeRecord, encodeRoom, encodeStroke, encodeVisit, type Kept } from "../src/saved";

// Spec 006 F12, D16: what reading and encoding the largest board cost. It prints and never judges the time:
// this is Node's V8 on whatever machine runs it, not Cloudflare. The probe saw about 410 ms of CPU succeed there.
const RUNS = 5;
const NOW = Date.UTC(2026, 11, 30);

const median = (ms: number[]) => [...ms].sort((a, b) => a - b)[Math.floor(ms.length / 2)];
const timed = (f: () => void) => {
  const t = performance.now();
  f();
  return performance.now() - t;
};
// Storage gives new, flat strings; those just put together are not.
const fresh = (s: string) => new TextDecoder().decode(new TextEncoder().encode(s));

it("the CPU time of a worst-case reading and catch-up (F12)", { timeout: 120_000 }, () => {
  const id = (n: number) => NOW * 1000 + n;
  const strokes = Array.from({ length: 500 }, (_, n) => {
    // 500 points, under 10,000 px of line, with the decimals of a zoomed screen.
    const points = Array.from({ length: 500 }, (_, i) => [1000.25 + n + i * 1.5, 2000.75 + (i % 2) * 12.5]).flat();
    return {
      json: JSON.stringify({ type: "start", stroke: id(n), color: n % 10, width: 4, points }),
      length: addLength(0, points[0], points[1], points.slice(2)),
      runs: Array.from({ length: 1000 }, (_, i) => i + 1), // every other stretch erased: 500 pieces
    };
  });
  const records = Array.from({ length: 210 }, (_, t): [string, TabLog] => [
    String(t).padStart(22, "k"),
    { first: 0, answers: Array.from({ length: 1000 }, (_, i) => id(t * 1000 + i)), cut: { stroke: id(t), count: 500 }, left: NOW, restart: false },
  ]);

  let values: [string, string][] = [];
  const encodeAll = () => {
    values = [
      ["room", encodeRoom(1, "dev")],
      ["visit", encodeVisit(true, NOW)],
      ...strokes.map((s, n): [string, string] => [`s${id(n)}`, encodeStroke(s)]),
      ...records.map(([t, l]): [string, string] => [`t${t}`, encodeRecord(l, () => true)]),
    ];
    for (const [, v] of values) v.charCodeAt(0); // makes V8 put each string together now
  };
  const encoding = Array.from({ length: RUNS }, () => timed(encodeAll));

  let kept: Kept | string = "";
  const reading = Array.from({ length: RUNS }, () => {
    const entries = values.map(([k, v]): [string, string] => [fresh(k), fresh(v)]);
    return timed(() => (kept = decodeKept(entries)));
  });

  const k = kept as unknown as Kept;
  expect([k.strokes.size, k.records.size]).toEqual([500, 210]);
  expect(k.strokes.get(id(499))).toMatchObject(strokes[499]);
  const mb = values.reduce((n, [, v]) => n + v.length, 0) / 1e6;
  const list = (ms: number[]) => ms.map((n) => n.toFixed(1)).join(", ");
  console.log(
    `worst case, ${values.length} values, ${mb.toFixed(2)} MB, median of ${RUNS}: ` +
      `decodeKept ${median(reading).toFixed(1)} ms (${list(reading)}); full catch-up's encoding ${median(encoding).toFixed(1)} ms (${list(encoding)})`,
  );
});
