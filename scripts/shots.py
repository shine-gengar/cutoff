"""Refreshes the page images (`web/og.png`, `docs/*.png`, `docs/demo.gif`) without Node.

The console is a static site of ES modules, so a screenshot is one headless
browser run with `--allow-file-access-from-files`; no server and no Node needed.
Every frame is a real navigation of a real URL state (`?demo=...&edit=...`), not a
drawing, which is the same promise `scripts/make-demo-gif.mjs` makes — that script
drives the browser over the DevTools protocol and can submit keystrokes, this one
can only land on a URL. Use the Node script when you have Node and want the typing
captured; use this one when you do not.

Each capture gets its own throw-away profile directory: the page autosaves to
localStorage, and a reused profile would restore that workbook instead of loading
the scenario in the URL.

Usage:
  python scripts/shots.py            # og.png and docs/screenshot-grid.png
  python scripts/shots.py --gif      # also rebuild docs/demo.gif
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PAGE = (ROOT / "web" / "index.html").as_uri()

BROWSERS = [
    os.environ.get("MSEDGE"),
    os.environ.get("CHROME"),
    "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe",
    "C:/Program Files/Microsoft/Edge/Application/msedge.exe",
    "C:/Program Files/Google/Chrome/Application/chrome.exe",
    "/usr/bin/google-chrome",
    "/usr/bin/chromium-browser",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
]

# name, query, width, height
SHOTS = [
    ("web/og.png", "", 1500, 1000),
    # After an edit, not on first load: the heading then says how few cells the
    # render touched, which is the number the README quotes.
    ("docs/screenshot-grid.png", "?demo=grid&edit=A1=9", 1500, 1000),
]

# file stem, query, duration in the GIF
FRAMES = [
    ("1-landing", "", 2000),
    ("2-invoice", "?demo=invoice", 1200),
    ("3-invoice-edited", "?demo=invoice&edit=B2=40", 2000),
    ("4-grid", "?demo=grid", 1200),
    ("5-grid-edited", "?demo=grid&edit=A1=9", 2000),
]


def browser() -> str:
    for candidate in BROWSERS:
        if candidate and Path(candidate).exists():
            return candidate
    raise SystemExit(
        "no Chromium-based browser found (set MSEDGE or CHROME to point at one)"
    )


def capture(exe: str, query: str, out: Path, width: int, height: int) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="cutoff-shot-") as profile:
        result = subprocess.run(
            [
                exe,
                "--headless=new",
                "--disable-gpu",
                "--no-first-run",
                "--no-default-browser-check",
                "--allow-file-access-from-files",
                f"--user-data-dir={profile}",
                f"--window-size={width},{height}",
                # Long enough for the deferred demo load and the first paint.
                "--virtual-time-budget=8000",
                f"--screenshot={out}",
                PAGE + query,
            ],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
    if not out.exists():
        raise SystemExit(f"{query or '/'}: no screenshot ({result.stderr[:400]})")
    print(f"  {out.relative_to(ROOT)}  {out.stat().st_size // 1024} kB  {query or '/'}")


def main() -> int:
    exe = browser()
    print(f"browser: {exe}")
    for name, query, width, height in SHOTS:
        capture(exe, query, ROOT / name, width, height)

    if "--gif" in sys.argv:
        frames_dir = ROOT / "_build" / "gif-frames"
        shutil.rmtree(frames_dir, ignore_errors=True)
        frames_dir.mkdir(parents=True)
        manifest = []
        for stem, query, duration in FRAMES:
            path = frames_dir / f"{stem}.png"
            capture(exe, query, path, 1500, 1000)
            manifest.append({"path": str(path), "durationMs": duration})
        manifest_path = frames_dir / "frames.json"
        manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        subprocess.run(
            [
                sys.executable,
                str(ROOT / "scripts" / "frames-to-gif.py"),
                str(manifest_path),
                str(ROOT / "docs" / "demo.gif"),
            ],
            check=True,
        )
        print(f"  docs/demo.gif  {(ROOT / 'docs' / 'demo.gif').stat().st_size // 1024} kB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
