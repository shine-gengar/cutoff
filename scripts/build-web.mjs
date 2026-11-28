// Builds the MoonBit packages for the JS target and copies the emitted ESM
// modules into web/vendor, so the page runs without a bundler.
//
//   webui.js  -> web/vendor/ui.mjs     (the page: DOM, rendering, events)
//   cutoff.js -> web/vendor/cutoff.mjs (the engine API, used by scripts/bench.mjs)
//
// Usage: node scripts/build-web.mjs

import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const buildDir = join(root, "_build", "js", "release", "build");
const vendorDir = join(root, "web", "vendor");

const targets = [
  { from: join(buildDir, "cutoff", "cutoff.js"), to: join(vendorDir, "cutoff.mjs") },
  { from: join(buildDir, "webui", "webui.js"), to: join(vendorDir, "ui.mjs") },
];

function moonBinary() {
  const override = process.env.MOON;
  if (override) return override;
  const local = join(homedir(), ".moon", "bin", process.platform === "win32" ? "moon.exe" : "moon");
  return existsSync(local) ? local : "moon";
}

const moon = moonBinary();
console.log(`[build] ${moon} build --target js --release`);
const build = spawnSync(moon, ["build", "--target", "js", "--release"], {
  cwd: root,
  stdio: "inherit",
});
if (build.status !== 0) {
  console.error("[build] moon build failed");
  process.exit(build.status ?? 1);
}

mkdirSync(vendorDir, { recursive: true });
for (const t of targets) {
  if (!existsSync(t.from)) {
    console.error(`[build] artifact not found: ${t.from}`);
    process.exit(1);
  }
  copyFileSync(t.from, t.to);
  const kb = (statSync(t.to).size / 1024).toFixed(1);
  console.log(`[build] wrote ${t.to.replace(root, ".")} (${kb} kB)`);
}
console.log("[build] next: node scripts/serve.mjs");
