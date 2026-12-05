import { readFileSync } from "node:fs";
import { expect, it } from "vitest";
// @ts-expect-error: gen.mjs is plain JavaScript without type declarations.
import { generate } from "../../protocol/gen.mjs";
// @ts-expect-error: culori ships no type declarations.
import { differenceCiede2000, wcagContrast } from "culori";

// Paths are relative to the repo root, where `npm test` runs. A Windows checkout may have CRLF.
const read = (path: string) => readFileSync(path, "utf8").replace(/\r\n/g, "\n");

// Colors in lib/colors.dart: `const name = Color(0xAARRGGBB);` and `const cursorColors = [Color(0x...), ...];`.
function readColors() {
  const src = read("lib/colors.dart");
  const hex = (argb: string) => {
    expect(argb.slice(0, 2).toUpperCase(), `0x${argb} must be opaque`).toBe("FF");
    return `#${argb.slice(2)}`;
  };
  const named = (name: string) => {
    const m = src.match(new RegExp(`const ${name} = Color\\(0x([0-9A-Fa-f]{8})\\);`));
    expect(m, `${name} not found in lib/colors.dart`).not.toBeNull();
    return hex(m![1]);
  };
  const list = src.match(/const cursorColors = \[([^\]]*)\];/);
  expect(list, "cursorColors not found in lib/colors.dart").not.toBeNull();
  const cursors = [...list![1].matchAll(/Color\(0x([0-9A-Fa-f]{8})\)/g)].map((m) => hex(m[1]));
  return {
    board: named("boardBackground"),
    statusFg: named("statusForeground"),
    statusBg: named("statusBackground"),
    cursors,
  };
}

it("palette in lib/colors.dart meets the color rules (FR-10, FR-23, NFR-3)", () => {
  const { board, statusFg, statusBg, cursors } = readColors();
  expect(cursors).toHaveLength(10);
  expect(new Set(cursors.map((c) => c.toUpperCase())).size).toBe(10);
  for (const c of cursors) {
    expect(wcagContrast(c, board), `${c} vs board ${board}`).toBeGreaterThanOrEqual(3);
  }
  const deltaE = differenceCiede2000();
  for (let i = 0; i < cursors.length; i++) {
    for (let j = i + 1; j < cursors.length; j++) {
      expect(deltaE(cursors[i], cursors[j]), `ΔE00 ${cursors[i]} vs ${cursors[j]}`).toBeGreaterThanOrEqual(15);
    }
  }
  expect(wcagContrast(statusFg, statusBg), "status text").toBeGreaterThanOrEqual(4.5);
});

// Spec 002 plan D8: the toolbar is boardBackground; rings, the focus outline and the width lines are
// statusForeground; the check mark on a selected color is boardBackground (white). The widget tests check
// that those are the colors painted; this checks their contrast.
it("stroke controls' marks and focus outline meet 3:1 (spec 002 NFR-3, D8)", () => {
  const { board, statusFg, cursors } = readColors();
  expect(wcagContrast(statusFg, board), "rings, focus outline, width lines on the toolbar").toBeGreaterThanOrEqual(3);
  for (const c of cursors) {
    expect(wcagContrast(board, c), `white check mark on ${c}`).toBeGreaterThanOrEqual(3);
  }
});

it("generated protocol code matches protocol/messages.schema.json (run `npm run gen`)", async () => {
  const { dart, ts } = await generate();
  expect(read("lib/protocol.g.dart")).toBe(dart);
  expect(read("server/src/protocol.ts")).toBe(ts);
});
