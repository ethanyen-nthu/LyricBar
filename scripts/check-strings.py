#!/usr/bin/env python3
"""Checks that every interface string wrapped in tr("...") has a Traditional Chinese
translation, and that no translation is left over after its English text was removed.

Run from the repository root:  python3 scripts/check-strings.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Sources" / "LyricBar"
TABLE = ROOT / "Sources" / "LyricBarCore" / "TraditionalChineseStrings.swift"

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


def table_keys() -> list:
    keys = []
    for line in TABLE.read_text(encoding="utf-8").splitlines():
        match = re.match(r"\s*\(" + STRING + r",\s*" + STRING + r"\),\s*$", line)
        if match:
            keys.append(unescape(match.group(1)))
    return keys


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

    if problems:
        print("\n".join(problems))
        print(f"\n{len(problems)} problem(s). {len(used)} strings in the app, {len(table)} in the table.")
        return 1
    print(f"OK: {len(used)} strings in the app, {len(table)} in the table.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
