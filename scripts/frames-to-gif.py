"""Assembles the frames captured by make-demo-gif.mjs into an animated GIF.

Usage: python scripts/frames-to-gif.py <frames.json> <out.gif>

frames.json is a list of {path, durationMs, caption?}. The frames are downscaled
to a fixed width, an optional caption bar is drawn at the bottom, quantised to a
shared palette, and written with per-frame durations.
Keeping this in Python instead of Node is deliberate: Pillow's quantiser is much
better than anything hand-rolled, and this is the only place that needs it.
"""

import json
import os
import sys

from PIL import Image, ImageDraw, ImageFont

TARGET_WIDTH = 1000
MAX_COLORS = 128
FONT_CANDIDATES = [
    "C:/Windows/Fonts/msyh.ttc",
    "C:/Windows/Fonts/msyhbd.ttc",
    "C:/Windows/Fonts/simhei.ttf",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
]


def caption_font(size: int):
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except OSError:
                continue
    return None


def add_caption(img: Image.Image, text: str, font) -> Image.Image:
    if not text or font is None:
        return img
    draw = ImageDraw.Draw(img)
    height = 62
    draw.rectangle((0, img.height - height, img.width, img.height), fill=(11, 15, 23))
    draw.text((22, img.height - height + 16), text, font=font, fill=(232, 238, 252))
    return img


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
    font = caption_font(24)
    for item in frames:
        img = Image.open(item["path"]).convert("RGB")
        if img.width > TARGET_WIDTH:
            height = round(img.height * TARGET_WIDTH / img.width)
            img = img.resize((TARGET_WIDTH, height), Image.LANCZOS)
        img = add_caption(img, item.get("caption", ""), font)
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
