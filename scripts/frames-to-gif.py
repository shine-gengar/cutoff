"""Assembles the frames captured by make-demo-gif.mjs into an animated GIF.

Usage: python scripts/frames-to-gif.py <frames.json> <out.gif>

frames.json is a list of {path, durationMs}. The frames are downscaled to a fixed
width, quantised to a shared palette, and written with per-frame durations.
Keeping this in Python instead of Node is deliberate: Pillow's quantiser is much
better than anything hand-rolled, and this is the only place that needs it.
"""

import json
import os
import sys

from PIL import Image

TARGET_WIDTH = 1000
MAX_COLORS = 128


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: frames-to-gif.py <frames.json> <out.gif>", file=sys.stderr)
        return 2
    manifest_path, out_path = sys.argv[1], sys.argv[2]
    with open(manifest_path, "r", encoding="utf-8") as handle:
        frames = json.load(handle)
    if not frames:
        print("no frames", file=sys.stderr)
        return 1

    images = []
    durations = []
    for item in frames:
        img = Image.open(item["path"]).convert("RGB")
        if img.width > TARGET_WIDTH:
            height = round(img.height * TARGET_WIDTH / img.width)
            img = img.resize((TARGET_WIDTH, height), Image.LANCZOS)
        images.append(img)
        durations.append(int(item["durationMs"]))

    base = images[0].quantize(colors=MAX_COLORS, method=Image.MEDIANCUT, dither=Image.FLOYDSTEINBERG)
    prepared = [base]
    for img in images[1:]:
        prepared.append(
            img.quantize(palette=base, dither=Image.FLOYDSTEINBERG)
        )

    os.makedirs(os.path.dirname(out_path) or ".", exist_ok=True)
    prepared[0].save(
        out_path,
        save_all=True,
        append_images=prepared[1:],
        duration=durations,
        loop=0,
        optimize=True,
        disposal=2,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
