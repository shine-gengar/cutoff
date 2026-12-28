// Tiny static file server for the verification console.
//
// ES modules cannot be loaded from file://, so the page needs an origin. This
// server does nothing else: no build step, no proxy, no framework.
//
// Usage: node scripts/serve.mjs [port]

import { createServer } from "node:http";
import { createReadStream, existsSync, statSync } from "node:fs";
import { dirname, extname, isAbsolute, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "web");
const port = Number(process.argv[2] || 8787);

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".woff2": "font/woff2",
};

function send_text(res, status, text) {
  res.writeHead(status, {
    "content-type": "text/plain; charset=utf-8",
    "cache-control": "no-store",
  });
  res.end(text);
}

const server = createServer((req, res) => {
  const method = req.method || "GET";
  if (method !== "GET" && method !== "HEAD") {
    res.writeHead(405, {
      allow: "GET, HEAD",
      "content-type": "text/plain; charset=utf-8",
      "cache-control": "no-store",
    });
    res.end("405");
    return;
  }
  let decoded;
  try {
    decoded = decodeURIComponent((req.url || "/").split("?")[0]);
  } catch {
    send_text(res, 400, "400");
    return;
  }
  if (decoded.includes("\0")) {
    send_text(res, 400, "400");
    return;
  }
  // Resolve the URL under web/ and check the relative path instead of a
  // string prefix: `../secret` and a sibling `web2/` both escape a prefix test.
  const rel = decoded.replace(/^[/\\]+/, "");
  const file = join(root, rel === "" ? "index.html" : rel);
  const inside = relative(root, file);
  if (inside.startsWith("..") || isAbsolute(inside)) {
    send_text(res, 404, "404");
    return;
  }
  let stat;
  try {
    stat = statSync(file);
  } catch {
    send_text(res, 404, "404");
    return;
  }
  if (!stat.isFile()) {
    send_text(res, 404, "404");
    return;
  }
  res.writeHead(200, {
    "content-type": MIME[extname(file).toLowerCase()] || "application/octet-stream",
    "content-length": stat.size,
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
  });
  if (method === "HEAD") {
    res.end();
    return;
  }
  const stream = createReadStream(file);
  stream.on("error", () => {
    // A late read error cannot be turned into a 500 once headers are sent;
    // cut the connection instead of leaving a truncated body looking complete.
    res.destroy();
  });
  stream.pipe(res);
});

server.listen(port, "127.0.0.1", () => {
  console.log(`[serve] http://127.0.0.1:${port}/`);
  if (!existsSync(join(root, "vendor", "cutoff.mjs"))) {
    console.log("[serve] warning: web/vendor/cutoff.mjs missing, run: node scripts/build-web.mjs");
  }
});
