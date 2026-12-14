// UI smoke test for the verification console.
//
// Drives a real headless Chromium (Edge or Chrome) over the DevTools protocol and
// exercises the browser-side features that unit tests cannot reach: double-click
// editing, Escape/Delete handling, CSV export, and restoring the workbook from
// localStorage after a reload.
//
// Usage: node scripts/ui-smoke.mjs
//
// Skips (exit 0) when no Chromium-based browser is installed, so CI on a bare
// runner does not fail for a missing dependency.

import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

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
  process.exit(0);
}

const httpPort = 9411;
const debugPort = 9412;
const profile = mkdtempSync(join(tmpdir(), "cutoff-ui-"));
const profiles = [profile];
const downloads = mkdtempSync(join(tmpdir(), "cutoff-dl-"));

let failures = 0;
function check(name, ok, detail = "") {
  if (ok) {
    console.log(`  ok   ${name}`);
  } else {
    failures++;
    console.log(`  FAIL ${name}${detail ? ` — ${detail}` : ""}`);
    // Also emit a GitHub annotation: job logs need admin rights on the API, but
    // annotations are readable for a public repository, so a red run explains
    // itself without anyone digging through the log.
    console.log(`::error title=ui smoke::${name}${detail ? ` — ${detail}` : ""}`);
  }
}

class Cdp {
  constructor(ws) {
    this.ws = ws;
    this.seq = 0;
    this.pending = new Map();
    this.events = new Map();
    ws.addEventListener("message", (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.id && this.pending.has(msg.id)) {
        const { resolve, reject } = this.pending.get(msg.id);
        this.pending.delete(msg.id);
        if (msg.error) reject(new Error(`${msg.error.message} (${msg.error.code})`));
        else resolve(msg.result);
      } else if (msg.method) {
        const waiters = this.events.get(msg.method);
        if (waiters) waiters.forEach((fn) => fn(msg.params));
      }
    });
  }
  send(method, params = {}) {
    const id = ++this.seq;
    this.ws.send(JSON.stringify({ id, method, params }));
    return new Promise((resolve, reject) => this.pending.set(id, { resolve, reject }));
  }
  on(method, fn) {
    if (!this.events.has(method)) this.events.set(method, []);
    this.events.get(method).push(fn);
  }
}

async function launchBrowser(port, profileDir) {
  // stderr is kept: when the browser refuses to start, the reason is the only
  // thing that makes a red run actionable, and job logs are not public.
  const stderr = [];
  const proc = spawn(
    browserPath,
    [
      "--headless=new",
      "--disable-gpu",
      "--no-first-run",
      "--no-default-browser-check",
      `--remote-debugging-port=${port}`,
      `--user-data-dir=${profileDir}`,
      "about:blank",
    ],
    { stdio: ["ignore", "ignore", "pipe"] },
  );
  proc.stderr.on("data", (chunk) => {
    if (stderr.length < 20) stderr.push(String(chunk).trim());
  });
  let exited = null;
  proc.on("exit", (code, signal) => {
    exited = `exited ${code}${signal ? ` (${signal})` : ""}`;
  });
  let wsUrl = null;
  // 120 * 250ms: a loaded runner can take a while to cold-start a browser, and a
  // timeout here reads as "the endpoint is missing" rather than "the runner was
  // slow", which is the wrong diagnosis.
  for (let i = 0; i < 120 && !wsUrl && !exited; i++) {
    try {
      const res = await fetch(`http://127.0.0.1:${port}/json/list`);
      const list = await res.json();
      const page = list.find((t) => t.type === "page");
      if (page && page.webSocketDebuggerUrl) wsUrl = page.webSocketDebuggerUrl;
    } catch {
      /* browser still starting */
    }
    if (!wsUrl) await sleep(250);
  }
  if (!wsUrl) {
    // Do not leave a half-started browser behind holding the profile lock: the
    // retry would then fail for a different reason than the first attempt.
    try {
      proc.kill();
    } catch {
      /* already gone */
    }
    const why = [
      exited ?? "no DevTools answer within 30s",
      stderr.length ? stderr.slice(-2).join(" / ") : "",
    ]
      .filter(Boolean)
      .join(": ");
    throw new Error(`could not reach the DevTools endpoint on port ${port} (${why})`);
  }
  return { proc, wsUrl };
}

async function main() {
  const server = spawn(process.execPath, [join(root, "scripts", "serve.mjs"), String(httpPort)], {
    stdio: "ignore",
  });
  await sleep(900);

  let launched;
  try {
    launched = await launchBrowser(debugPort, profile);
  } catch (err) {
    // One retry on a fresh port and a fresh profile: the first browser on a cold
    // runner is the one that times out, and a second attempt costs a few seconds.
    console.log(`  retry   ${err.message}`);
    await sleep(300);
    const retryProfile = mkdtempSync(join(tmpdir(), "cutoff-ui-"));
    profiles.push(retryProfile);
    launched = await launchBrowser(debugPort + 1, retryProfile);
  }
  const browser = launched.proc;
  const wsUrl = launched.wsUrl;

  const ws = new WebSocket(wsUrl);
  await new Promise((resolve, reject) => {
    ws.addEventListener("open", resolve, { once: true });
    ws.addEventListener("error", reject, { once: true });
  });
  const cdp = new Cdp(ws);

  const navigation = [];
  cdp.on("Page.loadEventFired", () => navigation.splice(0).forEach((fn) => fn()));
  const waitForLoad = () => new Promise((resolve) => navigation.push(resolve));

  await cdp.send("Page.enable");
  await cdp.send("Runtime.enable");
  await cdp.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: downloads });
  // Drive a 1280x900 window. The default 800x600 is narrow enough that the
  // toolbar wraps onto an extra row, which pushed the invoice's lower rows out of
  // the viewport — a synthetic mouseup at a cell's centre then landed on nothing,
  // and the fill-handle test failed on CI while passing in a wider local probe.
  await cdp.send("Emulation.setDeviceMetricsOverride", {
    width: 1280,
    height: 900,
    deviceScaleFactor: 1,
    mobile: false,
  });

  const evaluate = async (expression) => {
    const out = await cdp.send("Runtime.evaluate", {
      expression,
      returnByValue: true,
      awaitPromise: true,
    });
    if (out.exceptionDetails) throw new Error(out.exceptionDetails.text || "evaluate failed");
    return out.result.value;
  };
  const text = (sel) => evaluate(`document.querySelector(${JSON.stringify(sel)}).textContent`);
  const exists = (sel) => evaluate(`Boolean(document.querySelector(${JSON.stringify(sel)}))`);
  const dblclick = (sel) =>
    evaluate(
      `document.querySelector(${JSON.stringify(sel)}).dispatchEvent(new MouseEvent("dblclick",{bubbles:true}))`,
    );
  const key = (target, k) =>
    evaluate(
      `document.querySelector(${JSON.stringify(target)}).dispatchEvent(new KeyboardEvent("keydown",{key:${JSON.stringify(k)},bubbles:true}))`,
    );
  // Keyboard events with modifiers, on the body: the page delegates keydown on
  // the document, so Ctrl+C and Shift+Arrow are the same event a user produces.
  const keyWith = (k, mods = {}) => {
    const extra = Object.entries(mods)
      .map(([name, value]) => `${name}:${value}`)
      .join(",");
    const init = `{key:${JSON.stringify(k)}${extra ? `,${extra}` : ""},bubbles:true}`;
    return evaluate(
      `document.body.dispatchEvent(new KeyboardEvent("keydown",${init}))`,
    );
  };
  // The page defers a `?demo=` load by one task so the shell can paint first, so a
  // fixed sleep races the grid on a busy runner. Poll for the thing we need.
  const waitFor = async (expression, timeout = 10000) => {
    const deadline = Date.now() + timeout;
    while (Date.now() < deadline) {
      if (await evaluate(expression)) return true;
      await sleep(50);
    }
    return false;
  };
  const gridReady = `document.querySelectorAll("#grid td").length > 0`;

  const B2 = 'td[data-c="1"][data-r="1"]';
  const C2 = 'td[data-c="2"][data-r="1"]';
  const D2 = 'td[data-c="3"][data-r="1"]';

  console.log("ui smoke test");

  // --- the default landing -----------------------------------------------
  // A first visit (no ?demo=, nothing stored) has to land on the scenario that
  // shows what the engine is for, not on a table that looks like any invoice.
  navigation.length = 0;
  const landing = waitForLoad();
  await cdp.send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/` });
  await landing;
  await waitFor(gridReady);
  await sleep(300);
  const landingMeta = await text("#sheet-meta");
  const landingCounters = await text("#counters");
  check(
    "the first visit lands on the cutoff demo",
    landingMeta.includes("12 × 6") && landingCounters.includes("10"),
    `meta=${landingMeta} counters=${landingCounters}`,
  );
  // The heading carries the measured first-paint time, not an estimate: the bug
  // this guards against is a number that silently disappears or stops being
  // written at all.
  check(
    "the first paint is timed",
    /首屏 [0-9]+\.[0-9] ms/.test(landingMeta),
    `meta=${landingMeta}`,
  );
  // Every render is timed too, so "the page keeps up" is a number rather than an
  // impression. A missing number is a regression even if the grid still draws.
  check(
    "each render is timed",
    /渲染 [0-9]+\.[0-9] ms/.test(landingMeta),
    `meta=${landingMeta}`,
  );

  // The why panel: a skipped cell names the upstream cell that stopped the wave.
  await evaluate(`document.querySelector('td[data-c="2"][data-r="0"]').click()`);
  await sleep(250);
  const whyText = await text("#why");
  check(
    "a skipped cell names the upstream stop",
    whyText.includes("B1") &&
      whyText.includes("=A1-A1+5") &&
      whyText.includes("跳过"),
    `why=${whyText}`,
  );

  // The replay walks the report's trace and ends on the same counters.
  await evaluate(`document.getElementById("replay").click()`);
  await sleep(3800);
  const replayNote = await text("#replay-note");
  const replayDone = await evaluate(`document.querySelectorAll("td.replay-done").length`);
  check(
    "the replay ends on the same counters",
    replayNote.includes("回放结束") &&
      replayNote.includes("重算 2") &&
      replayNote.includes("跳过 10") &&
      replayDone >= 10,
    `note=${replayNote} done=${replayDone}`,
  );

  // A demo load is a full recompute: every formula was forced, so nothing was
  // skipped and the why panel must say that rather than name a stop that never
  // happened. This is the ?demo= path, which applies no edit afterwards.
  navigation.length = 0;
  const chainLoad = waitForLoad();
  await cdp.send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/?demo=chain` });
  await chainLoad;
  await waitFor(gridReady);
  await sleep(300);
  const fullCounters = await text("#counters");
  await evaluate(`document.querySelector('td[data-c="2"][data-r="0"]').click()`);
  await sleep(250);
  const fullWhy = await text("#why");
  check(
    "a full recompute says nothing was skipped",
    fullWhy.includes("整表重算") && fullWhy.includes("没有传播停点"),
    `why=${fullWhy} counters=${fullCounters}`,
  );

  // --- load the invoice scenario -------------------------------------------
  navigation.length = 0;
  const loaded = waitForLoad();
  await cdp.send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/?demo=invoice` });
  await loaded;
  await waitFor(gridReady);
  await sleep(150);
  check("invoice loads", (await text(B2)) === "12", `B2=${await text(B2)}`);

  // --- dragging a selection ------------------------------------------------
  // A spreadsheet without a rectangle selection is a demo, not a tool. The drag
  // is three events; the heading reports what the rectangle contains.
  await evaluate(`(() => {
    const q = (s) => document.querySelector(s);
    q('td[data-c="0"][data-r="0"]').dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    q('td[data-c="2"][data-r="2"]').dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    document.dispatchEvent(new MouseEvent("mouseup", { bubbles: true }));
  })()`);
  await sleep(300);
  const dragMeta = await text("#sheet-meta");
  const dragCells = await evaluate(`document.querySelectorAll("#grid td.sel").length`);
  check(
    "a drag selects the rectangle between the two cells",
    /选区 3 × 3 = 9 格/.test(dragMeta) && dragCells === 9,
    `sel=${dragCells} meta=${dragMeta}`,
  );
  await evaluate(`document.querySelector('td[data-c="1"][data-r="1"]').click()`);
  await sleep(250);
  const collapsed = await text("#sheet-meta");
  check("a click collapses the selection", !/选区/.test(collapsed), `meta=${collapsed}`);

  // Ctrl+C copies the rectangle as tab-separated text -- the shape every
  // spreadsheet pastes -- and says so in the toast.
  await evaluate(`(() => {
    const q = (s) => document.querySelector(s);
    q('td[data-c="0"][data-r="0"]').dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    q('td[data-c="2"][data-r="2"]').dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    document.dispatchEvent(new MouseEvent("mouseup", { bubbles: true }));
  })()`);
  await sleep(200);
  await keyWith("c", { ctrlKey: true });
  await sleep(300);
  const copyToast = await text("#toast");
  check(
    "Ctrl+C copies the selection",
    /已复制 3 × 3 = 9 格/.test(copyToast),
    `toast=${copyToast}`,
  );

  // Shift+arrows grow the rectangle from the anchor, without a mouse.
  await evaluate(`document.querySelector('td[data-c="1"][data-r="1"]').click()`);
  await sleep(200);
  for (const k of ["ArrowRight", "ArrowRight", "ArrowDown", "ArrowDown"]) {
    await keyWith(k, { shiftKey: true });
  }
  await sleep(300);
  const shiftMeta = await text("#sheet-meta");
  check(
    "Shift+arrows extend the selection",
    /选区 3 × 3 = 9 格/.test(shiftMeta),
    `meta=${shiftMeta}`,
  );

  // --- double-click editing ------------------------------------------------
  await dblclick(B2);
  await sleep(150);
  check("double-click opens an inline editor", await exists("td.editing input"));
  await evaluate(`document.querySelector("td.editing input").value = "40"`);
  await key("td.editing input", "Enter");
  await sleep(300);
  check("Enter commits the edit", (await text(B2)) === "40", `B2=${await text(B2)}`);
  check("dependent cell recomputed", Number(await text(D2)) === 796, `D2=${await text(D2)}`);

  // The trace report: the same RecalcReport the counters read, one row per
  // visited cell. B2 changed and D2 followed it; both facts are in the file.
  await evaluate(`document.getElementById("trace").click()`);
  await sleep(700);
  const traceFiles = readdirSync(downloads).filter((f) => f.startsWith("cutoff-trace-"));
  check(
    "the trace button downloads the sweep as a report",
    traceFiles.length > 0,
    `dir=${readdirSync(downloads).join(",")}`,
  );
  if (traceFiles.length) {
    const trace = readFileSync(join(downloads, traceFiles[0]), "utf8");
    check(
      "the trace names the edited cell and the cell that followed it",
      trace.startsWith("cell,why,value,text,changed,stopped_by\n") &&
        trace.includes("B2,root,40,40,yes") &&
        trace.includes("D2,input_changed,796,=B2*C2,yes"),
      trace.slice(0, 240),
    );
  }

  // The single-file HTML report: counters, inline SVG graph and trace rows in
  // one page that opens from disk with no server or network.
  await evaluate(`document.getElementById("trace-html").click()`);
  await sleep(700);
  const htmlFiles = readdirSync(downloads).filter((f) => f.startsWith("cutoff-report-"));
  const htmlReport = htmlFiles.length ? readFileSync(join(downloads, htmlFiles[0]), "utf8") : "";
  check(
    "the HTML report button downloads one self-contained offline page",
    htmlFiles.length > 0 &&
      htmlReport.startsWith("<!doctype html>") &&
      htmlReport.includes("<svg") &&
      htmlReport.includes("visited") &&
      htmlReport.includes(">B2<") &&
      htmlReport.includes(">D2<") &&
      !htmlReport.includes("<script"),
    `files=${htmlFiles.join(",")} head=${htmlReport.slice(0, 120)}`,
  );

  // --- Escape reverts ------------------------------------------------------
  const beforeEsc = await text(C2);
  await dblclick(C2);
  await sleep(120);
  await evaluate(`document.querySelector("td.editing input").value = "1"`);
  await key("td.editing input", "Escape");
  await sleep(250);
  check("Escape leaves the cell untouched", (await text(C2)) === beforeEsc, `C2=${await text(C2)}`);

  // --- Delete clears -------------------------------------------------------
  await evaluate(`document.querySelector(${JSON.stringify(C2)}).click()`);
  await sleep(100);
  await evaluate(
    `document.body.dispatchEvent(new KeyboardEvent("keydown",{key:"Delete",bubbles:true}))`,
  );
  await sleep(300);
  check("Delete clears the selected cell", (await text(C2)) === "");
  await dblclick(C2);
  await sleep(120);
  await evaluate(`document.querySelector("td.editing input").value = "19.9"`);
  await key("td.editing input", "Enter");
  await sleep(300);
  check("value can be typed back", Number(await text(D2)) === 796, `D2=${await text(D2)}`);
  // The grid is patched, not rebuilt. By this point the table has settled, so an
  // edit on a 168-cell sheet has to touch a handful of cells — a rebuild would
  // write every one of them.
  const metaEdit = await text("#sheet-meta");
  const writesEdit = Number((/渲染写入 (\d+) 格/.exec(metaEdit) || [])[1]);
  check(
    "an edit patches the grid instead of rebuilding it",
    writesEdit > 0 && writesEdit <= 20,
    `meta=${metaEdit}`,
  );

  // --- dependency highlight ------------------------------------------------
  await evaluate(`document.querySelector(${JSON.stringify(B2)}).click()`);
  await sleep(300);
  const succCls = await evaluate(`document.querySelector(${JSON.stringify(D2)}).className`);
  check(
    "selecting B2 outlines its dependent",
    String(succCls).includes("hl-succ"),
    `D2 class=${succCls}`,
  );

  // --- undo / redo ---------------------------------------------------------
  await keyWith("z", { ctrlKey: true });
  await sleep(400);
  check("Ctrl+Z undoes the last edit", (await text(C2)) === "", `C2=${await text(C2)}`);
  check("undo recomputes the dependent", (await text(D2)) === "0", `D2=${await text(D2)}`);
  await keyWith("y", { ctrlKey: true });
  await sleep(400);
  check("Ctrl+Y redoes it", (await text(C2)) === "19.9", `C2=${await text(C2)}`);

  // --- CSV export ----------------------------------------------------------
  await evaluate(`document.getElementById("export").click()`);
  await sleep(900);
  const csvFiles = readdirSync(downloads).filter(
    (f) => f.endsWith(".csv") && !f.startsWith("cutoff-trace-"),
  );
  check("CSV file downloaded", csvFiles.length > 0, `dir=${readdirSync(downloads).join(",")}`);
  if (csvFiles.length) {
    const csv = readFileSync(join(downloads, csvFiles[0]), "utf8");
    check("CSV contains headers", csv.includes("SKU") && csv.includes("AMOUNT"));
    check("CSV contains the edited value", /(^|,)40(,|$)/m.test(csv));
  }

  // --- persistence across reload ------------------------------------------
  await sleep(400);
  navigation.length = 0;
  const reloaded = waitForLoad();
  await cdp.send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/` });
  await reloaded;
  await waitFor(gridReady);
  await sleep(150);
  check("workbook restored after reload", (await text(B2)) === "40", `B2=${await text(B2)}`);
  check("restore is announced", (await text("#persist-note")).includes("已存到本地"));

  // --- reset ---------------------------------------------------------------
  await evaluate(`document.getElementById("reset").click()`);
  await sleep(700);
  check("reset brings the demo back", (await text(B2)) === "12", `B2=${await text(B2)}`);

  // --- incremental render on the 100k sheet --------------------------------
  // The headline claim of the patched renderer: an edit on a 3000-cell window
  // writes a handful of nodes, not the whole table.
  await evaluate(`document.querySelector('[data-demo="grid"]').click()`);
  await waitFor(`document.querySelectorAll("#grid td").length >= 2000`, 20000);
  await sleep(400);
  const gridCells = await evaluate(`document.querySelectorAll("#grid td").length`);
  const gridMeta = await text("#sheet-meta");
  check(
    "the 100k demo paints a full window",
    gridCells >= 2000 && gridMeta.includes("100,000"),
    `cells=${gridCells} meta=${gridMeta}`,
  );
  // A full recompute of this sheet visits all 6016 non-empty cells, well past the
  // trace cap: the export must say it kept 512 of them instead of handing back a
  // prefix as if it were the sweep.
  await evaluate(`document.getElementById("trace").click()`);
  await sleep(600);
  const capLog = await text("#log");
  check(
    "the trace export says when it is a prefix",
    capLog.includes("留前 512 格") && capLog.includes("6016"),
    `log=${capLog.slice(0, 200)}`,
  );
  const A1 = 'td[data-c="0"][data-r="0"]';
  const editA1 = async (value) => {
    await dblclick(A1);
    await sleep(150);
    await evaluate(
      `document.querySelector("td.editing input").value = ${JSON.stringify(value)}`,
    );
    await key("td.editing input", "Enter");
    await sleep(500);
  };
  await editA1("123");
  let gridMetaAfter = await text("#sheet-meta");
  let expectedA1 = "123";
  if (gridMetaAfter.includes("整表重建")) {
    // The window can settle one frame after the demo switch (a scrollbar
    // appearing); that one render may rebuild. The next edit must not.
    await editA1("124");
    gridMetaAfter = await text("#sheet-meta");
    expectedA1 = "124";
  }
  const writes100k = Number((/渲染写入 (\d+) 格/.exec(gridMetaAfter) || [])[1]);
  check(
    "an edit on the 100k sheet patches a handful of cells",
    writes100k > 0 && writes100k <= 20 && !gridMetaAfter.includes("整表重建"),
    `meta=${gridMetaAfter}`,
  );
  check("the edited cell shows its new value", (await text(A1)) === expectedA1, `A1=${await text(A1)}`);

  // --- scrolling the 100k sheet --------------------------------------------
  // The horizontal bar drives the same render path as an edit, so a scroll has to
  // move the window (and, on the page, lands in the heading's render time). This
  // check is the functional half: the first visible column index has to grow.
  //
  // Poll instead of one shot: right after a scenario switch the bar may not be
  // scrollable yet (its inner width lands with the next layout), and a scrollLeft
  // written before that is silently dropped.
  const firstCol = () =>
    evaluate(`Number(document.querySelector("#grid td[data-c]").dataset.c)`);
  const beforeScroll = await firstCol();
  let afterScroll = beforeScroll;
  for (let i = 0; i < 40 && afterScroll <= beforeScroll; i++) {
    await evaluate(`(() => {
      const bar = document.querySelector("#hscroll");
      if (bar.scrollWidth > bar.clientWidth && bar.scrollLeft < 200) {
        bar.scrollLeft = 240;
        bar.dispatchEvent(new Event("scroll"));
      }
    })()`);
    await sleep(250);
    afterScroll = await firstCol();
  }
  const scrollMeta = await text("#sheet-meta");
  const barState = await evaluate(`(() => {
    const bar = document.querySelector("#hscroll");
    return [bar.className, bar.scrollWidth, bar.clientWidth, bar.scrollLeft].join("|");
  })()`);
  check(
    "scrolling moves the visible window",
    afterScroll > beforeScroll,
    `first=${beforeScroll} -> ${afterScroll} bar=${barState} meta=${scrollMeta}`,
  );
  check(
    "a scroll re-renders and is timed",
    /渲染 [0-9]+\.[0-9] ms/.test(scrollMeta),
    `meta=${scrollMeta}`,
  );
  // The frame sampler runs for 400ms after a scroll; poll for its number instead
  // of sleeping a guess.
  let fpsMeta = await text("#sheet-meta");
  for (let i = 0; i < 20 && !/滚动中位帧间隔/.test(fpsMeta); i++) {
    await sleep(250);
    fpsMeta = await text("#sheet-meta");
  }
  check(
    "a scroll reports its median frame gap",
    /滚动中位帧间隔 [0-9]+\.[0-9] ms/.test(fpsMeta),
    `meta=${fpsMeta}`,
  );

  // --- paste and fill ------------------------------------------------------
  // Both are one edit as far as the user is concerned, so both go through the
  // engine's batch write and leave one history entry. Column F is empty in the
  // invoice demo, which keeps these assertions independent of the edits above.
  await evaluate(`document.querySelector('[data-demo="invoice"]').click()`);
  await waitFor(
    `/12 × 14/.test(document.getElementById("sheet-meta").textContent)`,
    8000,
  );
  await sleep(300);
  const cellSel = (c, r) => `td[data-c="${c}"][data-r="${r}"]`;
  const cellText = (c, r) => text(cellSel(c, r));
  const pick = async (c, r) => {
    await evaluate(`document.querySelector(${JSON.stringify(cellSel(c, r))}).click()`);
    await sleep(150);
  };
  // A synthetic paste event: same property the browser fills in, so the page's
  // own handler runs end to end (nothing here reaches into internal state).
  const paste = async (target, block) => {
    await evaluate(`(() => {
      const dt = new DataTransfer();
      dt.setData("text/plain", ${JSON.stringify(block)});
      const ev = new Event("paste", { bubbles: true });
      ev.clipboardData = dt;
      (${target}).dispatchEvent(ev);
    })()`);
    await sleep(400);
  };

  // The evaluation panel, before any of the edits below: D2 is `=B2*C2`, so the
  // list has to show the product and both operands with their values.
  await pick(3, 1);
  const stepsD2 = await text("#steps");
  check(
    "the selected formula is expanded into subexpressions with values",
    stepsD2.includes("B2*C2") && stepsD2.includes("238.8") && stepsD2.includes("B2"),
    `steps=${stepsD2.slice(0, 160)}`,
  );
  await pick(0, 0);
  check(
    "a literal cell says there is nothing to expand",
    (await text("#steps")).includes("不是公式"),
    `steps=${(await text("#steps")).slice(0, 120)}`,
  );

  // A formula past the step cap must say it was cut, not draw a prefix that
  // reads as the whole tree. K1 is outside the invoice's data, so nothing that
  // comes later (the D7 slice, the column lint) sees it; the undo puts the cell
  // back anyway.
  await pick(10, 0);
  await evaluate(`(() => {
    const terms = Array.from({ length: 60 }, (_, i) => "A" + (i + 1)).join("+");
    document.getElementById("formula-input").value = "=" + terms;
    document.getElementById("commit").click();
  })()`);
  await sleep(500);
  const cutSteps = await text("#steps");
  check(
    "a formula past the step cap says it was cut",
    cutSteps.includes("只画了前") && cutSteps.includes("96"),
    `steps=${cutSteps.slice(-80)}`,
  );
  await evaluate(`document.getElementById("grid").focus()`);
  await keyWith("z", { ctrlKey: true });
  await sleep(300);

  await pick(5, 0);
  await paste("document", "10\t20\t30");
  const pasted = [cellText(5, 0), cellText(6, 0), cellText(7, 0)];
  check(
    "a pasted row lands across the row it was pasted into",
    (await Promise.all(pasted)).join(",") === "10,20,30",
    `got=${(await Promise.all(pasted)).join(",")}`,
  );

  await pick(5, 1);
  await paste("document", "=F1*2");
  check("a pasted formula evaluates", (await cellText(5, 1)) === "20", `F2=${await cellText(5, 1)}`);
  check(
    "the fill handle sits on the selection corner",
    await evaluate(`(() => {
      const h = document.getElementById("fill-handle");
      return Boolean(h) && !h.classList.contains("hidden") && h.getBoundingClientRect().width > 0;
    })()`),
  );
  const fillTarget = await evaluate(`(() => {
    const r = document.querySelector('td[data-c="5"][data-r="4"]').getBoundingClientRect();
    return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
  })()`);
  await evaluate(`document.getElementById("fill-handle").dispatchEvent(new MouseEvent("mousedown", { bubbles: true }))`);
  await evaluate(
    `document.dispatchEvent(new MouseEvent("mouseup", { bubbles: true, clientX: ${fillTarget.x}, clientY: ${fillTarget.y} }))`,
  );
  await sleep(500);
  const filled = [];
  for (let r = 1; r <= 4; r++) filled.push(await cellText(5, r));
  check(
    "dragging the handle repeats the formula with shifted references",
    filled.join(",") === "20,40,80,160",
    `got=${filled.join(",")}`,
  );
  await keyWith("z", { ctrlKey: true });
  await sleep(500);
  const undone = [];
  for (let r = 1; r <= 4; r++) undone.push(await cellText(5, r));
  check(
    "one undo takes the whole fill back",
    undone.join(",") === "20,,,",
    `got=${undone.join(",")}`,
  );
  check(
    "the log names the fill as one edit",
    (await text("#log")).includes("填充"),
    `log=${(await text("#log")).slice(0, 120)}`,
  );
  // Delete clears the whole rectangle, not just the anchor cell.
  await evaluate(`(() => {
    const q = (s) => document.querySelector(s);
    q('td[data-c="5"][data-r="0"]').dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    q('td[data-c="6"][data-r="0"]').dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    document.dispatchEvent(new MouseEvent("mouseup", { bubbles: true }));
  })()`);
  await sleep(250);
  await keyWith("Delete");
  await sleep(450);
  const clearedRow = [await cellText(5, 0), await cellText(6, 0), await cellText(7, 0)];
  check(
    "Delete clears the whole selection",
    clearedRow.join(",") === ",,30",
    `row=${clearedRow.join(",")}`,
  );
  await keyWith("z", { ctrlKey: true });
  await sleep(450);
  const restoredRow = [await cellText(5, 0), await cellText(6, 0)];
  check(
    "one undo restores the cleared block",
    restoredRow.join(",") === "10,20",
    `row=${restoredRow.join(",")}`,
  );

  // A paste aimed at the formula bar is a text-field paste: the page must leave
  // it alone instead of writing the clipboard into cells.
  await evaluate(`document.getElementById("formula-input").click()`);
  await paste(`document.getElementById("formula-input")`, "999");
  check(
    "a paste aimed at the formula bar does not rewrite cells",
    (await cellText(5, 1)) === "20",
    `F2=${await cellText(5, 1)}`,
  );

  // The dependency slice: the cells D7 is computed from, downloaded as CSV.
  // One assertion that the file exists, one that its contents are the closure.
  await pick(3, 6);
  await evaluate(`document.getElementById("slice").click()`);
  await sleep(900);
  const sliceFiles = readdirSync(downloads).filter((f) => f.startsWith("cutoff-slice-"));
  check(
    "the slice button downloads a slice file",
    sliceFiles.length > 0,
    `dir=${readdirSync(downloads).join(",")}`,
  );
  if (sliceFiles.length) {
    const slice = readFileSync(join(downloads, sliceFiles[0]), "utf8");
    const wanted = ["D2,", "D3,", "D4,", "D5,", "D6,", "D7,"];
    check(
      "the slice holds exactly the cells D7 is computed from",
      wanted.every((s) => slice.includes(s)) && !slice.includes("A1,"),
      slice.slice(0, 200),
    );
  }

  // The static audit: D4 written as a copy of D3's formula breaks the column's
  // pattern, and the panel is where that has to be said.
  await pick(3, 3);
  await evaluate(`(() => {
    document.getElementById("formula-input").value = "=B3*C3";
    document.getElementById("commit").click();
  })()`);
  await sleep(400);
  const lintText = await text("#lint");
  check(
    "the panel names a formula that no longer matches the row above",
    lintText.includes("体检") && lintText.includes("模式"),
    `lint=${lintText}`,
  );

  // --- find ----------------------------------------------------------------
  // The find box highlights every cell whose text or displayed value matches and
  // jumps to the first one; "MB-0" hits the five SKUs in column A.
  await evaluate(`(() => {
    const box = document.getElementById("find");
    box.value = "MB-0";
    box.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true }));
  })()`);
  await sleep(400);
  const findToast = await text("#toast");
  const hitCount = await evaluate(`document.querySelectorAll("#grid td.hit").length`);
  check(
    "find highlights what it matched and says how many",
    /找到 5 格/.test(findToast) && hitCount >= 5,
    `toast=${findToast} hits=${hitCount}`,
  );

  // --- named ranges --------------------------------------------------------
  // The name box turns the current selection into a name, a formula can then use
  // it, and the meta line says what it covers. H1:H3 are overwritten by this
  // block; nothing after it depends on those cells.
  const setCell = async (c, r, value) => {
    await pick(c, r);
    await evaluate(`(() => {
      document.getElementById("formula-input").value = ${JSON.stringify(value)};
      document.getElementById("commit").click();
    })()`);
    await sleep(250);
  };
  await setCell(7, 0, "1");
  await setCell(7, 1, "2");
  await setCell(7, 2, "=H1*2");
  await evaluate(`(() => {
    const q = (s) => document.querySelector(s);
    q('td[data-c="7"][data-r="0"]').dispatchEvent(new MouseEvent("mousedown", { bubbles: true }));
    q('td[data-c="7"][data-r="2"]').dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    const box = document.getElementById("name-input");
    box.value = "预算";
    box.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true }));
  })()`);
  await sleep(400);
  const nameMeta = await text("#sheet-meta");
  check(
    "the name box names the selection and the meta line says what it covers",
    /名称 预算 = H1:H3/.test(nameMeta),
    nameMeta,
  );

  await setCell(7, 4, "=SUM(预算)");
  check(
    "a formula can use the name, and it is the rectangle it stands for",
    (await cellText(7, 4)) === "5",
    `H5=${await cellText(7, 4)}`,
  );

  await evaluate(`(() => {
    const box = document.getElementById("name-input");
    box.value = "A1";
    box.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true }));
  })()`);
  await sleep(300);
  const badName = await text("#toast");
  check(
    "a name that looks like a cell reference is refused",
    /看起来是单元格引用/.test(badName),
    badName,
  );

  await evaluate(`(() => {
    const box = document.getElementById("name-input");
    box.value = "预算";
    document.getElementById("name-remove").click();
  })()`);
  await sleep(300);
  const afterRemove = await text("#sheet-meta");
  check(
    "removing a name takes it back out of the meta line",
    !/名称/.test(afterRemove),
    afterRemove,
  );

  // Opening the slice: same addresses, only the closure, same value.
  await pick(3, 6);
  const valueBefore = await cellText(3, 6);
  await evaluate(`document.getElementById("slice-load").click()`);
  await sleep(700);
  const afterOpen = [await cellText(0, 0), await cellText(3, 6)];
  check(
    "opening a slice keeps its addresses and drops the rest of the sheet",
    afterOpen[0] === "" && afterOpen[1] === valueBefore,
    `A1=${afterOpen[0]} D7=${afterOpen[1]} was=${valueBefore}`,
  );

  // --- the loop, and the engine's own numbers ------------------------------
  // 循环引用 writes =C2 into B2 and =B2 into C2: a two-cell ring, which the grid
  // marks with dashed edges and the panel spells out. A cell beside it must stay
  // unmarked — "on the loop" and "fed by the loop" are different facts.
  await evaluate(`document.querySelector('[data-inject="cycle"]').click()`);
  await sleep(400);
  await pick(1, 1);
  const ringNote = await text("#ring-note");
  check(
    "a cycle is spelled out as the loop it is",
    ringNote.includes("环") && ringNote.includes("B2") && ringNote.includes("C2"),
    `note=${ringNote}`,
  );
  const ringClasses = await evaluate(`(() => {
    const cls = (c, r) => document.querySelector('td[data-c="' + c + '"][data-r="' + r + '"]').className;
    return [cls(1, 1), cls(2, 1), cls(3, 1)];
  })()`);
  check(
    "the loop's cells carry the dashed outline, a cell beside it does not",
    ringClasses[0].includes("ring") &&
      ringClasses[1].includes("ring") &&
      !ringClasses[2].includes("ring"),
    JSON.stringify(ringClasses),
  );
  // The other half of the panel: a cell *fed by* the ring holds a #CYCLE! it did
  // not compute, and the panel has to name the ring member it came from — with the
  // loop, not just the error's name.
  await pick(5, 1);
  await evaluate(`(() => {
    document.getElementById("formula-input").value = "=B2+1";
    document.getElementById("commit").click();
  })()`);
  await sleep(400);
  const causeWhy = await text("#why");
  check(
    "a cell fed by the ring names the ring it came from",
    causeWhy.includes("#CYCLE!") &&
      causeWhy.includes("B2") &&
      causeWhy.includes("环") &&
      causeWhy.includes("→"),
    `why=${causeWhy}`,
  );
  const statsText = await text("#stats");
  check(
    "the engine reports its own bookkeeping",
    /条矩形/.test(statsText) && /最大桶/.test(statsText) && /generation/.test(statsText),
    `stats=${statsText}`,
  );

  // --- the linked report page ----------------------------------------------
  // The README and the footer both point at ./interop.html as "the independent
  // verification you can open". That is only true if the file travels with the
  // page and the console actually links to it, so check both here — against the
  // same web/ directory Pages uploads, not against the repository.
  const footerLink = await evaluate(
    `(() => { const a = document.querySelector('footer a[href="./interop.html"]'); return a ? a.textContent : ""; })()`,
  );
  check(
    "the console links to the cross-engine report",
    footerLink.includes("对拍"),
    `link=${footerLink}`,
  );
  const reportState = await evaluate(`(async () => {
    const res = await fetch("./interop.html");
    if (!res.ok) return "status:" + res.status;
    const body = await res.text();
    const shared = ["93.6%", "5618", "382"].filter((s) => body.includes(s));
    return shared.length === 3 && body.includes("./style.css") ? "ok" : "body:" + shared.join(",");
  })()`);
  check(
    "the report page is served and shares the console's stylesheet and numbers",
    reportState === "ok",
    `report=${reportState}`,
  );

  // --- the narrow window, both pages ---------------------------------------
  // A table that cannot wrap widens the whole document: that is how the console
  // broke at <=1100px once (docs/validation.md, entry 19). Both pages have to
  // stay at window width, so measure scrollWidth rather than trusting the CSS.
  await cdp.send("Emulation.setDeviceMetricsOverride", {
    width: 430,
    height: 900,
    deviceScaleFactor: 1,
    mobile: false,
  });
  await sleep(600);
  const consoleOverflow = await evaluate(
    `document.documentElement.scrollWidth - document.documentElement.clientWidth`,
  );
  check(
    "the console fits a 430px window",
    consoleOverflow <= 1,
    `overflow=${consoleOverflow}px`,
  );
  const reportLoad = waitForLoad();
  await cdp.send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/interop.html` });
  await reportLoad;
  await sleep(400);
  const narrowReport = await evaluate(`(() => {
    const d = document.documentElement;
    return {
      overflow: d.scrollWidth - d.clientWidth,
      sections: document.querySelectorAll(".doc h2").length,
    };
  })()`);
  check(
    "the report page fits a 430px window",
    narrowReport.overflow <= 1,
    `overflow=${narrowReport.overflow}px`,
  );
  check(
    "the report page rendered its sections",
    narrowReport.sections >= 10,
    `h2=${narrowReport.sections}`,
  );

  // The 382-row list is a page of its own: all rows are in the document, and the
  // class filter is what makes the list usable rather than a wall.
  const rowsLoad = waitForLoad();
  await cdp.send("Page.navigate", { url: `http://127.0.0.1:${httpPort}/disagreements.html` });
  await rowsLoad;
  await sleep(400);
  const disagreementRows = await evaluate(`document.querySelectorAll("tbody tr").length`);
  check(
    "the 382-row page lists every disagreement",
    disagreementRows === 382,
    `rows=${disagreementRows}`,
  );
  await evaluate(`(() => {
    const s = document.getElementById("cls");
    s.value = "number differs";
    s.dispatchEvent(new Event("change"));
  })()`);
  await sleep(200);
  const filteredRows = await text("#count");
  check(
    "the row filter keeps only the numeric class",
    filteredRows.includes("15 / 382"),
    `count=${filteredRows}`,
  );

  ws.close();
  browser.kill();
  server.kill();
}

try {
  await main();
} catch (err) {
  failures++;
  // A crash is not a failed check, so it would otherwise leave no annotation at
  // all: job logs need admin rights, annotations do not. Keep the message on one
  // line and short enough to survive an annotation.
  const message = String(err && err.message ? err.message : err)
    .replace(/\r?\n/g, " ")
    .slice(0, 400);
  console.error(`ui smoke test crashed: ${message}`);
  console.log(`::error title=ui smoke crashed::${message}`);
}

for (const dir of [...profiles, downloads]) {
  try {
    rmSync(dir, { recursive: true, force: true });
  } catch {
    /* windows may still hold the profile open */
  }
}

console.log(failures === 0 ? "ui smoke test: PASS" : `ui smoke test: ${failures} failure(s)`);
process.exit(failures === 0 ? 0 : 1);
