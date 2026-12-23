#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
"""Draws LyricBar's app icon (Resources/AppIcon.svg) and renders AppIcon.png from it.

The mark is an "L" folded from one white ribbon: the foot is the line being sung, brightening towards
its end. Needs rsvg-convert. BrandMark.swift draws the same shapes in the app.

    python3 scripts/make-icon.py
"""
import math, subprocess, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
N = 5.0          # the plate's corner: a superellipse, the shape macOS icons use
HALF = 412.0     # the plate is 824 wide, centred on 512

def plate(inset=0.0, steps=360):
    a = HALF - inset
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        x = 512 + a * math.copysign(abs(c) ** (2 / N), c)
        y = 512 + a * math.copysign(abs(s) ** (2 / N), s)
        pts.append((x, y))
    return "M" + " L".join(f"{x:.2f},{y:.2f}" for x, y in pts) + " Z"

# The L, folded from one white ribbon: the stem falls into shadow at the fold and the foot, the line
# being sung, grows brighter towards its end. Two shapes that meet along the fold.
X0, X1 = 338.0, 450.0          # the stem's edges
TOP, BOTTOM = 252.0, 772.0
END = 726.0                    # where the foot ends
W = X1 - X0
R = W / 2
FOOT = BOTTOM - W              # top edge of the foot

STEM = f"M{X0},{TOP + R} A{R},{R} 0 0 1 {X1},{TOP + R} L{X1},{FOOT} L{X0},{BOTTOM} Z"
ARM = f"M{X0},{BOTTOM} L{X1},{FOOT} L{END - R},{FOOT} A{R},{R} 0 0 1 {END - R},{BOTTOM} Z"

RIBBON = f"""  <linearGradient id="stem" gradientUnits="userSpaceOnUse" x1="{X0}" y1="{TOP}" x2="{X0 + 60}" y2="{BOTTOM}">
    <stop offset="0" stop-color="#ffffff"/>
    <stop offset="0.6" stop-color="#f4f4f6"/>
    <stop offset="1" stop-color="#d9d9de"/>
  </linearGradient>
  <linearGradient id="arm" gradientUnits="userSpaceOnUse" x1="{X0 + 20}" y1="0" x2="{END}" y2="0">
    <stop offset="0" stop-color="#6f6f77"/>
    <stop offset="0.3" stop-color="#a5a5ad"/>
    <stop offset="0.7" stop-color="#e6e6ea"/>
    <stop offset="1" stop-color="#ffffff"/>
  </linearGradient>
"""

svg = f"""<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
  <linearGradient id="plate" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#2c2c2f"/>
    <stop offset="0.5" stop-color="#19191b"/>
    <stop offset="1" stop-color="#0c0c0e"/>
  </linearGradient>
  <linearGradient id="rim" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#ffffff" stop-opacity="0.4"/>
    <stop offset="0.3" stop-color="#ffffff" stop-opacity="0.07"/>
    <stop offset="1" stop-color="#ffffff" stop-opacity="0.02"/>
  </linearGradient>
{RIBBON}  <filter id="drop" color-interpolation-filters="sRGB" x="-20%" y="-20%" width="140%" height="150%">
    <feGaussianBlur in="SourceAlpha" stdDeviation="20"/>
    <feOffset dy="20"/>
    <feComponentTransfer><feFuncA type="linear" slope="0.55"/></feComponentTransfer>
    <feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge>
  </filter>
  <filter id="lift" color-interpolation-filters="sRGB" x="-30%" y="-30%" width="160%" height="170%">
    <feGaussianBlur in="SourceAlpha" stdDeviation="14"/>
    <feOffset dy="12"/>
    <feComponentTransfer><feFuncA type="linear" slope="0.6"/></feComponentTransfer>
    <feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge>
  </filter>
</defs>
<g filter="url(#drop)"><path d="{plate()}" fill="url(#plate)"/></g>
<path d="{plate(1.5)}" fill="none" stroke="url(#rim)" stroke-width="3"/>
<g filter="url(#lift)">
  <path d="{ARM}" fill="url(#arm)"/>
  <path d="{STEM}" fill="url(#stem)"/>
</g>
</svg>
"""
out = ROOT / "Resources" / "AppIcon.svg"
out.write_text(svg)
png = ROOT / "Resources" / "AppIcon.png"
subprocess.run(["rsvg-convert", "-w", "1024", "-h", "1024", str(out), "-o", str(png)], check=True)

# 8 bits cannot hold a smooth dark gradient: it shows as steps, and as each colour steps at its own
# height, faintly tinted ones. So the plate's gradient is worked out exactly and rounded with a
# whisper of noise, which the eye reads as a smooth fall-off.
try:
    import numpy as np
    from PIL import Image
    im = np.asarray(Image.open(png).convert("RGBA")).astype(np.float32)
    stops = [(0.0, (0x2c, 0x2c, 0x2f)), (0.5, (0x19, 0x19, 0x1b)), (1.0, (0x0c, 0x0c, 0x0e))]
    t = np.clip((np.arange(1024) + 0.5 - 100) / 824, 0, 1)
    exact = np.stack([np.interp(t, [a for a, _ in stops], [c[k] for _, c in stops]) for k in range(3)], axis=1)
    exact = np.repeat(exact[:, None, :], 1024, axis=1)
    plain = (im[..., 3] > 254) & (np.abs(im[..., :3] - exact).max(axis=2) < 1.6)
    noise = np.random.default_rng(7).triangular(-1.0, 0.0, 1.0, im.shape[:2])[..., None]
    im[..., :3] = np.where(plain[..., None], np.clip(exact + noise, 0, 255), im[..., :3])
    art = Image.fromarray(im.round().astype(np.uint8), "RGBA")
    art.save(png)
    # The download page's copies, cropped closer to the plate.
    site = ROOT / "docs" / "site"
    art.crop((54, 36, 970, 952)).resize((256, 256), Image.LANCZOS).save(site / "icon.png", optimize=True)
    art.crop((98, 98, 926, 926)).resize((32, 32), Image.LANCZOS).save(site / "favicon.png", optimize=True)
except ImportError:
    print("numpy or Pillow is missing: the icon was drawn without its dither, and the site's copies were left alone")
print("wrote", out)

# The icon for macOS 26 and later, in Icon Composer's format (Resources/AppIcon.icon). From macOS 26
# the system draws the plate, its edge light and the shadow itself, and puts any icon that does not
# bring this format inside a grey plate of its own. So this one is only the plate's colour and the
# "L" as a layer, on the full 1024 square, at the size it has on the plate (824 wide) scaled up to it.
import json
SCALE = 1024 / 824
layer = f"""<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
{RIBBON}</defs>
<g transform="translate(512 512) scale({SCALE:.7f}) translate(-512 -512)">
  <path d="{ARM}" fill="url(#arm)"/>
  <path d="{STEM}" fill="url(#stem)"/>
</g>
</svg>
"""
icon_dir = ROOT / "Resources" / "AppIcon.icon"
(icon_dir / "Assets").mkdir(parents=True, exist_ok=True)
layer_svg = ROOT / "build-icon-layer.svg"
layer_svg.write_text(layer)
subprocess.run(["rsvg-convert", "-w", "1024", "-h", "1024", str(layer_svg), "-o", str(icon_dir / "Assets" / "L.png")], check=True)
layer_svg.unlink()
(icon_dir / "icon.json").write_text(json.dumps({
    "fill": {"solid": "srgb:0.09412,0.09412,0.10196,1.00000"},
    "groups": [{
        "layers": [{"image-name": "L.png", "name": "L", "glass": False}],
        "shadow": {"kind": "neutral", "opacity": 0.5},
        "translucency": {"enabled": False, "value": 0.5},
    }],
    "supported-platforms": {"squares": "shared"},
}, indent=2) + "\n")
print("wrote", icon_dir)
