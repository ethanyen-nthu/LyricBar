#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
"""Checks that every interface string wrapped in tr("...") is in Resources/strings.tsv with a
translation in each language, with the same placeholders (%@, %+.1f), and that no translation
is left over after its English text was removed.

Run from the repository root:  python3 scripts/check-strings.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Sources" / "LyricBar"
TABLE = ROOT / "Resources" / "strings.tsv"
LANGUAGES = ["Traditional Chinese", "Japanese", "Korean"]

# Looked up at run time from a variable (the theme's name), so no tr("...") shows them.
DYNAMIC_KEYS = {"Noir", "Champagne", "Frosted", "Minimal", "Amber"}

# Same in every language, kept in the table only so the lookup never falls back by accident.
SAME_IN_ALL_LANGUAGES = {"Finder", " pt"}

STRING = r'"((?:[^"\\]|\\.)*)"'


def unescape(text: str) -> str:
    return text.replace('\\"', '"').replace("\\\\", "\\").replace("\\n", "\n")


def used_keys() -> dict:
    found = {}
    for path in sorted(APP.glob("*.swift")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if line.lstrip().startswith("//"):
                continue
            for match in re.finditer(r"\btr\(" + STRING + r"\)", line):
                found.setdefault(unescape(match.group(1)), f"{path.name}:{number}")
    return found


def placeholders(text: str) -> list:
    return re.findall(r"%[-+0-9.]*[@dfs]", text)


def main() -> int:
    used = used_keys()
    problems = []

    seen = set()
    for number, line in enumerate(TABLE.read_text(encoding="utf-8").splitlines(), 1):
        parts = line.split("\t")
        if len(parts) != 1 + len(LANGUAGES):
            problems.append(f"line {number}: {len(parts)} columns: {line!r}")
            continue
        key = parts[0]
        if number == 1:
            continue
        if key in seen:
            problems.append(f"duplicate translation: {key!r}")
        seen.add(key)
        if key not in used and key not in DYNAMIC_KEYS and key not in SAME_IN_ALL_LANGUAGES:
            problems.append(f"translation never used: {key!r}")
        for name, value in zip(LANGUAGES, parts[1:]):
            if not value.strip():
                problems.append(f"{name}: empty translation for {key!r}")
            elif placeholders(key) != placeholders(value):
                problems.append(f"{name}: placeholders differ for {key!r}: {value!r}")

    for key, where in used.items():
        if key not in seen:
            problems.append(f"no translation for {key!r} ({where})")

    if problems:
        print("\n".join(problems))
        print(f"\n{len(problems)} problem(s). {len(used)} strings in the app, {len(seen)} in the table.")
        return 1
    print(f"OK: {len(used)} strings in the app, {len(seen)} in the table, each in {', '.join(LANGUAGES)}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
