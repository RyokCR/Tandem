import { defineConfig } from "vitest/config";
import { cloudflareTest } from "@cloudflare/vitest-plugin";

const workersTests = ["server/test/room.test.ts"];

export default defineConfig({
  test: {
    projects: [
      {
        plugins: [
          cloudflareTest({
            wrangler: { configPath: "./wrangler.jsonc" },
            miniflare: { bindings: { MEASURE_SECRET: "made-up-for-the-room-tests" } }, // spec 006 FR-18; never the real one (P11)
          }),
        ],
        test: { name: "workers", include: workersTests },
      },
      {
        test: {
          name: "node",
          include: ["**/*.test.{ts,mjs}"],
          exclude: [...workersTests, "**/node_modules/**"],
        },
      },
    ],
  },
});
