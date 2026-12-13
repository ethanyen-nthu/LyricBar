#!/usr/bin/env python3
"""Draws LyricBar's app icon (Resources/AppIcon.svg) and renders AppIcon.png from it.

The mark is an "L": the stem is the play position, the foot is the line being sung, lit in gold
as far as it has been sung, with the lines still to come faint above it. Needs rsvg-convert.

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

# The L, as one outline: outer corner round, inner corner softened.
STEM_X, STEM_W = 322.0, 80.0
TOP, BOTTOM = 262.0, 762.0
FOOT_END = 702.0
SPLIT = 536.0   # how far the line has been sung
R = STEM_W / 2
F = 18.0  # inner fillet

def l_path():
    x0, x1 = STEM_X, STEM_X + STEM_W
    y1 = BOTTOM - STEM_W          # top edge of the foot
    return (
        f"M{x0},{TOP + R} A{R},{R} 0 0 1 {x1},{TOP + R} "
        f"L{x1},{y1 - F} Q{x1},{y1} {x1 + F},{y1} "
        f"L{FOOT_END - R},{y1} A{R},{R} 0 0 1 {FOOT_END - R},{BOTTOM} "
        f"L{x0 + R},{BOTTOM} A{R},{R} 0 0 1 {x0},{BOTTOM - R} Z"
    )

LINES = [(330.0, 470.0, 690.0), (462.0, 470.0, 624.0), (594.0, 470.0, 664.0)]
LH = 52.0

svg = f"""<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
  <linearGradient id="plate" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#2c2c2c"/>
    <stop offset="0.55" stop-color="#1d1d1d"/>
    <stop offset="1" stop-color="#121212"/>
  </linearGradient>
  <radialGradient id="glow" cx="0.5" cy="0.0" r="0.9">
    <stop offset="0" stop-color="#f3d9a2" stop-opacity="0.13"/>
    <stop offset="1" stop-color="#f3d9a2" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="rim" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#ffffff" stop-opacity="0.34"/>
    <stop offset="0.3" stop-color="#ffffff" stop-opacity="0.06"/>
    <stop offset="1" stop-color="#ffffff" stop-opacity="0.0"/>
  </linearGradient>
  <linearGradient id="stem" x1="0" y1="{TOP}" x2="0" y2="{BOTTOM}" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="#fcf3dd"/>
    <stop offset="0.62" stop-color="#efd49a"/>
    <stop offset="1" stop-color="#d9ab4b"/>
  </linearGradient>
  <linearGradient id="sung" x1="340" y1="{TOP}" x2="520" y2="{BOTTOM}" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="#fcf3dd"/>
    <stop offset="0.55" stop-color="#efd49a"/>
    <stop offset="1" stop-color="#d9ab4b"/>
  </linearGradient>
  <linearGradient id="unsung" x1="0" y1="{TOP}" x2="0" y2="{BOTTOM}" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="#77777b"/>
    <stop offset="1" stop-color="#5f5f63"/>
  </linearGradient>
  <clipPath id="sungpart"><rect x="0" y="0" width="{SPLIT}" height="1024"/></clipPath>
  <clipPath id="unsungpart"><rect x="{SPLIT}" y="0" width="{1024 - SPLIT}" height="1024"/></clipPath>
  <filter id="drop" x="-20%" y="-20%" width="140%" height="150%">
    <feGaussianBlur in="SourceAlpha" stdDeviation="20"/>
    <feOffset dy="20"/>
    <feComponentTransfer><feFuncA type="linear" slope="0.55"/></feComponentTransfer>
    <feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge>
  </filter>
  <filter id="lift" x="-10%" y="-10%" width="120%" height="130%">
    <feGaussianBlur in="SourceAlpha" stdDeviation="9"/>
    <feOffset dy="8"/>
    <feComponentTransfer><feFuncA type="linear" slope="0.5"/></feComponentTransfer>
    <feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge>
  </filter>
  <filter id="grain" x="0" y="0" width="100%" height="100%">
    <feTurbulence type="fractalNoise" baseFrequency="0.85" numOctaves="2" seed="7" result="n"/>
    <feColorMatrix in="n" type="matrix" values="0.33 0.33 0.33 0 0  0.33 0.33 0.33 0 0  0.33 0.33 0.33 0 0  0 0 0 0 1"/>
  </filter>
  <clipPath id="body"><path d="{plate()}"/></clipPath>
</defs>
<g filter="url(#drop)"><path d="{plate()}" fill="url(#plate)"/></g>
<path d="{plate(1.5)}" fill="none" stroke="url(#rim)" stroke-width="3"/>
"""
svg += f"""<g filter="url(#lift)">
  <path d="{l_path()}" fill="url(#sung)" clip-path="url(#sungpart)"/>
  <path d="{l_path()}" fill="url(#unsung)" clip-path="url(#unsungpart)"/>
</g>
</svg>
"""
out = ROOT / "Resources" / "AppIcon.svg"
out.write_text(svg)
png = ROOT / "Resources" / "AppIcon.png"
subprocess.run(["rsvg-convert", "-w", "1024", "-h", "1024", str(out), "-o", str(png)], check=True)

# 8 bits cannot hold a smooth dark gradient: it shows as steps. A whisper of noise, the size of
# one level, turns the steps into what the eye reads as a smooth fall-off.
try:
    import numpy as np
    from PIL import Image
    im = np.asarray(Image.open(png).convert("RGBA")).astype(np.float32)
    rng = np.random.default_rng(7)
    noise = rng.normal(0.0, 1.1, im.shape[:2])[..., None]
    solid = (im[..., 3:4] > 250).astype(np.float32)
    im[..., :3] = np.clip(im[..., :3] + noise * solid, 0, 255)
    Image.fromarray(im.round().astype(np.uint8), "RGBA").save(png)
except ImportError:
    print("numpy or Pillow is missing: the icon was drawn without its dither")
print("wrote", out)
