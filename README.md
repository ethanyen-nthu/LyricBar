# LyricBar

Synced lyrics for the Spotify desktop app, floating on your Mac. Drag the window anywhere, restyle it, show the current line in the menu bar, or put one line in the empty strip at the top of full-screen apps.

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

## Updating

LyricBar checks this repository's [Releases](https://github.com/ethanyen-nthu/LyricBar/releases) about once a day (turn it off in **Settings → General**). When there's a new version, it asks. **Update and Restart** downloads it, replaces the old copy and relaunches, with no macOS warning. You can also use **Check for Updates…** in the menu bar, or the About page. Nothing but the version check goes to GitHub.

If you download a new version by hand instead, open it from the disk image or Downloads. LyricBar sees it isn't in Applications and offers to replace the old copy there.

The app is signed ad hoc, not with a paid Apple certificate, so after an update macOS may ask once more whether LyricBar can control Spotify. Click **OK**.

## What you can customize

Open **Settings** from the menu bar icon.

| Tab | Options |
| --- | --- |
| **General** | Floating window, current line in the menu bar, and/or a **top bar** that uses the empty space above full-screen apps (a pure black strip with the current line on the left of the notch and the next line on the right; it hides the floating lyrics while it shows, and steps aside when you point at the top, so the menu bar can slide down), show over full-screen apps, hide when paused or when a song has no lyrics, launch at login, demo lyrics so you can tune the look without playing anything |
| **Appearance** | Five themes (Noir, Champagne, Frosted, Minimal, Amber) with a live preview, then fine-tune: any installed font, weight, size, alignment, colors for the current and other lines, text shadow, background color, blur and opacity, corner radius, padding, window size and opacity, a solid, frosted or fully transparent background, album art, song title and artist |
| **Position** | **Edit layout** mode: drag the lyrics anywhere and pull an edge or corner to resize them, right on your screen. Or choose the display and snap to nine positions with an adjustable margin. Lock position. Click-through mode |
| **Lyrics** | Global timing offset, per-song offset, lines shown before and after the current one, ♪ for instrumental gaps, romanization of non-Latin scripts, unsynced fallback, manual lyric search, clear cache |
| **Hotkeys** | Global shortcuts you can re-record: show/hide, click-through, lyrics earlier/later |

<p align="center">
  <img src="docs/screenshots/appearance.png" alt="Appearance settings" width="420">
  <img src="docs/screenshots/position.png" alt="Position settings" width="420">
</p>

These screenshots are the real settings window, rendered by the build on a Mac. See `scripts/screenshots.sh`.

Default hotkeys: `⌃⌥L` show/hide, `⌃⌥T` top bar, `⌃⌥,` open Settings, `⌃⌥K` click-through, `⌃⌥E` edit layout, `⌃⌥[` lyrics earlier, `⌃⌥]` lyrics later.

If the lyrics are a beat early or late for one song, nudge them with the hotkeys. LyricBar remembers the offset for that song.

## Nothing showing?

1. Turn on **Settings → General → Show demo lyrics**. If sample lyrics appear, the app works and the problem is the Spotify connection.
2. Use the Spotify **desktop app** (not the web player) and press play. For a few seconds after launch, and whenever access is missing, the lyrics window says what it is waiting for.
3. Check **System Settings → Privacy & Security → Automation** and make sure **LyricBar → Spotify** is on. If it was refused once, switch it on there and reopen LyricBar.
4. No permission prompt ever appears, and LyricBar isn't listed under Automation? macOS sometimes loses track of the question. Quit LyricBar, run `tccutil reset AppleEvents io.github.ethanyen-nthu.LyricBar` in Terminal, open LyricBar again with Spotify running, and click **OK** on the prompt. If it still doesn't show, restart your Mac. Meanwhile, LyricBar follows Spotify's own play/pause and track-change notifications, so lyrics appear after you change track or press pause then play.
5. The top bar isn't showing? It only appears while the menu bar is hidden (full-screen apps, or when macOS is set to auto-hide the menu bar). To check it works at all, turn off **Settings → General → Top bar → Only when the menu bar is hidden**. It also steps aside while your pointer is at the top of the screen.
6. Still stuck? Click the menu bar icon, choose **Copy Diagnostics**, and paste the result into an [issue](https://github.com/ethanyen-nthu/LyricBar/issues).

## How it works

- **Song info:** AppleScript asks Spotify for the track, position and artwork once a second, and LyricBar interpolates between samples. If you decline the Automation permission, it falls back to Spotify's own playback notifications, which work but can't see seeks or artwork.
- **Lyrics:** LRCLIB, a free community database, with no account or API key (Spotify doesn't provide lyrics to other apps). Results are cached on disk. For Chinese songs LyricBar also tries the Traditional and Simplified spelling of the title and artist, since LRCLIB stores whichever the uploader used. If a song isn't in LRCLIB, or the match is wrong, use **Find Lyrics…** in the menu.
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
