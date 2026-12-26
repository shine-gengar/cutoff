// Check the *deployed* site, not the working tree.
//
// Usage:
//   node scripts/verify-live.mjs [base-url]
//
// Default base URL is the published console. Requires Node >= 22 for the global
// WebSocket, and a Chromium-based browser (MSEDGE / CHROME override the search).
//
// This is deliberately not a CI job: it talks to the public site, so a DNS blip or
// a GitHub Pages hiccup would turn the build red for a reason that has nothing to
// do with the code. Run it after a deploy, or before quoting a live URL anywhere.
//
// It answers four questions that only the deployed artifact can answer:
//   1. does the footer say a version at all (the page reads it from the bundle)?
//   2. does the why panel still name the stop the README promises?
//   3. do the two protocol commands work against the *deployed* bundle?
//   4. do the two report pages still carry the numbers the docs quote?

import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const BASE = (process.argv[2] ?? "https://shine-gengar.github.io/cutoff/").replace(/\/?$/, "/");
const httpPort = 9501;
const debugPort = 9502;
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

let failures = 0;
function check(name, ok, detail = "") {
  console.log(`  ${ok ? "ok  " : "FAIL"} ${name}${ok || !detail ? "" : ` — ${detail}`}`);
  if (!ok) failures++;
}

class Session {
  constructor(ws) {
    this.ws = ws;
    this.seq = 0;
    this.pending = new Map();
    ws.addEventListener("message", (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.id && this.pending.has(msg.id)) {
        const { resolve } = this.pending.get(msg.id);
        this.pending.delete(msg.id);
        resolve(msg.result ?? { error: msg.error });
      }
    });
  }

  send(method, params = {}) {
    const id = ++this.seq;
    this.ws.send(JSON.stringify({ id, method, params }));
    return new Promise((resolve) => this.pending.set(id, { resolve }));
  }

  async evaluate(expression) {
    const r = await this.send("Runtime.evaluate", {
      expression,
      awaitPromise: true,
      returnByValue: true,
    });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.text ?? "evaluate failed");
    return r.result?.value;
  }

  async text(selector) {
    return this.evaluate(
      `(() => { const el = document.querySelector(${JSON.stringify(selector)}); return el ? el.textContent : ""; })()`,
    );
  }

  async waitFor(expression, timeout = 15000) {
    const deadline = Date.now() + timeout;
    while (Date.now() < deadline) {
      if (await this.evaluate(expression)) return true;
      await sleep(100);
    }
    return false;
  }

  async goto(url, attempts = 4) {
    // GitHub Pages edges occasionally answer 503; retry while the response is
    // not OK or the browser landed on the 503 page.
    for (let i = 1; i <= attempts; i++) {
      let retry = false;
      try {
        const res = await fetch(url, { cache: "no-store" });
        retry = !res.ok;
      } catch {
        retry = true;
      }
      if (!retry) {
        await this.send("Page.navigate", { url });
        await sleep(400);
        await this.waitFor(`document.readyState === "complete"`, 20000);
        const unavailable = await this.evaluate(
          `document.title.includes("503") || /Service Temporarily Unavailable/i.test(document.body?.innerText || "")`,
        );
        if (!unavailable) return;
      }
      if (i < attempts) await sleep(1000 * i);
    }
    throw new Error(`could not load ${url} after ${attempts} attempts`);
  }
}

const profile = mkdtempSync(join(tmpdir(), "cutoff-live-"));

// Windows keeps the profile directory locked for a moment after the browser is
// killed, and a failed `rmSync` would turn a green run red. Cleanup is best
// effort; the exit code is about the checks.
function cleanup() {
  try {
    rmSync(profile, { recursive: true, force: true, maxRetries: 3 });
  } catch {
    // the temp directory stays behind; the OS will take it eventually
  }
}

const browser = spawn(
  browserPath,
  [
    "--headless=new",
    "--disable-gpu",
    "--no-first-run",
    "--no-default-browser-check",
    `--remote-debugging-port=${debugPort}`,
    `--user-data-dir=${profile}`,
    "about:blank",
  ],
  { stdio: ["ignore", "ignore", "pipe"] },
);

let wsUrl = null;
for (let i = 0; i < 120 && !wsUrl; i++) {
  try {
    const list = await (await fetch(`http://127.0.0.1:${debugPort}/json/list`)).json();
    wsUrl = list.find((t) => t.type === "page")?.webSocketDebuggerUrl ?? null;
  } catch {
    // not up yet
  }
  if (!wsUrl) await sleep(250);
}
if (!wsUrl) {
  browser.kill();
  cleanup();
  console.log("FAIL: the browser never exposed a debugging endpoint");
  process.exit(1);
}

const ws = new WebSocket(wsUrl);
await new Promise((resolve, reject) => {
  ws.addEventListener("open", resolve, { once: true });
  ws.addEventListener("error", reject, { once: true });
});
const cdp = new Session(ws);
await cdp.send("Page.enable");
await cdp.send("Runtime.enable");

const stamp = Date.now();
console.log(`verifying ${BASE}\n`);

// 1. the console loads and names a version
await cdp.goto(`${BASE}?v=${stamp}`);
await cdp.waitFor(`document.querySelectorAll("#grid td").length > 0`);
await sleep(500);
const badges = await cdp.text(".badges");
const version = /v(\d+\.\d+\.\d+)/.exec(badges)?.[1] ?? null;
check("the console renders and the footer names a version", version !== null, badges);

// 2. the why panel still answers the question the README opens with
await cdp.evaluate(`document.querySelector('td[data-c="2"][data-r="0"]').click()`);
await sleep(300);
const why = await cdp.text("#why");
check(
  "clicking C1 names the stop B1",
  why.includes("B1") && why.includes("跳过"),
  why,
);

// 3. the protocol commands work against the deployed bundle
const protocol = await cdp.evaluate(`(async () => {
  const m = await import(new URL("vendor/cutoff.mjs", location.href).href);
  m.cutoff_api("new\\t3\\t2");
  m.cutoff_api("set\\t0\\t0\\t3");
  m.cutoff_api("set\\t1\\t0\\t=A1*2");
  const explained = JSON.parse(m.cutoff_api("explain\\t1\\t0"));
  m.cutoff_api("set\\t0\\t0\\t=B1");
  const ring = JSON.parse(m.cutoff_api("cycle\\t0\\t0"));
  return { explained, ring };
})()`);
check(
  "explain returns the formula walk on the deployed bundle",
  protocol?.explained?.steps?.[0]?.value === "6",
  JSON.stringify(protocol?.explained ?? null).slice(0, 120),
);
check(
  "cycle returns the ring on the deployed bundle",
  Array.isArray(protocol?.ring?.ring) && protocol.ring.ring.join(",") === "A1,B1",
  JSON.stringify(protocol?.ring ?? null).slice(0, 120),
);

// 4. the report pages still carry the numbers the documents quote
await cdp.goto(`${BASE}disagreements.html?v=${stamp}`);
const rows = await cdp.evaluate(`document.querySelectorAll("tbody tr").length`);
check("the 382-row disagreement page lists every row", rows === 382, `rows=${rows}`);

await cdp.goto(`${BASE}interop.html?v=${stamp}`);
const interop = await cdp.text("body");
check(
  "the interop page names the published version and the headline number",
  /cutoff@\d+\.\d+\.\d+/.test(interop) && interop.includes("93.6%"),
  interop.slice(0, 80),
);

ws.close();
browser.kill();
await new Promise((resolve) => {
  if (browser.exitCode !== null) {
    resolve();
  } else {
    browser.once("exit", resolve);
    setTimeout(resolve, 2000);
  }
});
cleanup();
console.log(`\n${failures ? `FAIL: ${failures} check(s)` : "all checks passed"} — version ${version ?? "?"}`);
process.exit(failures ? 1 : 0);
