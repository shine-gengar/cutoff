"""Records `docs/demo.gif` by driving the real page, without Node.

`scripts/make-demo-gif.mjs` does the same thing through the DevTools protocol with
Node. This one uses Playwright, so it runs where Node is not installed but Python
is: it serves `web/` over localhost (the page is ES modules, so `file://` needs
extra flags and behaves differently), drives Edge/Chrome with real clicks and
keystrokes, and hands the frames to `scripts/frames-to-gif.py` for the palette and
the GIF encoding.

Usage:
  python scripts/make-demo-gif.py [--browser msedge|chrome|chromium]
"""

from __future__ import annotations

import argparse
import functools
import http.server
import json
import shutil
import socketserver
import sys
import threading
from pathlib import Path

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
WEB = ROOT / "web"
FRAMES = ROOT / "_build" / "gif-frames"
OUT = ROOT / "docs" / "demo.gif"


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, fmt, *args):  # noqa: A003 - the stdlib signature
        pass


def serve() -> tuple[socketserver.TCPServer, int]:
    handler = functools.partial(Quiet, directory=str(WEB))
    server = socketserver.TCPServer(("127.0.0.1", 0), handler)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server, port


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--browser", default="msedge", help="msedge, chrome or chromium")
    parser.add_argument("--width", type=int, default=1500)
    parser.add_argument("--height", type=int, default=1000)
    args = parser.parse_args()

    shutil.rmtree(FRAMES, ignore_errors=True)
    FRAMES.mkdir(parents=True)
    server, port = serve()
    shots: list[dict] = []

    def shot(page, name: str, duration: int = 900) -> None:
        path = FRAMES / f"{len(shots) + 1:02d}-{name}.png"
        page.screenshot(path=str(path))
        shots.append({"path": str(path), "durationMs": duration})
        print(f"  {path.name}")

    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel=args.browser, headless=True)
        page = browser.new_page(viewport={"width": args.width, "height": args.height})
        page.goto(f"http://127.0.0.1:{port}/")
        page.wait_for_selector("#grid td[data-r='0'][data-c='0']")
        page.wait_for_timeout(600)
        shot(page, "landing", 1600)

        # A real double-click, a real select-all and real keystrokes: the demo has
        # to show the console being used, not a set of pages side by side. A1 heads
        # the chain, and B1 = A1-A1+5 does not change when A1 does, so this edit is
        # where early cutoff shows: the recompute stops right there.
        page.dblclick("td[data-c='0'][data-r='0']")
        page.wait_for_selector("td.editing input")
        page.keyboard.press("Control+a")
        page.keyboard.type("7", delay=140)
        shot(page, "typing", 900)
        page.keyboard.press("Enter")
        page.wait_for_timeout(500)
        shot(page, "cutoff-stopped", 2000)

        # The invoice: one edit, seven cells recomputed.
        page.click("[data-demo='invoice']")
        page.wait_for_timeout(600)
        shot(page, "invoice", 1200)
        page.dblclick("td[data-c='1'][data-r='1']")
        page.wait_for_selector("td.editing input")
        page.keyboard.press("Control+a")
        page.keyboard.type("40", delay=90)
        page.keyboard.press("Enter")
        page.wait_for_timeout(400)
        shot(page, "invoice-edited", 1600)

        # A dragged rectangle: the heading reports its size and the sum of the
        # numbers inside, which is the part of a spreadsheet people use daily.
        first = page.locator("td[data-c='0'][data-r='1']")
        last = page.locator("td[data-c='3'][data-r='8']")
        first.hover()
        page.mouse.down()
        last.hover()
        page.mouse.up()
        page.wait_for_timeout(400)
        shot(page, "selection", 1800)

        # 100,000 cells: the render still writes one cell.
        page.click("[data-demo='grid']")
        page.wait_for_selector("td[data-c='0'][data-r='0']")
        page.wait_for_timeout(900)
        shot(page, "grid", 1400)
        page.click("td[data-c='0'][data-r='0']")
        page.keyboard.type("9")
        page.keyboard.press("Enter")
        page.wait_for_timeout(500)
        shot(page, "grid-edited", 1600)

        browser.close()

    server.shutdown()
    manifest = FRAMES / "frames.json"
    manifest.write_text(json.dumps(shots, indent=2), encoding="utf-8")
    subprocess_check = __import__("subprocess").run(
        [sys.executable, str(ROOT / "scripts" / "frames-to-gif.py"), str(manifest), str(OUT)],
        check=False,
    )
    if subprocess_check.returncode != 0:
        return subprocess_check.returncode
    print(f"  docs/demo.gif  {OUT.stat().st_size // 1024} kB  ({len(shots)} frames)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
