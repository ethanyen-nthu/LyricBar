#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
"""Finds a setting that nothing reads. Every stored setting in Preferences.swift must be used by
code outside Preferences.swift and outside the places that only show it as a control."""
import re, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
prefs = (root / "Sources/LyricBar/Preferences.swift").read_text()

# The stored properties of the Preferences struct: "    var name = ..." / "    var name: Type = ..."
start = prefs.index("struct Preferences")
body = prefs[start:]
end = body.index("init(from")
names = re.findall(r"^    var (\w+)\b", body[:end], re.M)
names.remove("defaultsGiven")  # bookkeeping for the decoder in Preferences.swift, not a setting

sources = [p for p in (root / "Sources").rglob("*.swift") if p.name != "Preferences.swift"]
texts = {p: p.read_text() for p in sources}

unused = []
for name in names:
    pattern = re.compile(r"\b" + re.escape(name) + r"\b")
    readers = []
    for p, t in texts.items():
        if p.name in ("SettingsView.swift", "SoundAndAppsSettings.swift"):
            # A binding that only draws the control ($store.prefs.name) is not a reader.
            stripped = re.sub(r"\$store\.prefs\.\w+|\$prefs\.\w+|\$\w+\.prefs\.\w+", "", t)
            if pattern.search(stripped):
                readers.append(p.name)
        elif pattern.search(t):
            readers.append(p.name)
    if not readers:
        unused.append(name)

if unused:
    print("Settings that nothing reads (they do nothing):")
    for name in unused:
        print("  -", name)
    sys.exit(1)
print(f"OK: all {len(names)} settings are read by something.")
