// Produces docs/demo.gif by driving the real page in headless Chrome and handing
// the frames to Pillow.
//
// The point is a demo that cannot drift from the product: every frame is a
// screenshot of the deployed code running in a browser, taken by a script that
// lives next to it. Re-run after a UI change; no hand editing, no video editor.
//
// Usage: node scripts/make-demo-gif.mjs
//
// Requires a Chromium-based browser and Python with Pillow (the workspace Python
// has it). Exits 0 and prints a skip message when either is missing.

import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, rmSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const framesDir = join(root, "_build", "gif-frames");
const outFile = join(root, "docs", "demo.gif");
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const browsers = [
  process.env.MSEDGE,
  process.env.CHROME,
  "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe",
  "C:/Program Files/Microsoft/Edge/Application/msedge.exe",
  "C:/Program Files/Google/Chrome/Application/chrome.exe",
  "/usr/bin/google-chrome",
  "/usr/bin/chromium-browser",
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
].filter(Boolean);
const browserPath = browsers.find((p) => existsSync(p));
if (!browserPath) {
  console.log("SKIP: no Chromium-based browser found (set MSEDGE or CHROME)");
  process.exit(0);
}

const python = process.env.PYTHON || "python";
const pillow = spawnSync(python, ["-c", "import PIL"], { stdio: "ignore" });
if (pillow.status !== 0) {
  console.log("SKIP: Python Pillow not available (pip install pillow)");
  process.exit(0);
}

const httpPort = 9431;
const debugPort = 9432;
const profile = join(root, "_build", "gif-profile");

rmSync(framesDir, { recursive: true, force: true });
rmSync(profile, { recursive: true, force: true });
mkdirSync(framesDir, { recursive: true });
mkdirSync(join(root, "docs"), { recursive: true });

const server = spawn(process.execPath, [join(root, "scripts", "serve.mjs"), String(httpPort)], {
  stdio: "ignore",
});
await sleep(900);

const browser = spawn(
  browserPath,
  [
    "--headless=new",
    "--disable-gpu",
    "--no-first-run",
    "--no-default-browser-check",
    "--hide-scrollbars",
    "--force-device-scale-factor=1",
    `--window-size=1440,1010`,
    `--remote-debugging-port=${debugPort}`,
    `--user-data-dir=${profile}`,
    "about:blank",
  ],
  { stdio: "ignore" },
);

let wsUrl = null;
for (let i = 0; i < 60 && !wsUrl; i++) {
  try {
    const res = await fetch(`http://127.0.0.1:${debugPort}/json/list`);
    const list = await res.json();
    const page = list.find((t) => t.type === "page");
    if (page && page.webSocketDebuggerUrl) wsUrl = page.webSocketDebuggerUrl;
  } catch {
    /* still starting */
  }
  if (!wsUrl) await sleep(250);
}
if (!wsUrl) {
  console.error("could not reach the DevTools endpoint");
  server.kill();
  browser.kill();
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
    pending.get(msg.id)(msg.result);
    pending.delete(msg.id);
  }
});
const send = (method, params = {}) =>
  new Promise((res) => {
    const id = ++seq;
    pending.set(id, res);
    ws.send(JSON.stringify({ id, method, params }));
  });

let frame = 0;
const shots = [];
async function shot(label, durationMs) {
  frame += 1;
  const name = `${String(frame).padStart(2, "0")}-${label}.png`;
  const path = join(framesDir, name);
  const res = await send("Page.captureScreenshot", {
    format: "png",
    clip: { x: 0, y: 0, width: 1440, height: 1000, scale: 1 },
    captureBeyondViewport: false,
  });
  const { writeFileSync } = await import("node:fs");
  writeFileSync(path, Buffer.from(res.data, "base64"));
  shots.push({ path, durationMs });
  console.log(`  frame ${name} (${durationMs} ms)`);
}

async function evaluate(expression) {
  const out = await send("Runtime.evaluate", { expression, returnByValue: true });
  if (out.exceptionDetails) throw new Error(out.exceptionDetails.text || "evaluate failed");
  return out.result.value;
}

const dblclick = (sel) =>
  evaluate(`document.querySelector(${JSON.stringify(sel)}).dispatchEvent(new MouseEvent("dblclick",{bubbles:true}))`);
const click = (sel) => evaluate(`document.querySelector(${JSON.stringify(sel)}).click()`);

try {
  await send("Page.enable");
  await send("Runtime.enable");
  await send("Emulation.setDeviceMetricsOverride", {
    width: 1440,
    height: 1010,
    deviceScaleFactor: 1,
    mobile: false,
  });

  console.log("capturing");
  // Start from a sheet that has already been edited once, so the first frame is
  // the interesting state (2 recomputed / 10 skipped) and not the initial full
  // pass, which would read as "13 recomputed" and confuse the point.
  await send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/?demo=chain&edit=A1=42` });
  await sleep(2400);
  await shot("cutoff", 2000);

  // Open the editor on A1 again and commit a different input.
  await dblclick('td[data-c="0"][data-r="0"]');
  await sleep(350);
  await shot("editing", 1100);
  await evaluate(`document.querySelector("td.editing input").value = "99"`);
  await evaluate(
    `document.querySelector("td.editing input").dispatchEvent(new KeyboardEvent("keydown",{key:"Enter",bubbles:true}))`,
  );
  await sleep(500);
  await shot("recomputed", 1800);

  // Undo brings the old value back, redo re-applies it.
  await evaluate(
    `document.body.dispatchEvent(new KeyboardEvent("keydown",{key:"z",ctrlKey:true,bubbles:true}))`,
  );
  await sleep(450);
  await shot("undo", 1300);
  await evaluate(
    `document.body.dispatchEvent(new KeyboardEvent("keydown",{key:"y",ctrlKey:true,bubbles:true}))`,
  );
  await sleep(450);

  // Full recompute against the incremental edit.
  await click("#compare");
  await sleep(600);
  await shot("compare", 2000);

  // Error injection: the cycle is visible in the grid and in the graph.
  await click('[data-inject="cycle"]');
  await sleep(700);
  await shot("cycle", 2200);
} catch (err) {
  console.error(`capture failed: ${err.message}`);
  ws.close();
  browser.kill();
  server.kill();
  process.exit(1);
}

ws.close();
await sleep(300);
browser.kill();
server.kill();

const manifest = join(framesDir, "frames.json");
const { writeFileSync } = await import("node:fs");
writeFileSync(manifest, JSON.stringify(shots, null, 2));

const py = spawnSync(python, [join(root, "scripts", "frames-to-gif.py"), manifest, outFile], {
  stdio: "inherit",
});
if (py.status !== 0) {
  console.error("gif assembly failed");
  process.exit(1);
}
const kb = (statSync(outFile).size / 1024).toFixed(0);
console.log(`wrote docs/demo.gif (${kb} kB, ${shots.length} frames)`);
