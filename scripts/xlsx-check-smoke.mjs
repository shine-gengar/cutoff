// Smoke test for the pure-frontend xlsx template checker page.
//
// Drives web/xlsx-check.html in headless Chrome: the real budget fixture must
// report pass (0 issues), the deliberately unhealthy sample must report
// 9 issues, the multi-sheet fixture must run with --all-sheets and aggregate
// 3 sheets, the file-input path must work, and the page must fit 430px.
// Also checks the committed browser bundle has no Node built-in imports.
//
// Usage: node scripts/xlsx-check-smoke.mjs
// Skips (exit 0) when no Chromium-based browser is installed.

import { spawn } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let failures = 0;
function check(name, ok, detail = "") {
  console.log(`  ${ok ? "ok  " : "FAIL"} ${name}${ok || !detail ? "" : ` — ${detail}`}`);
  if (!ok) failures++;
}

const bundle = readFileSync(join(root, "web", "vendor", "xlsx-check.mjs"), "utf8");
check("browser bundle has no Node built-in imports", !bundle.includes("node:"));
check("browser bundle exports xlsx_check", /export\s*\{[^}]*xlsx_check/.test(bundle) || bundle.includes("xlsx_check"));

const candidates = [
  process.env.MSEDGE,
  process.env.CHROME,
  "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe",
  "C:/Program Files/Microsoft/Edge/Application/msedge.exe",
  "C:/Program Files/Google/Chrome/Application/chrome.exe",
  "/usr/bin/google-chrome",
  "/usr/bin/chromium-browser",
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
].filter(Boolean);
const browserPath = candidates.find((p) => existsSync(p));
if (!browserPath) {
  console.log("SKIP: no Chromium-based browser found (set MSEDGE or CHROME to point at one)");
  process.exit(failures ? 1 : 0);
}

const httpPort = 9481;
const debugPort = 9482;
const profile = join(root, "_build", "xlsx-smoke-profile");
const server = spawn(process.execPath, [join(root, "scripts", "serve.mjs"), String(httpPort)], { stdio: "ignore" });
await sleep(900);
const browser = spawn(
  browserPath,
  [
    "--headless=new",
    "--disable-gpu",
    "--no-first-run",
    "--no-default-browser-check",
    "--hide-scrollbars",
    `--window-size=1440,1010`,
    `--remote-debugging-port=${debugPort}`,
    `--user-data-dir=${profile}`,
    "about:blank",
  ],
  { stdio: "ignore" },
);

let wsUrl = null;
for (let i = 0; i < 120 && !wsUrl; i++) {
  try {
    const res = await fetch(`http://127.0.0.1:${debugPort}/json/list`);
    const list = await res.json();
    const page = list.find((t) => t.type === "page");
    if (page && page.webSocketDebuggerUrl) wsUrl = page.webSocketDebuggerUrl;
  } catch {
    /* starting */
  }
  if (!wsUrl) await sleep(250);
}
if (!wsUrl) {
  server.kill();
  browser.kill();
  console.error("could not reach DevTools endpoint");
  process.exit(1);
}

const ws = new WebSocket(wsUrl);
await new Promise((resolve, reject) => {
  ws.addEventListener("open", resolve, { once: true });
  ws.addEventListener("error", reject, { once: true });
});
let seq = 0;
const pending = new Map();
ws.addEventListener("message", (ev) => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) {
    pending.get(msg.id)(msg.result ?? {});
    pending.delete(msg.id);
  }
});
const send = (method, params = {}) =>
  new Promise((resolve) => {
    const id = ++seq;
    pending.set(id, resolve);
    ws.send(JSON.stringify({ id, method, params }));
  });
async function evaluate(expression) {
  const out = await send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });
  if (out.exceptionDetails) throw new Error(out.exceptionDetails.text || "evaluate failed");
  return out.result?.value;
}
async function waitFor(expression, timeout = 30000) {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    if (await evaluate(expression)) return true;
    await sleep(150);
  }
  return false;
}

try {
  await send("Page.enable");
  await send("Runtime.enable");
  await send("Emulation.setDeviceMetricsOverride", { width: 1440, height: 1010, deviceScaleFactor: 1, mobile: false });
  await send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/xlsx-check.html` });
  await waitFor(`document.readyState === "complete" && document.body.textContent.includes("xlsx 模板体检")`);
  const initial = await evaluate(`document.body.textContent`);
  check("page loads with case study and sample", initial.includes("9 项问题") && initial.includes("budget-template.xlsx") && initial.includes("multisheet-template.xlsx"));

  await evaluate(`document.getElementById("run-budget").click()`);
  check(
    "budget template runs from the browser bundle and passes",
    await waitFor(`document.getElementById("status").textContent.includes("status=pass")`),
    await evaluate(`document.getElementById("status").textContent`),
  );
  const budgetReport = await evaluate(`document.getElementById("report").textContent`);
  check(
    "budget report has zero issues and renders sections",
    budgetReport.includes("未发现 lint 问题") && budgetReport.includes("通过") && budgetReport.includes("47"),
  );

  await evaluate(`document.getElementById("run-sample").click()`);
  check(
    "sample runs and reports 9 issues",
    await waitFor(`document.getElementById("status").textContent.includes("issues=9")`),
    await evaluate(`document.getElementById("status").textContent`),
  );
  const sampleReport = await evaluate(`document.getElementById("report").textContent`);
  const sampleCards = await evaluate(`document.getElementById("summary-cards").textContent`);
  check(
    "sample report shows lint, parse error, cycle and edit stop",
    sampleReport.includes("发现问题") &&
      sampleReport.includes("G1 → G2") &&
      sampleReport.includes("unexpected end of formula") &&
      sampleReport.includes("B1") &&
      sampleReport.includes("recomputed=9") &&
      !sampleReport.includes("已指定 `--soft`"),
    sampleReport.slice(0, 200),
  );
  check("sample summary cards show fail / 9 issues / trace", sampleCards.includes("发现问题") && sampleCards.includes("9") && sampleCards.includes("10 行"), sampleCards);

  await evaluate(`document.getElementById("run-multisheet").click()`);
  check(
    "multi-sheet fixture runs all sheets and passes",
    await waitFor(`document.getElementById("status").textContent.includes("status=pass")`),
    await evaluate(`document.getElementById("status").textContent`),
  );
  const multiReport = await evaluate(`document.getElementById("report").textContent`);
  const multiCards = await evaluate(`document.getElementById("summary-cards").textContent`);
  check(
    "multi-sheet report aggregates 3 sheets with cross-sheet formulas",
    multiReport.includes("全部 3 个工作表") &&
      multiReport.includes("工作表汇总") &&
      multiReport.includes("工作表：Inputs") &&
      multiReport.includes("工作表：Summary") &&
      multiReport.includes("工作表：Notes"),
    multiReport.slice(0, 200),
  );
  check(
    "multi-sheet summary cards list the 3 sheets",
    multiCards.includes("全部 3 个工作表") && multiCards.includes("Inputs") && multiCards.includes("Summary") && multiCards.includes("Notes"),
    multiCards,
  );

  // File input path (same as drag & drop handler after FileReader).
  const fileRan = await evaluate(`(async () => {
    const res = await fetch("./xlsx-fixtures/clean.xlsx");
    const bytes = new Uint8Array(await res.arrayBuffer());
    const file = new File([bytes], "clean.xlsx", { type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" });
    const dt = new DataTransfer();
    dt.items.add(file);
    const input = document.getElementById("file");
    input.files = dt.files;
    input.dispatchEvent(new Event("change"));
    return true;
  })()`);
  check("file input path runs", fileRan && (await waitFor(`document.getElementById("status").textContent.includes("status=pass")`)));
  const cleanReport = await evaluate(`document.getElementById("report").textContent`);
  check("clean fixture report says pass", cleanReport.includes("通过") && !cleanReport.includes("发现问题"));

  await send("Emulation.setDeviceMetricsOverride", { width: 430, height: 900, deviceScaleFactor: 1, mobile: false });
  await sleep(300);
  const overflow = await evaluate(`document.documentElement.scrollWidth - document.documentElement.clientWidth`);
  check("page fits a 430px window with results rendered", overflow <= 1, `overflow=${overflow}px`);

  ws.close();
  await sleep(200);
  browser.kill();
  server.kill();
  if (failures) {
    console.error(`xlsx-check smoke FAILED: ${failures} check(s)`);
    process.exit(1);
  }
  console.log("xlsx-check smoke PASS");
} catch (err) {
  console.error(`xlsx-check smoke crashed: ${err.message}`);
  try { ws.close(); } catch {}
  browser.kill();
  server.kill();
  process.exit(1);
}
