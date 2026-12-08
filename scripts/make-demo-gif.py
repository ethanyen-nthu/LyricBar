#!/usr/bin/env python3
"""Joins the numbered frames the screenshot runner writes (frame-0000.png ...) into one
looping GIF, and an animated WebP that is smaller and smoother.

Usage: scripts/make-demo-gif.py <frames-folder> <out-folder> [fps] [width]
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
    width = int(sys.argv[4]) if len(sys.argv) > 4 else 640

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

    # GIF: one palette shared by every frame keeps the colours steady and the file smaller.
    step = max(1, len(frames) // 12)
    sample = frames[::step][:12]
    strip = Image.new("RGB", (width, frames[0].height * len(sample)))
    for i, frame in enumerate(sample):
        strip.paste(frame, (0, i * frames[0].height))
    palette = strip.quantize(colors=96, method=Image.Quantize.MEDIANCUT)
    gif_frames = [f.quantize(palette=palette, dither=Image.Dither.FLOYDSTEINBERG) for f in frames]
    gif = out_dir / "demo.gif"
    gif_frames[0].save(
        gif, save_all=True, append_images=gif_frames[1:], duration=duration, loop=0, optimize=False, disposal=1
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
