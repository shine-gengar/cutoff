// Scripted 60-second judge demo: drives the real page through the acceptance
// path, asserts the numbers the judge page quotes, and captures the frames for
// web/judge-demo.gif. Every frame is a screenshot of the real product; if an
// assertion fails the script exits non-zero instead of producing a pretty lie.
//
// Usage:
//   node scripts/judge-demo.mjs
//
// Requires a Chromium-based browser (Edge/Chrome) and Python with Pillow for
// GIF assembly. Prints a SKIP message and exits 0 for a missing browser, like
// ui-smoke.mjs / make-demo-gif.mjs; if only Pillow is missing the assertions
// still run and frames stay under _build/judge-demo-frames/.

import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const framesDir = join(root, "_build", "judge-demo-frames");
const profile = join(root, "_build", "judge-demo-profile");
const outFile = join(root, "web", "judge-demo.gif");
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
  console.log("SKIP: no Chromium-based browser found (set MSEDGE or CHROME to point at one)");
  process.exit(0);
}

const python = process.env.PYTHON || "python";
const hasPillow = spawnSync(python, ["-c", "import PIL"], { stdio: "ignore" }).status === 0;

const httpPort = 9461;
const debugPort = 9462;

rmSync(framesDir, { recursive: true, force: true });
rmSync(profile, { recursive: true, force: true });
mkdirSync(framesDir, { recursive: true });

let failures = 0;
function check(name, ok, detail = "") {
  console.log(`  ${ok ? "ok  " : "FAIL"} ${name}${ok || !detail ? "" : ` — ${detail}`}`);
  if (!ok) failures++;
}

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
    "--window-size=1440,1010",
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
    const onResult = pending.get(msg.id);
    pending.delete(msg.id);
    onResult(msg.result ?? {});
  }
});
const send = (method, params = {}) =>
  new Promise((resolve) => {
    const id = ++seq;
    pending.set(id, resolve);
    ws.send(JSON.stringify({ id, method, params }));
  });

async function evaluate(expression) {
  const out = await send("Runtime.evaluate", {
    expression,
    returnByValue: true,
    awaitPromise: true,
  });
  if (out.exceptionDetails) throw new Error(out.exceptionDetails.text || "evaluate failed");
  return out.result?.value;
}

const text = (selector) =>
  evaluate(
    `(() => { const el = document.querySelector(${JSON.stringify(selector)}); return el ? el.textContent : ""; })()`,
  );

async function waitFor(expression, timeout = 20000) {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    try {
      if (await evaluate(expression)) return true;
    } catch {
      /* navigation in flight */
    }
    await sleep(100);
  }
  return false;
}

async function navigate(url, waitExpr) {
  await send("Page.navigate", { url });
  await sleep(300);
  await waitFor(waitExpr, 20000);
}

let frame = 0;
const shots = [];
async function shot(label, durationMs, caption) {
  frame += 1;
  const name = `${String(frame).padStart(2, "0")}-${label}.png`;
  const path = join(framesDir, name);
  const res = await send("Page.captureScreenshot", {
    format: "png",
    clip: { x: 0, y: 0, width: 1440, height: 1000, scale: 1 },
    captureBeyondViewport: false,
  });
  writeFileSync(path, Buffer.from(res.data, "base64"));
  shots.push({ path, durationMs, caption });
  console.log(`  frame ${name}: ${caption}`);
}

const gridReady = `document.querySelectorAll("#grid td").length > 0`;

try {
  await send("Page.enable");
  await send("Runtime.enable");
  await send("Emulation.setDeviceMetricsOverride", {
    width: 1440,
    height: 1010,
    deviceScaleFactor: 1,
    mobile: false,
  });

  console.log("judge demo");

  // 0. the judge page itself, with the console footer link already in place
  await navigate(
    `http://127.0.0.1:${httpPort}/judge.html`,
    `document.readyState === "complete" && document.body && document.body.textContent.includes("评委验收捷径")`,
  );
  await sleep(250);
  const judgeBody = await evaluate(`document.body.textContent`);
  check("judge page is served with its headline", judgeBody.includes("3 分钟怎么验"));
  check(
    "judge page quotes the gated numbers",
    ["93.6%", "129 个测试", "47 条", "321 KB", "0.3.49"].every((s) => judgeBody.includes(s)),
  );
  check(
    "judge page links the English README, demo script and GIF",
    judgeBody.includes("README.en.md") &&
      judgeBody.includes("demo-script.md") &&
      (await evaluate(`Boolean(document.querySelector('img[src="./judge-demo.gif"]'))`)),
  );
  check(
    "judge page has no horizontal overflow at 430px",
    await (async () => {
      await send("Emulation.setDeviceMetricsOverride", {
        width: 430,
        height: 900,
        deviceScaleFactor: 1,
        mobile: false,
      });
      await sleep(250);
      const overflow = await evaluate(
        `document.documentElement.scrollWidth - document.documentElement.clientWidth`,
      );
      await send("Emulation.setDeviceMetricsOverride", {
        width: 1440,
        height: 1010,
        deviceScaleFactor: 1,
        mobile: false,
      });
      await sleep(150);
      return overflow <= 1;
    })(),
  );
  await shot("judge", 2400, "评委验收页：3 分钟路径 + 可复核证据");

  // 1. cutoff chain: the why panel names the stop B1
  await navigate(`http://127.0.0.1:${httpPort}/?demo=chain&edit=A1=42`, gridReady);
  await sleep(700);
  const meta = await text("#sheet-meta");
  const counters = await text("#counters");
  check("cutoff chain loads the 12 x 6 landing", meta.includes("12 × 6"), `meta=${meta}`);
  check("cutoff chain reports 10 skipped", counters.includes("10"), `counters=${counters}`);
  check(
    "the console footer links to the judge page",
    (await evaluate(
      `(() => { const a = document.querySelector('footer a[href="./judge.html"]'); return a ? a.textContent : ""; })()`,
    )).includes("评委验收"),
  );
  await evaluate(`document.querySelector('td[data-c="1"][data-r="0"]').click()`);
  await sleep(300);
  check(
    "the formula walk expands B1 into its five steps",
    (await evaluate(`document.querySelectorAll("#steps li").length`)) >= 5,
  );
  await evaluate(`document.querySelector('td[data-c="2"][data-r="0"]').click()`);
  await sleep(350);
  const why = await text("#why");
  check(
    "clicking C1 names the upstream stop B1",
    why.includes("B1") && why.includes("=A1-A1+5") && why.includes("跳过"),
    `why=${why}`,
  );
  await shot("why", 2600, "点 C1：上游 B1 重算后仍是 5（=A1-A1+5），传播停在这里");

  // 2. replay ends on the same counters
  await evaluate(`document.getElementById("replay").click()`);
  await sleep(3900);
  const replayNote = await text("#replay-note");
  check(
    "replay ends with recomputed 2 / skipped 10",
    replayNote.includes("回放结束") &&
      replayNote.includes("重算 2") &&
      replayNote.includes("跳过 10"),
    `note=${replayNote}`,
  );
  await shot("replay", 2200, "回放传播：逐格亮起，2 格重算、10 格跳过，停在 B1");

  // 3. 100k grid: editing a literal D21 recomputes 7 cells and writes one DOM cell
  await navigate(`http://127.0.0.1:${httpPort}/?demo=grid&edit=D21=101`, gridReady);
  await waitFor(`document.querySelectorAll("#grid td").length >= 2000`, 20000);
  await sleep(900);
  const gridMeta = await text("#sheet-meta");
  const writes = Number((/渲染写入 (\d+) 格/.exec(gridMeta) || [])[1]);
  check(
    "the 100k sheet edits without a full rebuild",
    gridMeta.includes("100,000") && writes > 0 && writes <= 20 && !gridMeta.includes("整表重建"),
    `meta=${gridMeta}`,
  );
  const gridCounters = await text("#counters");
  check(
    "the 100k sheet recomputes 7 cells",
    /recomputed7(?![0-9])/.test(gridCounters),
    `counters=${gridCounters}`,
  );
  await shot("grid", 2400, "10 万格：改一格只重算 7 格，页面只渲染写入 1 格");

  // 4. 382-row disagreement list with the numeric class filter
  await navigate(
    `http://127.0.0.1:${httpPort}/disagreements.html`,
    `document.readyState === "complete" && document.querySelectorAll("tbody tr").length > 0`,
  );
  await sleep(250);
  const rows = await evaluate(`document.querySelectorAll("tbody tr").length`);
  check("the disagreement page lists 382 rows", rows === 382, `rows=${rows}`);
  await evaluate(`(() => {
    const s = document.getElementById("cls");
    s.value = "number differs";
    s.dispatchEvent(new Event("change"));
  })()`);
  await sleep(250);
  const filtered = await text("#count");
  check("the numeric-class filter keeps 15 / 382", filtered.includes("15 / 382"), `count=${filtered}`);
  await shot("rows", 2400, "382 格对拍分歧，逐行可筛（93.6% 一致，四类归因）");

  // 5. interop report page
  await navigate(
    `http://127.0.0.1:${httpPort}/interop.html`,
    `document.readyState === "complete" && document.body && document.body.textContent.includes("93.6%")`,
  );
  await sleep(250);
  const interopBody = await evaluate(`document.body.textContent`);
  check(
    "the interop page carries 93.6%, 5618 and cutoff@0.3.47",
    interopBody.includes("93.6%") &&
      interopBody.includes("5618") &&
      interopBody.includes("cutoff@0.3.47"),
  );
  await shot("interop", 2200, "6000 格跨引擎对拍：一致率 93.6%，每一格都归了类");

  ws.close();
  await sleep(250);
  browser.kill();
  server.kill();

  const manifest = join(framesDir, "frames.json");
  writeFileSync(manifest, JSON.stringify(shots, null, 2));

  if (hasPillow) {
    const py = spawnSync(python, [join(root, "scripts", "frames-to-gif.py"), manifest, outFile], {
      stdio: "inherit",
    });
    if (py.status !== 0) {
      console.error("gif assembly failed");
      failures++;
    } else {
      const kb = (statSync(outFile).size / 1024).toFixed(0);
      console.log(`wrote web/judge-demo.gif (${kb} kB, ${shots.length} frames)`);
    }
  } else {
    console.log("SKIP gif assembly: Python Pillow not available; frames kept in " + framesDir);
  }

  if (failures) {
    console.error(`judge demo FAILED: ${failures} assertion(s)`);
    process.exit(1);
  }
  console.log("judge demo PASS: all assertions ok");
} catch (err) {
  console.error(`judge demo crashed: ${err.message}`);
  try {
    ws.close();
  } catch {
    /* closed */
  }
  browser.kill();
  server.kill();
  process.exit(1);
}
