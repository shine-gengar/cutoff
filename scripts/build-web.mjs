// Builds the MoonBit engine for the JS target and copies the emitted ESM module
// into web/vendor so the page can import it without a bundler.
//
// Usage: node scripts/build-web.mjs

import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const artifact = join(root, "_build", "js", "release", "build", "cutoff", "cutoff.js");
const vendorDir = join(root, "web", "vendor");
const target = join(vendorDir, "cutoff.mjs");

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

if (!existsSync(artifact)) {
  console.error(`[build] artifact not found: ${artifact}`);
  process.exit(1);
}

mkdirSync(vendorDir, { recursive: true });
copyFileSync(artifact, target);
const kb = (statSync(target).size / 1024).toFixed(1);
console.log(`[build] wrote web/vendor/cutoff.mjs (${kb} kB)`);
console.log("[build] next: node scripts/serve.mjs");
