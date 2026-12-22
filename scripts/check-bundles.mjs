// Verifies that the committed page bundles were built from the sources that are
// checked in.
//
// Why not compare bytes: the MoonBit compiler formats a few floating point
// literals differently on Windows and on Linux (the `1e+308` in fmt_num becomes a
// different spelling), so a byte diff fails on every non-Windows runner even when
// the bundle is perfectly current.
//
// What this checks instead: build-web.mjs stamps each bundle with a hash of the
// inputs it was built from. This script recomputes that hash from the working
// tree and compares it with the stamp. Same idea as a lock file: it catches "I
// edited a .mbt file and forgot to rebuild", which is the failure that matters.
//
// Usage: node scripts/check-bundles.mjs

import { createHash } from "node:crypto";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { dirname, join, sep } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");

const BUNTLE_INPUTS = ["cutoff", "webui"];
const EXTRA_FILES = ["moon.mod", "scripts/build-web.mjs"];

// Same rule as scripts/build-web.mjs: `*_test.mbt` and `*_wbtest.mbt` never go
// into a bundle, so they must not move its stamp either.
function isBundleInput(name) {
  return (
    name.endsWith(".mbt") &&
    !name.endsWith("_test.mbt") &&
    !name.endsWith("_wbtest.mbt")
  );
}

function walk(dir, out = []) {
  for (const entry of readdirSync(join(root, dir), { withFileTypes: true })) {
    const rel = join(dir, entry.name);
    if (entry.isDirectory()) {
      walk(rel, out);
    } else if (isBundleInput(entry.name)) {
      out.push(rel);
    }
  }
  return out;
}

// Line endings are normalised before hashing so a CRLF checkout and an LF
// checkout of the same commit produce the same digest.
function normalise(text) {
  return text.replace(/\r\n/g, "\n");
}

function sourceHash() {
  const files = [...BUNTLE_INPUTS.flatMap((d) => walk(d)), ...EXTRA_FILES].sort();
  const hash = createHash("sha256");
  for (const rel of files) {
    // The hash input must not contain platform path separators, or a Windows
    // checkout and a Linux checkout of the same commit disagree.
    hash.update(rel.split(sep).join("/"));
    hash.update("\0");
    hash.update(normalise(readFileSync(join(root, rel), "utf8")));
    hash.update("\0");
  }
  return hash.digest("hex").slice(0, 16);
}

const expected = sourceHash();
let failures = 0;

for (const bundle of ["web/vendor/cutoff.mjs", "web/vendor/ui.mjs"]) {
  const path = join(root, bundle);
  if (!existsSync(path)) {
    console.error(`missing ${bundle}`);
    failures++;
    continue;
  }
  const head = normalise(readFileSync(path, "utf8")).slice(0, 600);
  const found = /source-hash: ([0-9a-f]{16})/.exec(head);
  if (!found) {
    console.error(`${bundle} has no source-hash stamp; rebuild with scripts/build-web.mjs`);
    failures++;
  } else if (found[1] !== expected) {
    console.error(
      `${bundle} was built from different sources\n  stamped: ${found[1]}\n  current: ${expected}\n  fix: node scripts/build-web.mjs`,
    );
    failures++;
  }
}

// The two copies next to the bundles are plain file copies, so byte comparison is
// safe here regardless of platform.
for (const name of ["LICENSE", "NOTICE"]) {
  const src = join(root, name);
  const dst = join(root, "web", `${name}.txt`);
  if (!existsSync(dst) || readFileSync(src).compare(readFileSync(dst)) !== 0) {
    console.error(`web/${name}.txt is out of date; run node scripts/build-web.mjs`);
    failures++;
  }
}

if (failures === 0) {
  console.log(`bundles are current (source hash ${expected})`);
}
process.exit(failures === 0 ? 0 : 1);
