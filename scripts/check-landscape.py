"""Checks the landscape table in docs/comparison.md against the registry.

The table lists a dozen neighbouring projects with a version each. Hand-typed
versions go stale silently, so this script reads the table, asks mooncakes for the
current version of every module it names, and reports what moved: a module that is
newer, one that is gone, or one that cannot be reached.

The download counts in the same column are not checked: the public API does not
return them (only the website shows them), so the doc says they are a snapshot.

Usage:
  python scripts/check-landscape.py           # report, exit 1 if anything moved
  python scripts/check-landscape.py --quiet   # only the exit code
"""

from __future__ import annotations

import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOC = ROOT / "docs" / "comparison.md"
API = "https://mooncakes.io/api/v0/modules/"

ROW = re.compile(
    r"^\|\s*\**\s*`([^`]+)`\s*\**\s*\|\s*\**\s*([0-9][0-9A-Za-z.\-]*)\s*/"
)


def fetch(module: str) -> str | None:
    request = urllib.request.Request(
        API + module, headers={"User-Agent": "cutoff-landscape", "Accept": "application/json"}
    )
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return json.load(response).get("version")
    except urllib.error.HTTPError as err:
        return None if err.code == 404 else f"HTTP {err.code}"
    except OSError as err:
        return f"unreachable: {err}"


def main() -> int:
    quiet = "--quiet" in sys.argv
    rows = []
    for line in DOC.read_text(encoding="utf-8").splitlines():
        match = ROW.match(line)
        if match:
            rows.append((match.group(1), match.group(2)))
    if not rows:
        print("no rows parsed from docs/comparison.md", file=sys.stderr)
        return 2

    stale = 0
    for module, listed in rows:
        current = fetch(module)
        if current is None:
            stale += 1
            if not quiet:
                print(f"  gone       {module} (listed {listed})")
        elif current.startswith("HTTP ") or current.startswith("unreachable"):
            stale += 1
            if not quiet:
                print(f"  {current:<10} {module}")
        elif current != listed:
            stale += 1
            if not quiet:
                print(f"  moved      {module}: {listed} -> {current}")
        elif not quiet:
            print(f"  ok         {module} {listed}")
    if not quiet:
        print(f"{len(rows)} rows, {stale} need attention")
    return 1 if stale else 0


if __name__ == "__main__":
    raise SystemExit(main())
