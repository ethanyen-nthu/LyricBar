# Contributing to LyricBar

Thanks for looking. LyricBar is a small SwiftPM project (Swift 5.9, macOS 13+) with two targets: `LyricBarCore` (lyrics lookup, parsing, caching, translations; no UI) and `LyricBar` (the menu bar app).

## Run the checks

```sh
swift test                    # core tests: parsing, lookup, caching, updates, top bar rules
python3 scripts/check-strings.py   # every tr("...") has a Traditional Chinese entry, and none are unused
```

GitHub Actions runs both on every push, and a second workflow renders the Settings windows to PNGs on the `ci-screenshots` branch so interface changes can be looked at without a Mac.

## Interface text

Write English in code through `tr("...")`. Add a line for it to `Resources/strings.tsv`: the English, Traditional Chinese (Taiwan), Japanese and Korean, with a tab between them. Simplified Chinese is derived from it. A string with a placeholder (`%@`) must keep the same placeholders in the translation.

## Adding a lyrics source

Implement `FallbackLyricsSource` (see `NetEase.swift`) and keep it switchable: anything that sends a song's name to another service must say so in the welcome window, in Settings and in the README, and must have its own off switch.

## Releases

Publish a release on GitHub with a tag such as `v0.5.6`. The Release workflow tests, builds, packages and attaches the `.dmg`, the `.zip` and their `.sha256` files. See `docs/SIGNING.md` for signing and notarization.
