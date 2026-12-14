// What the JS protocol costs per call, on the one shape that stresses it: a
// sweep big enough to fill the trace to its cap.
//
// The page talks to the engine in-process, but a Node consumer goes through
// `cutoff_api`, and that path rebuilds the report object every time. The numbers
// here are what `report_json`'s edge filter and `cutoff_reason`'s stop walk used
// to cost before they were made linear (docs/validation.md, entry 31).
import { pathToFileURL } from "node:url";

// `import()` takes the URL string as-is: the path may contain non-ASCII
// characters (this repository lives under a Chinese directory name), and letting
// Node encode it once is the only way that stays correct.
const bundle = new URL("../web/vendor/cutoff.mjs", import.meta.url).href;
const { cutoff_api } = await import(bundle);
const api = (s) => JSON.parse(cutoff_api(s));

api("new\t2\t520");
let bulk = "bulk\t2\t520\tA1\t1\tB1\t=A1-A1+1";
for (let r = 1; r < 520; r++) bulk += `\tB${r + 1}\t=B${r}+1`;
api(bulk);

const time = (fn, n) => {
  fn(); // warm
  const t0 = process.hrtime.bigint();
  for (let i = 0; i < n; i++) fn();
  const t1 = process.hrtime.bigint();
  return Number(t1 - t0) / 1e6 / n;
};

let v = 2;
console.log(`set (includes report_json) ${time(() => api(`set\t0\t0\t${v++}`), 20).toFixed(2)} ms`);
console.log(`trace (512-row CSV)       ${time(() => api("trace"), 20).toFixed(2)} ms`);
console.log(`why (one cell)            ${time(() => api("why\t1\t40"), 20).toFixed(2)} ms`);
console.log(`cause (one cell)          ${time(() => api("cause\t1\t519"), 20).toFixed(2)} ms`);

// A 1000-cell SUM: a same-value edit on A1 puts the SUM in the affected set and
// makes the sweep ask "did anything in this rectangle change?" — the early-stop
// check. It used to walk all 1000 cells; with the per-column watermark it walks
// the range's width (1).
api("new\t2\t1001");
{
  let bulk = "bulk\t2\t1001\tB1\t=SUM(A1:A1000)";
  for (let r = 1; r <= 1000; r++) bulk += `\tA${r}\t1`;
  api(bulk);
}
const sumUs = time(() => api("set\t0\t0\t1"), 50) * 1000;
console.log(`same-value edit under SUM(A1:A1000) ${sumUs.toFixed(2)} µs`);
