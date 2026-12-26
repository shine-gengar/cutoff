// Timing-regression gate: compares the engine benchmark suite on HEAD against
// a base commit, on the same machine and in the same run, so machine speed
// cancels out. A benchmark whose best-of-N mean is more than `--tolerance`
// (default 15%) slower on HEAD than on the base fails the gate.
//
// Usage:
//   node scripts/bench-gate.mjs [--base <git-ref>] [--tolerance 0.15] [--rounds 2]
//
// The base tree is checked out into a temporary git worktree; it is removed
// afterwards. Only benchmarks present in both trees are compared (a new or
// removed benchmark is reported but does not fail the gate).

import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = dirname(here);

function arg(name, fallback) {
  const i = process.argv.indexOf(name);
  return i >= 0 && i + 1 < process.argv.length ? process.argv[i + 1] : fallback;
}

const base = arg("--base", "origin/main");
const tolerance = Number(arg("--tolerance", "0.15"));
const rounds = Math.max(1, Number(arg("--rounds", "2")));

// Machine-independent open + first-edit gate: before 0.3.44 `new_sheet` zeroed
// six dense n-cell columns, and the first edit on the last row of a 400 x 250
// sheet must not copy those columns either. Dividing by one
// `Array::make(100000, 0)` allocation cancels machine speed; opening the sheet
// and editing its last row should stay under 20 such allocations (measured
// ~11.6 at 0.3.50; the old open-only ratio had ~40x headroom and caught
// nothing).
const OPEN_EDIT_BENCH = "open and first edit the last row of a 400 x 250 sheet";
const ALLOC_BENCH = "allocate 100000 Int32";
const OPEN_EDIT_ALLOC_RATIO_MAX = 20;
const CALIBRATION_PREFIX = "allocate 100000 ";

function git(args, cwd = repo) {
  const r = spawnSync("git", args, { cwd, encoding: "utf8" });
  if (r.status !== 0) {
    throw new Error(`git ${args.join(" ")} failed: ${r.stderr || r.stdout}`);
  }
  return r.stdout;
}

function parseBench(output) {
  const lines = output.split(/\r?\n/);
  const out = new Map();
  for (let i = 0; i < lines.length; i++) {
    const header = lines[i];
    if (!header.includes("bench:") || !header.startsWith("[")) continue;
    const name = /bench: (.*)"\) ok/.exec(header)?.[1] ?? header;
    for (let j = i + 1; j < Math.min(lines.length, i + 4); j++) {
      const m = /^\s*([0-9.]+)\s*(ns|µs|μs|us|ms)\s*±/.exec(lines[j]);
      if (!m) continue;
      const scale = m[2] === "ns" ? 1 : m[2] === "ms" ? 1e6 : 1e3;
      out.set(name, Number(m[1]) * scale);
      break;
    }
  }
  return out;
}

function runBench(cwd) {
  const r = spawnSync("moon", ["bench", "cutoff", "--target", "wasm-gc"], {
    cwd,
    encoding: "utf8",
    timeout: 600000,
    env: { ...process.env, NO_COLOR: "1" },
  });
  if (r.status !== 0) {
    throw new Error(`moon bench failed in ${cwd}:\n${r.stdout}\n${r.stderr}`);
  }
  return parseBench(r.stdout);
}

const baseDir = mkdtempSync(join(tmpdir(), "cutoff-bench-base-"));
let cleanupDone = false;
function cleanup() {
  if (cleanupDone) return;
  cleanupDone = true;
  try {
    git(["worktree", "remove", "--force", baseDir]);
  } catch {
    // best effort; the temp dir is outside the repo
  }
  try {
    rmSync(baseDir, { recursive: true, force: true });
  } catch {
    // ignore
  }
}

function changedCutoffFiles(ref) {
  const r = spawnSync("git", ["diff", "--name-only", ref, "--", "cutoff/"], {
    cwd: repo,
    encoding: "utf8",
  });
  if (r.status !== 0) return null;
  // Only engine sources (and the benchmark file itself) matter for timing:
  // a version-string bump in api.mbt or a generated .mbti must not trigger the
  // gate, and neither should a pure test change.
  return r.stdout
    .split(/\r?\n/)
    .filter(Boolean)
    .filter(
      (f) => f.endsWith(".mbt") && f !== "cutoff/api.mbt" && !f.endsWith("_test.mbt"),
    );
}

const changed = changedCutoffFiles(base);
if (changed && changed.length === 0) {
  console.log(`bench-gate: no files under cutoff/ changed since ${base}; skipping`);
  process.exit(0);
}

try {
  console.log(`bench-gate: base=${base} tolerance=${(tolerance * 100).toFixed(0)}% rounds=${rounds}`);
  git(["worktree", "add", "--detach", baseDir, base]);
  // One unmeasured run first. The first full suite after an idle spell runs the
  // opening benchmarks ~1.5x faster than the run right after it on this class
  // of machine (warm-up / background scan), and with alternating rounds that
  // single cold run always belonged to whichever tree went first (base). Warm
  // the machine up first so every measured run starts from the same state.
  runBench(repo);
  const bestBase = new Map();
  const bestHead = new Map();
  const merge = (target, measure) => {
    for (const [k, v] of measure) {
      if (!target.has(k) || v < target.get(k)) target.set(k, v);
    }
  };
  for (let r = 0; r < rounds; r++) {
    if (r % 2 === 0) {
      merge(bestBase, runBench(baseDir));
      merge(bestHead, runBench(repo));
    } else {
      merge(bestHead, runBench(repo));
      merge(bestBase, runBench(baseDir));
    }
  }
  const names = [...bestBase.keys()].filter((k) => bestHead.has(k));
  let regressions = 0;
  const fmt = (ns) =>
    ns >= 1e6 ? `${(ns / 1e6).toFixed(2)} ms` : ns >= 1e3 ? `${(ns / 1e3).toFixed(2)} µs` : `${ns.toFixed(1)} ns`;
  for (const name of names.sort()) {
    if (name === OPEN_EDIT_BENCH || name.startsWith(CALIBRATION_PREFIX)) continue;
    const b = bestBase.get(name);
    const h = bestHead.get(name);
    const ratio = h / b;
    const bad = ratio > 1 + tolerance;
    if (bad) regressions++;
    console.log(
      `${bad ? "FAIL" : "ok  "} ${(ratio * 100).toFixed(0).padStart(4)}%  base=${fmt(b).padEnd(11)} head=${fmt(h).padEnd(11)} ${name}`,
    );
  }
  const openHead = bestHead.get(OPEN_EDIT_BENCH);
  const allocHead = bestHead.get(ALLOC_BENCH);
  if (openHead !== undefined && allocHead !== undefined) {
    const baseOpen = bestBase.get(OPEN_EDIT_BENCH);
    const baseAlloc = bestBase.get(ALLOC_BENCH);
    const baseTxt =
      baseOpen !== undefined && baseAlloc !== undefined
        ? (baseOpen / baseAlloc).toFixed(3)
        : "n/a";
    const ratio = openHead / allocHead;
    const ok = ratio <= OPEN_EDIT_ALLOC_RATIO_MAX;
    if (!ok) regressions++;
    console.log(
      `${ok ? "ok  " : "FAIL"} open+first-edit/alloc ratio base=${baseTxt} head=${ratio.toFixed(3)} limit=${OPEN_EDIT_ALLOC_RATIO_MAX}  (${fmt(openHead)} / ${fmt(allocHead)}; machine-independent)`,
    );
  } else {
    regressions++;
    console.log(
      `FAIL open+first-edit/alloc ratio missing benchmark (${!openHead ? OPEN_EDIT_BENCH : ALLOC_BENCH} absent)`,
    );
  }
  const added = [...bestHead.keys()].filter((k) => !bestBase.has(k));
  for (const name of added.sort()) {
    if (name.startsWith(CALIBRATION_PREFIX)) continue;
    console.log(`new   ${fmt(bestHead.get(name)).padEnd(11)} ${name}`);
  }
  console.log(regressions === 0 ? "GATE: ok - no benchmark regressed past tolerance" : `GATE: ${regressions} regression(s)`);
  process.exitCode = regressions === 0 ? 0 : 1;
} finally {
  cleanup();
}
