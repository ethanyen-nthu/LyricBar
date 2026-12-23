#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
"""Checks the Settings search: every row in Settings can be found (it is in SettingsIndex.swift), and
nothing in the index has been renamed or removed since. Run from anywhere: python3 scripts/check-search.py"""
import re, sys, pathlib

APP = pathlib.Path(__file__).resolve().parent.parent / "Sources" / "LyricBar"
STRING = r'"((?:[^"\\]|\\.)*)"'

# Rows that say how things are rather than set anything, or that only appear next to one that is listed.
NOT_SETTINGS = {
    "Status", "This song", "Listens, changes, plays", "Sound, not speed", "Equalizer", "Sound mode",
    "Background color", "Edge color", "Current line", "Next line color",
}

index = (APP / "SettingsIndex.swift").read_text(encoding="utf-8")
listed = set(re.findall(r"\brow\(" + STRING, index)) 
sections = set(re.findall(r'\bon\(\.\w+, (?:nil|"\w+"), ' + STRING, index))

rows, literals = {}, set()
for path in sorted(APP.glob("*.swift")):
    text = path.read_text(encoding="utf-8")
    if path.name != "SettingsIndex.swift":
        literals |= set(re.findall(r"\btr\(" + STRING, text))
    if path.name in ("SettingsView.swift", "SoundPage.swift", "SoundAndAppsSettings.swift", "LyricTranslator.swift"):
        found = re.findall(r"\bRow\(\s*tr\(" + STRING, text)
        found += re.findall(r"\b(?:ToggleRow|SliderRow|StepperRow|ColorRow)\(\s*title: tr\(" + STRING, text)
        found += re.findall(r"\bSoundCard\(\s*symbol: " + STRING + r",\s*title: tr\(" + STRING, text) and \
            [title for _, title in re.findall(r"\bSoundCard\(\s*symbol: " + STRING + r",\s*title: tr\(" + STRING, text)]
        for title in found:
            rows.setdefault(title, path.name)

bad = False
for title, where in sorted(rows.items()):
    if title not in listed and title not in NOT_SETTINGS:
        print(f"Not in the search: “{title}” ({where}). Add it to SettingsIndex.swift.")
        bad = True
for title in sorted((listed | sections) - literals):
    print(f"In the search but not in the app: “{title}”.")
    bad = True
if bad:
    sys.exit(1)
print(f"OK: the {len(listed)} settings in the search are in the app, and every row in Settings can be found.")
