#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
"""Checks that every interface string wrapped in tr("...") has a Traditional Chinese
translation, and that no translation is left over after its English text was removed. The
Japanese and Korean tables must then cover exactly the same strings, with the same
placeholders (%@, %+.1f) in each.

Run from the repository root:  python3 scripts/check-strings.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Sources" / "LyricBar"
CORE = ROOT / "Sources" / "LyricBarCore"
TABLE = CORE / "TraditionalChineseStrings.swift"
# Tables that mirror the Traditional Chinese one.
OTHER_TABLES = {"Japanese": CORE / "JapaneseStrings.swift", "Korean": CORE / "KoreanStrings.swift"}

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


def table_pairs(path: Path) -> list:
    pairs = []
    for line in path.read_text(encoding="utf-8").splitlines():
        match = re.match(r"\s*\(" + STRING + r",\s*" + STRING + r"\),\s*$", line)
        if match:
            pairs.append((unescape(match.group(1)), unescape(match.group(2))))
    return pairs


def table_keys() -> list:
    return [key for key, _ in table_pairs(TABLE)]


def placeholders(text: str) -> list:
    return re.findall(r"%[-+0-9.]*[@dfs]", text)


def main() -> int:
    used = used_keys()
    table = table_keys()
    problems = []

    seen = set()
    for key in table:
        if key in seen:
            problems.append(f"duplicate translation: {key!r}")
        seen.add(key)

    for key, where in used.items():
        if key not in seen:
            problems.append(f"no translation for {key!r} ({where})")

    for key in table:
        if key not in used and key not in DYNAMIC_KEYS and key not in SAME_IN_ALL_LANGUAGES:
            problems.append(f"translation never used: {key!r}")

    reference = dict(table_pairs(TABLE))
    for name, path in OTHER_TABLES.items():
        pairs = table_pairs(path)
        mine = {}
        for key, value in pairs:
            if key in mine:
                problems.append(f"{name}: duplicate translation: {key!r}")
            mine[key] = value
            if not value.strip():
                problems.append(f"{name}: empty translation for {key!r}")
        for key in reference:
            if key not in mine:
                problems.append(f"{name}: missing {key!r}")
        for key, value in mine.items():
            if key not in reference:
                problems.append(f"{name}: not in the Traditional Chinese table: {key!r}")
            elif placeholders(key) != placeholders(value):
                problems.append(f"{name}: placeholders differ for {key!r}: {value!r}")

    if problems:
        print("\n".join(problems))
        print(f"\n{len(problems)} problem(s). {len(used)} strings in the app, {len(table)} in the table.")
        return 1
    print(f"OK: {len(used)} strings in the app, {len(table)} in the table, and the same in each of {', '.join(OTHER_TABLES)}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
