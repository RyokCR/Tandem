import { createHash } from "node:crypto";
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

// Spec 004's six client files as committed in 330d559, copied verbatim into test/spec004/ (005 plan
// D10): their git blob hashes (`git ls-tree 330d559 lib/`), so a copy changed by one byte fails.
const spec004Blobs: Record<string, string> = {
  "protocol.g.dart": "5e97042c21bf967b0c4e76db4a865de3f5227ce4",
  "room_client.dart": "8b6507592e3cc8fddfe82b4ae10b057516e254bf",
  "room_state.dart": "a7ccb6d01d360df495fca5bf9710d8f46ec45fab",
  "stroke_outbox.dart": "95cb106a6650eb563d98daecd37e7cb0aec7dcef",
  "strokes.dart": "7e304f5adeb56bcfc9878dd1c45f58a58176c6f3",
  "throttle.dart": "ed5daa9edd5f207788bbcae7a2e848aad7ca13d4",
};

/** Git's blob hash of [text]: SHA-1 of `blob <byte length>\0` and the bytes. */
function gitBlobHash(text: string): string {
  const bytes = Buffer.from(text, "utf8");
  return createHash("sha1").update(`blob ${bytes.length}\0`).update(bytes).digest("hex");
}

it("git blob hash: an empty blob and a one-byte change (005 D10)", () => {
  expect(gitBlobHash("")).toBe("e69de29bb2d1d6434b8b29ae775ad8c2e48c5391");
  expect(gitBlobHash("a\n")).toBe("78981922613b2afb6025042ff6bd878ac1994e85");
  expect(gitBlobHash("b\n")).not.toBe(gitBlobHash("a\n"));
});

it("test/spec004/ holds spec 004's six client files exactly as in 330d559 (005 FR-32, D10)", () => {
  for (const [name, blob] of Object.entries(spec004Blobs)) {
    expect(gitBlobHash(read(`test/spec004/${name}`)), name).toBe(blob);
  }
});
