// Assert the installed moonc meets the documented minimum: >= 1.0.0-rc3.
//
// The README and docs/publishing.md state the floor; this script makes CI fail
// when the toolchain resolves to an older compiler (including 0.10.x or earlier
// 1.0.0 prereleases).
import { execFileSync } from "node:child_process";

const rawOut = execFileSync("moon", ["version", "--all"], { encoding: "utf8" });
const line = rawOut
  .split(/\r?\n/)
  .map((l) => l.trim())
  .find((l) => l.startsWith("moonc "));
if (!line) {
  console.error("check-moonc-version: cannot find moonc in `moon version --all`");
  process.exit(1);
}
const raw = line.split(/\s+/)[1] ?? "";
const core = raw.replace(/^v/, "").split("+")[0];
const m = /^(\d+)\.(\d+)\.(\d+)(?:-(.+))?$/.exec(core);
if (!m) {
  console.error(`check-moonc-version: cannot parse moonc version ${raw}`);
  process.exit(1);
}
const major = Number(m[1]);
const minor = Number(m[2]);
const patch = Number(m[3]);
const pre = m[4] ?? null;
let ok = false;
if (major > 1 || (major === 1 && minor > 0) || (major === 1 && minor === 0 && patch > 0)) {
  ok = true;
} else if (major === 1 && minor === 0 && patch === 0) {
  if (pre === null) {
    ok = true;
  } else {
    const rc = /^rc[.-]?(\d+)/i.exec(pre);
    ok = rc !== null && Number(rc[1]) >= 3;
  }
}
if (!ok) {
  console.error(
    `check-moonc-version: moonc ${raw} is below the documented floor moonc >= 1.0.0-rc3`,
  );
  process.exit(1);
}
console.log(`moonc ${raw} meets the documented floor (>= 1.0.0-rc3)`);
