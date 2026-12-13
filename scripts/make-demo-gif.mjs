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
async function shot(label, durationMs, caption = "") {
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
  shots.push({ path, durationMs, caption });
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
  // A story in five frames: the cutoff landing, the causal "why" panel, the
  // 12-step replay (mid and end), the 382-row disagreement table, and the
  // interop report. Every frame is the real page at the same viewport.
  await send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/?demo=chain&edit=A1=42` });
  await sleep(2400);
  await click('td[data-c="2"][data-r="0"]');
  await sleep(350);
  await shot("why", 2600, "点 C1：为什么被跳过——上游 B1 重算后仍是 5");

  await click("#replay");
  await sleep(900);
  await shot("replay", 1800, "回放传播：逐格亮起，2 格重算、10 格跳过");
  await sleep(3000);
  await shot("replay-end", 2200, "停在 B1：重算 2 · 跳过 10");

  await send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/disagreements.html` });
  await sleep(1200);
  await evaluate(`(() => {
    const s = document.getElementById("cls");
    s.value = "number differs";
    s.dispatchEvent(new Event("change"));
  })()`);
  await sleep(300);
  await shot("rows", 2600, "382 格对拍分歧，逐行可筛");

  await send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/interop.html` });
  await sleep(1200);
  await shot("interop", 2400, "93.6% 一致；每一格都归了类");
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
