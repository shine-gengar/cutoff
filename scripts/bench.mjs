// Reproducible benchmark for the engine, driven through the same public API the
// browser uses. Numbers printed here are the ones quoted in the README.
//
// Usage: node scripts/bench.mjs
//
// Prerequisite: node scripts/build-web.mjs

import { pathToFileURL } from "node:url";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const { cutoff_api: api } = await import(pathToFileURL(join(root, "web", "vendor", "cutoff.mjs")).href);

const TS = "\t";
const call = (...f) => JSON.parse(api(f.join(TS)));

const now = () => Number(process.hrtime.bigint()) / 1e6;

function median(xs) {
  const s = [...xs].sort((a, b) => a - b);
  const m = Math.floor(s.length / 2);
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
}

function fmt(ms) {
  return ms < 1 ? `${(ms * 1000).toFixed(0)}µs` : `${ms.toFixed(2)}ms`;
}

// The counts below are deterministic; the timings are not. `--check` compares
// the counts against what this file records, so a change that widens the
// affected set or recomputes cells it used to skip fails here instead of being
// noticed months later in a README table.
const CHECK = process.argv.includes("--check");
const facts = {};

console.log("Cutoff engine benchmark\n");

/* ---------------------------------------------------------------- invoice */
{
  const demo = call("demo", "invoice");
  const edits = [
    [1, 1, "40"],
    [2, 2, "9.9"],
    [1, 2, "1"],
  ];
  const inc = edits.map(([c, r, t]) => {
    const t0 = now();
    const rep = call("set", c, r, t);
    return { ms: now() - t0, rep };
  });
  const t1 = now();
  const full = call("full");
  const fullMs = now() - t1;
  console.log(`invoice (12 × 14, ${demo.cells.length} populated cells, ${demo.report.recomputed} formulas)`);
  console.log(`  inline edit  : ${inc.map((i) => fmt(i.ms)).join("  ")}  → recomputed ${inc.map((i) => i.rep.recomputed).join("/")}`);
  console.log(`  full recompute: ${fmt(fullMs)}  → recomputed ${full.recomputed}`);
  facts.invoice = [demo.cells.length, demo.report.recomputed, inc.map((i) => i.rep.recomputed).join("/"), full.recomputed].join("|");
}

/* ---------------------------------------------------------------- cutoff */
{
  call("demo", "chain");
  const rep = call("set", 0, 0, "1234");
  console.log("\ncutoff chain (B1 = A1-A1+5, then C1..J1 = prev+1)");
  console.log(
    `  edit A1 → visited ${rep.visited}, recomputed ${rep.recomputed}, skipped ${rep.skipped}, changed ${rep.changed}`,
  );
  const whys = rep.nodes.map((n) => `${n.cell}:${n.why}`).join(" ");
  console.log(`  trace     : ${whys}`);
  facts.chain = [rep.visited, rep.recomputed, rep.skipped, rep.changed].join("|");
}

/* ---------------------------------------------------------------- 100k */
{
  const t0 = now();
  const demo = call("demo", "grid");
  const buildMs = now() - t0;
  console.log(`\ngrid (${demo.cols} × ${demo.rows} = ${(demo.cols * demo.rows).toLocaleString("en-US")} cells, ${demo.report.recomputed} formulas)`);
  console.log(`  demo build + first full pass: ${fmt(buildMs)}`);

  const inc = [];
  const fulls = [];
  for (let k = 0; k < 5; k++) {
    const col = 3;
    const row = 20 + k;
    const t = String(100 + k);
    const a = now();
    const rep = call("set", col, row, t);
    inc.push({ ms: now() - a, rep });
    const b = now();
    const full = call("full");
    fulls.push({ ms: now() - b, rep: full });
  }
  console.log(`  single edit (median): ${fmt(median(inc.map((i) => i.ms)))}  → recomputed ${inc[0].rep.recomputed} of ${inc[0].rep.visited} visited`);
  console.log(`  full recompute (median): ${fmt(median(fulls.map((i) => i.ms)))}  → recomputed ${fulls[0].rep.recomputed}`);
  console.log(
    `  ratio: ×${(median(fulls.map((i) => i.ms)) / Math.max(median(inc.map((i) => i.ms)), 0.001)).toFixed(1)}`,
  );
  facts.grid = [demo.report.recomputed, inc[0].rep.recomputed, inc[0].rep.visited, fulls[0].rep.recomputed].join("|");
}

/* ---------------------------------------------------------------- stress */
// The two shapes that break naive incremental engines: a dependency chain deeper
// than the call stack, and one input with thousands of consumers.
{
  const N = 5000;

  const deep = [];
  for (let r = 1; r <= N; r++) {
    deep.push(`A${r}`, r === 1 ? "0" : `=A${r - 1}+1`);
  }
  const t0 = now();
  call("bulk", 2, N, ...deep);
  const buildMs = now() - t0;
  const a = now();
  const deepRep = call("set", 0, 0, "1");
  const deepMs = now() - a;
  const b = now();
  call("full");
  const deepFull = now() - b;
  console.log(`\nstress: dependency chain ${N} deep (A1 → A${N})`);
  console.log(`  build + first pass: ${fmt(buildMs)}`);
  console.log(
    `  edit A1: ${fmt(deepMs)} → visited ${deepRep.visited}, recomputed ${deepRep.recomputed}, skipped ${deepRep.skipped}`,
  );
  console.log(`  full recompute: ${fmt(deepFull)}`);
  facts.deep = [deepRep.visited, deepRep.recomputed, deepRep.skipped].join("|");

  const wide = [];
  wide.push("A1", "1");
  for (let r = 1; r <= N; r++) wide.push(`B${r}`, "=A1*2");
  call("bulk", 3, N + 1, ...wide);
  const c = now();
  const wideRep = call("set", 0, 0, "2");
  const wideMs = now() - c;
  const d = now();
  call("full");
  const wideFull = now() - d;
  console.log(`\nstress: one input, ${N} consumers (A1 → B1..B${N})`);
  console.log(
    `  edit A1: ${fmt(wideMs)} → visited ${wideRep.visited}, recomputed ${wideRep.recomputed}, changed ${wideRep.changed}`,
  );
  console.log(`  full recompute: ${fmt(wideFull)}`);
  facts.wide = [wideRep.visited, wideRep.recomputed, wideRep.changed].join("|");
}

if (CHECK) {
  // What the repository records. Move these only with a commit that explains
  // why the engine's work changed.
  const recorded = {
    invoice: "40|40|7/7/7|40",
    chain: "12|2|10|1",
    grid: "6016|7|7|6016",
    deep: "5000|5000|0",
    wide: "5001|5001|5001",
  };
  let bad = 0;
  for (const [name, want] of Object.entries(recorded)) {
    const got = facts[name] ?? "(missing)";
    const ok = got === want;
    if (!ok) bad++;
    console.log(`  ${ok ? "ok  " : "FAIL"} ${name}: ${got}${ok ? "" : ` (recorded ${want})`}`);
  }
  console.log(bad ? `GATE: ${bad} count(s) moved` : "GATE: ok - no count moved");
  process.exit(bad ? 1 : 0);
}

console.log("\ndone");
