# LyricBar

Synced lyrics for the Spotify desktop app, floating on your Mac. Drag the window anywhere, restyle it, or show the current line in the menu bar instead.

LyricBar lives in the menu bar (no Dock icon). It reads the playing song from Spotify, fetches time-synced lyrics from [LRCLIB](https://lrclib.net), and highlights the current line as the song plays.

<p align="center">
  <img src="docs/screenshots/champagne.png" alt="LyricBar settings with the Champagne theme" width="640">
</p>

## Install

1. Download `LyricBar-x.y.z.dmg` from [Releases](https://github.com/ethanyen-nthu/LyricBar/releases/latest).
2. Drag **LyricBar** into **Applications**.
3. The first launch needs one extra step, because the app is not notarized by Apple (that costs $99 a year). Open LyricBar once and click **Done** when macOS says it "could not verify" it. Then go to **System Settings → Privacy & Security**, scroll to the bottom, click **Open Anyway** next to LyricBar, and enter your password. On macOS 14 and earlier, right-click the app and choose **Open** instead. Or skip all of that by running `xattr -dr com.apple.quarantine /Applications/LyricBar.app` in Terminal.
4. Play something in Spotify. macOS asks whether LyricBar may control Spotify. Click **OK**. That is how it reads the song and playback position.

Requires macOS 13 or later and the Spotify desktop app. Works on Apple silicon and Intel.

## What you can customize

Open **Settings** from the menu bar icon.

| Tab | Options |
| --- | --- |
| **General** | Floating window and/or current line in the menu bar, show over full-screen apps, hide when paused or when a song has no lyrics, launch at login, demo lyrics so you can tune the look without playing anything |
| **Appearance** | Five themes (Noir, Champagne, Frosted, Minimal, Amber) with a live preview, then fine-tune: any installed font, weight, size, alignment, colors for the current and other lines, text shadow, background color, blur and opacity, corner radius, padding, window size and opacity, album art, song title and artist |
| **Position** | Choose the display, snap to nine screen positions with an adjustable margin, or drag it anywhere. Lock position. Click-through mode |
| **Lyrics** | Global timing offset, per-song offset, lines shown before and after the current one, ♪ for instrumental gaps, romanization of non-Latin scripts, unsynced fallback, manual lyric search, clear cache |
| **Hotkeys** | Global shortcuts you can re-record: show/hide, click-through, lyrics earlier/later |

<p align="center">
  <img src="docs/screenshots/appearance.png" alt="Appearance settings" width="420">
  <img src="docs/screenshots/position.png" alt="Position settings" width="420">
</p>

These screenshots are the real settings window, rendered by the build on a Mac. See `scripts/screenshots.sh`.

Default hotkeys: `⌃⌥L` show/hide, `⌃⌥K` click-through, `⌃⌥[` lyrics earlier, `⌃⌥]` lyrics later.

If the lyrics are a beat early or late for one song, nudge them with the hotkeys. LyricBar remembers the offset for that song.

## How it works

- **Song info:** AppleScript asks Spotify for the track, position and artwork once a second, and LyricBar interpolates between samples. If you decline the Automation permission, it falls back to Spotify's own playback notifications, which work but can't see seeks or artwork.
- **Lyrics:** LRCLIB, a free community database, with no account or API key. Results are cached on disk. If the automatic match is wrong, use **Find Lyrics…** in the menu.
- **Nothing is sent anywhere else.** LyricBar sends the song's title, artist, album and duration to lrclib.net, and fetches album art from Spotify's image servers if you turn that on.

## Build from source

```sh
git clone https://github.com/ethanyen-nthu/LyricBar.git
cd LyricBar
swift test                   # parser, sync and lookup tests
scripts/build-app.sh 0.2.0   # builds build/LyricBar.app (universal, ad-hoc signed)
scripts/make-dmg.sh 0.2.0    # optional: .dmg and .zip
```

You need Xcode or the Xcode command line tools (Swift 5.9+). Publishing a release on GitHub (with a new tag such as `v0.2.0`) makes GitHub Actions build the app and attach the `.dmg` and `.zip` to it.

## Roadmap

The window code is separate from the lyrics engine, so more display styles can be added without touching it.

- Notch / top-of-screen pill style
- Full-screen karaoke view
- Lyric translation
- Word-by-word highlighting where the source has it

## Notes

Lyrics belong to their rights holders. LyricBar only displays what LRCLIB serves and stores nothing beyond a local cache. LyricBar is not affiliated with Spotify.

MIT licensed. See [LICENSE](LICENSE).
