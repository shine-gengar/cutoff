// A 30-line consumer of the same engine in Node.
//
// The browser bundle is the MoonBit compiler's JS output, not a separate
// implementation: `cutoff_api` is the same string-in / JSON-out protocol the
// console uses. This file exists to show that the engine is not tied to the
// page or to the MoonBit build (it also runs from `web/vendor`, with no DOM).
//
//   node examples/node/main.mjs
import { cutoff_api, cutoff_version } from "../../web/vendor/cutoff.mjs";

function api(input) {
  const raw = cutoff_api(input);
  const message = JSON.parse(raw);
  if (message.kind === "error") {
    throw new Error(message.msg || raw);
  }
  return message;
}

function show(value) {
  if (!value || value.t === "blank") return "";
  if (value.t === "num") return value.v === null ? "?" : String(value.v);
  if (value.t === "str") return value.s;
  if (value.t === "bool") return value.v ? "TRUE" : "FALSE";
  if (value.t === "err") return value.code;
  return "?";
}

function counts(report) {
  return `visited=${report.visited} recomputed=${report.recomputed} ` +
    `skipped=${report.skipped} changed=${report.changed}`;
}

// 4 x 4, with B1 engineered to stay at 5 and C1/D1 downstream of it.
api("bulk\t4\t4\tA1\t10\tB1\t=A1-A1+5\tC1\t=B1+1\tD1\t=C1*2");
console.log(`cutoff ${cutoff_version()} from Node (no DOM, no MoonBit toolchain)`);

const edit = api("set\t0\t0\t42");
console.log(`after A1 = 42: ${counts(edit)}`);
console.log(
  "A1..D1 =",
  ["A1", "B1", "C1", "D1"].map((cell) => `${cell}:${show(api(`get\t${"ABCD".indexOf(cell[0])}\t0`).v)}`).join("  "),
);
const changed = new Set((edit.values || []).map((value) => value.cell));
console.log(
  "trace:",
  edit.nodes
    .map((node) => `${node.cell}=${node.why}${changed.has(node.cell) ? "" : "(same)"}`)
    .join("  "),
);

// The JSON protocol can answer the causal question too, not just the page.
const why = api("why\t2\t0");
console.log(`why C1 -> ${why.stop} (${why.text}, ${why.value}, ${why.steps} hop)`);
const traceJson = api("trace");
const trace = traceJson.csv.trim().split("\n");
console.log(trace.slice(0, 3).join("\n"));
// The trace is capped, and the protocol says which one you got: a prefix is not
// the sweep, and a consumer that wants every cell should look at the counters.
console.log(
  `trace covers ${traceJson.rows} of ${traceJson.visited} visited cells (truncated: ${traceJson.truncated})`,
);
