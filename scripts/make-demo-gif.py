#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
"""Joins the numbered frames the screenshot runner writes (frame-0000.png ...) into one
looping GIF, and an animated WebP that is smaller and smoother.

Usage: scripts/make-demo-gif.py <frames-folder> <out-folder> [fps] [width] [gif-colours]
Needs Pillow:  python3 -m pip install pillow
"""
import sys
from pathlib import Path

from PIL import Image


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    frames_dir, out_dir = Path(sys.argv[1]), Path(sys.argv[2])
    fps = float(sys.argv[3]) if len(sys.argv) > 3 else 10.0
    width = int(sys.argv[4]) if len(sys.argv) > 4 else 560
    colors = int(sys.argv[5]) if len(sys.argv) > 5 else 56

    files = sorted(frames_dir.glob("frame-*.png"))
    if not files:
        print(f"no frames in {frames_dir}")
        return 1
    out_dir.mkdir(parents=True, exist_ok=True)

    frames = []
    for path in files:
        image = Image.open(path).convert("RGB")
        height = round(image.height * width / image.width)
        frames.append(image.resize((width, height), Image.LANCZOS))
    duration = int(round(1000 / fps))

    # GIF: one palette shared by every frame keeps the colours steady, and no dithering keeps
    # the soft gradients from turning into noise, which is what makes a GIF of this kind huge.
    step = max(1, len(frames) // 16)
    sample = frames[::step][:16]
    strip = Image.new("RGB", (width, frames[0].height * len(sample)))
    for i, frame in enumerate(sample):
        strip.paste(frame, (0, i * frames[0].height))
    palette = strip.quantize(colors=colors, method=Image.Quantize.MEDIANCUT)
    gif_frames = [f.quantize(palette=palette, dither=Image.Dither.NONE) for f in frames]
    gif = out_dir / "demo.gif"
    gif_frames[0].save(
        gif, save_all=True, append_images=gif_frames[1:], duration=duration, loop=0, optimize=True, disposal=1
    )
    print(f"{gif}: {gif.stat().st_size / 1e6:.1f} MB, {len(frames)} frames at {fps:g} fps, {width} px wide")

    webp = out_dir / "demo.webp"
    frames[0].save(
        webp, save_all=True, append_images=frames[1:], duration=duration, loop=0, quality=72, method=4
    )
    print(f"{webp}: {webp.stat().st_size / 1e6:.1f} MB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
