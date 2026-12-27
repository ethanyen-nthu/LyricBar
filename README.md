# LyricBar: synced lyrics for Spotify, Apple Music and YouTube on your Mac

**LyricBar shows time-synced lyrics for whatever is playing on your Mac: in a floating window, in an island around the camera notch, full screen, or on the lock screen.** It also has a built-in equalizer, 8D audio, reverb, a lo-fi and a muffled sound, a vocal remover for karaoke, one-tap looks, and moving sound bars. Free, open source (GPL-3.0), no account, no ads, no API key.

- **YouTube too (beta).** Follows a video in your browser. A mix or playlist in one long video is split into its songs, each with its own lyrics.
- **Word by word, for most songs.** LyricBar hears when each word is sung and remembers it, so from the second play most words light up on time in any music app (macOS 14.2 or later; it works on test songs, and is new on real Macs). For the first play, Kugou and Better Lyrics (Apple Music's word timing) are on for a new install, so each word lights up as it is sung and songs LRCLIB doesn't have are found. Where nobody has timed the words, LyricBar works out the pace of the song. Each source is sent the song's title and artist; switch any off in Settings.
- **Five places to read them.** A floating window, a slim island around the camera notch, a bar across the top, a full-screen view with four looks, and the lock screen (experimental). Drag every part of the full screen and the lock screen where you want it.
- **Equalizer, 8D audio, reverb, quick looks and sound bars.** A ten-band equalizer you shape by dragging a curve, 8D audio that circles the sound around your head, reverb, Lo-fi, Muffled, a Vocal remover and a Wider sound, one-tap looks (Dreamy, Next room, Lo-fi, Karaoke, Concert hall, 8D), and bars that dance to the music. They work on everything your Mac plays, with nothing to install. A **Video speed** control slows down or speeds up YouTube and YouTube Music in a browser, and the lyrics keep up.
- **Private.** It asks the Spotify or Music app on your Mac what is playing and looks the lyrics up by song name. No account, no tracking.
- **Easy to install.** Download it and drag it to Applications. Signed and notarized by Apple, and it updates itself.

Parts that are beta or experimental say so in this README, and the [honest status](#honest-status) lists what has and hasn't been tried on a real Mac.

[![Latest release](https://img.shields.io/github/v/release/ethanyen-nthu/LyricBar?label=download&color=1d1d1f)](https://github.com/ethanyen-nthu/LyricBar/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/ethanyen-nthu/LyricBar/total?color=1d1d1f)](https://github.com/ethanyen-nthu/LyricBar/releases)
[![Stars](https://img.shields.io/github/stars/ethanyen-nthu/LyricBar?style=flat&color=1d1d1f)](https://github.com/ethanyen-nthu/LyricBar/stargazers)
[![GPL-3.0 license](https://img.shields.io/github/license/ethanyen-nthu/LyricBar?color=1d1d1f)](LICENSE)
![macOS 13 or later](https://img.shields.io/badge/macOS-13%2B-1d1d1f)

<p align="center">
  <a href="https://ethanyen-nthu.github.io/LyricBar/"><b>Download LyricBar for Mac</b></a><br>
  Free. Open the download and drag LyricBar to Applications.<br>
  Made by <a href="https://github.com/ethanyen-nthu">Ethanyen-nthu</a>
</p>

Prefer Terminal or Homebrew? See [other ways to install](#other-ways-to-install).

<p align="center">
  <img src="docs/demo.gif" alt="LyricBar's four full-screen looks in turn: colour glow, big type, cover stage and abstract art, with the current line lighting up word by word" width="640"><br>
  <sub>The four full-screen looks. Rendered from the app's own views with sample lyrics, not a screen recording.</sub>
</p>

## How it compares

There are good free lyrics apps for the Mac already, and this is where LyricBar sits next to them. It is checked against what each project says about itself (December 2026), not against running them side by side.

| | LyricBar | [Lyric Fever](https://github.com/aviwad/LyricFever) | [LyricsX](https://github.com/ddddxxx/LyricsX) |
| --- | --- | --- | --- |
| Spotify and Apple Music | Yes | Yes | Yes (and more players) |
| YouTube, YouTube Music and other music sites in a browser | Yes (beta) | Not listed | Not listed |
| Menu bar lyrics, floating window | Yes | Yes | Yes |
| Full-screen lyrics | Four looks, every part draggable | Yes | Not listed |
| Island or bar at the camera notch, lock-screen lyrics | Yes (lock screen is experimental) | Not listed | Not listed |
| Word-by-word timing | Kugou and Better Lyrics, checked against the song | Not listed | Not listed |
| Built-in equalizer, 8D audio, sound bars | Yes | Not listed | Not listed |
| Account needed | No | No | No |
| License | GPL-3.0 | MIT | Open source |

Where the others are ahead: Lyric Fever keeps lyrics cached with Core Data and has been used by many more people, and LyricsX supports more players and has been around for years. For a pure system-wide equalizer, dedicated apps such as [eqMac](https://eqmac.app) and [SoundSource](https://rogueamoeba.com/soundsource/) do more (per-app control, parametric bands) than LyricBar's ten bands. LyricBar's own sound effects have been run on one real Mac so far.

## Screenshots

Every picture here is drawn by the app's own views on a Mac build machine (see `scripts/screenshots.sh`), with sample lyrics. They are not recordings of a song playing.

### Floating window: five themes

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/overlay-noir.png" width="300" alt="Floating lyrics, Noir theme"><br><sub>Noir</sub></td>
    <td align="center"><img src="docs/screenshots/overlay-champagne.png" width="300" alt="Floating lyrics, Champagne theme"><br><sub>Champagne</sub></td>
    <td align="center"><img src="docs/screenshots/overlay-frosted.png" width="300" alt="Floating lyrics, Frosted theme"><br><sub>Frosted</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/overlay-minimal.png" width="300" alt="Floating lyrics, Minimal theme"><br><sub>Minimal</sub></td>
    <td align="center"><img src="docs/screenshots/overlay-amber.png" width="300" alt="Floating lyrics, Amber theme"><br><sub>Amber</sub></td>
    <td></td>
  </tr>
</table>

### The menu bar panel

Click the icon and this drops down: back, play or pause and next, a bar to jump along, the lyrics (click a line to go there), buttons to move their timing, and switches for the other views. Right-click the icon for the full menu.

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/menubar-panel.png" width="300" alt="The menu bar panel, dark"><br><sub>Dark</sub></td>
    <td align="center"><img src="docs/screenshots/menubar-panel-light.png" width="300" alt="The menu bar panel, light"><br><sub>Light</sub></td>
  </tr>
</table>

### Full screen: four looks that take their colours from the cover

<table>
  <tr>
    <td><img src="docs/screenshots/fullscreen-glow.png" width="400" alt="Full-screen lyrics, colour glow look"><br><sub>Colour glow</sub></td>
    <td><img src="docs/screenshots/fullscreen-poster.png" width="400" alt="Full-screen lyrics, big type look"><br><sub>Big type</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/fullscreen-stage.png" width="400" alt="Full-screen lyrics, cover stage look"><br><sub>Cover stage</sub></td>
    <td><img src="docs/screenshots/fullscreen-abstract.png" width="400" alt="Full-screen lyrics, abstract art look"><br><sub>Abstract art</sub></td>
  </tr>
</table>

### Sound: an equalizer you draw, 8D audio, sound bars

<table>
  <tr>
    <td><img src="docs/screenshots/settings-sound-tall.png" width="400" alt="LyricBar's Sound page: an equalizer curve with draggable dots, presets, and the 8D orbit"><br><sub>Sound: drag the dots on the curve, pick a preset, set the 8D orbit</sub></td>
    <td><img src="docs/screenshots/settings-currentSong.png" width="400" alt="LyricBar's Current song page: the cover, the title, a progress bar, and the lyrics set large"><br><sub>Current song: the cover, where the lyrics came from, and every line</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/fullscreen-opt-sound-bars.png" width="400" alt="Full-screen lyrics with moving sound bars along the bottom"><br><sub>Sound bars on the full screen</sub></td>
    <td><img src="docs/screenshots/fullscreen-opt-arranged-stage.png" width="400" alt="A full-screen layout the user rearranged by dragging: lyrics on the left, the cover on the far right"><br><sub>A full screen arranged by dragging</sub></td>
  </tr>
</table>

### Island around the notch, top bar, lock screen, and settings

<p align="center"><img src="docs/screenshots/island.png" width="800" alt="The island: a slim black shape around the camera notch, with the line being sung on one side and the next line on the other"></p>

<table>
  <tr>
    <td><img src="docs/screenshots/settings-topBar.png" width="400" alt="Settings for the top bar, with a live preview of the strip beside the camera notch"><br><sub>Top bar, with its live preview</sub></td>
    <td><img src="docs/screenshots/settings-lockScreen.png" width="400" alt="Settings for lyrics on the lock screen"><br><sub>Lock screen (experimental)</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings-lyrics.png" width="400" alt="Lyrics settings: timing, romanization, translation and sources"><br><sub>Lyrics: timing, romanization, translation, sources</sub></td>
    <td><img src="docs/screenshots/settings-music.png" width="400" alt="Music settings: Spotify, Apple Music and music in the browser"><br><sub>Music: Spotify, Apple Music, the browser</sub></td>
  </tr>
</table>

### In your language

<p align="center">
  <img src="docs/screenshots/traditionalChinese-welcome.png" width="420" alt="LyricBar's welcome window in Traditional Chinese"><br>
  <sub>The interface follows your Mac's language: English, 繁體中文, 简体中文, 日本語, 한국어.</sub>
</p>

## What it does

- **Floating lyrics** that stay above your other apps. Drag them anywhere, resize them, restyle them with five themes or your own fonts and colors, over a glass-like blurred background if you like.
- **Full-screen lyrics** for a second monitor, a TV or a party: the whole display, four looks (**colour glow**, **big type**, **cover stage** and **abstract art**) that take their colours from the album cover, with the current line lighting up word by word. Pick how the sung words light up (light up, smooth fill, the cover's colours), how the current line moves (still, breathing glow, slow zoom, float), how many lines show, the text size and font. Tick what to show: song and artist, a small album cover, a progress bar, time played and left, a clock, a translated line, and dots that fill up during instrumental breaks. Calm or lively motion. Press `⌥⌘F`, `Esc` to leave.
- **An island around the camera**: as tall as the menu bar and as wide as the song's longest line, so its outline stays still for the whole song. The line being sung is on one side and the next one on the other. **Keep each line on its side** lets the lines take turns, left, right, left, right. A thin light along the edge runs down to the next line during a break, and the island steps aside when you point at it.
- **Top bar lyrics** that use the black strip around the camera notch in full-screen apps: the current line on one side, the next line on the other, and the white highlight can swing between them so the lines never move under your eyes.
- **Spotify or Apple Music**: pick which one LyricBar follows in **Settings → Music**, with each app's own icon and whether it is connected.
- **Over full-screen apps** and on every Space.
- **Chinese, Japanese and Korean songs**: Traditional and Simplified Chinese are matched either way, and non-Latin lyrics can show a romanization (pinyin and others) underneath.
- **Translation** (optional, macOS 15 or later): a translated line under each lyric, made on your Mac by Apple's Translation, in the floating window and in full-screen.
- **In your language**: LyricBar's own menus and settings come in English, 繁體中文, 简体中文, 日本語 and 한국어. They follow your Mac's language, or pick one in **Settings → App → Language**. The Japanese and Korean text is a first draft written without a native reader, so corrections are welcome as [issues](https://github.com/ethanyen-nthu/LyricBar/issues) or pull requests (the text is in `Sources/LyricBarCore/JapaneseStrings.swift` and `KoreanStrings.swift`).
- **Per-song timing**: if a song's lyrics run a beat early or late, nudge them with a shortcut. LyricBar remembers. Once a song lines up, **Share Timing Fix…** (in the **Fix the Lyrics** menu and **Settings → Lyrics**) can upload the corrected timing to LRCLIB so it is right for everyone. It asks first and shows what it will send.
- **VoiceOver and Reduce motion**: the floating window and top bar speak the line being sung, Settings controls carry labels, and the macOS Reduce motion setting is respected, including in full-screen. This is a first pass, so tell me what still reads badly.
- **Word-by-word lyrics**: with **Settings → Lyrics → Word-by-word lyrics from Kugou** on, a song LRCLIB has timed by line is swapped for Kugou's copy, which times every word, but only when the two agree on the words and their times (so it is the same song, cut the same way). The two copies are laid side by side letter by letter, so it does not matter that they split the song into lines differently. Songs LRCLIB lacks are looked up on Kugou too. Lyrics that only have line timing are lit at a pace worked out from the syllables, the pauses and how fast the song is sung; tried on 754 songs timed by hand, about two words in three came within 0.3 seconds. A song filed under another name (**리센느** is **RESCENE** abroad) is looked up by its name on Apple Music as well. An enhanced `.lrc` file with `<mm:ss.xx>` word tags that you import works too. **Better Lyrics** (on for a new install, **Settings → Lyrics**) is a second word-timed source: it serves Apple Music's word and syllable timing, and goes through the same check, so a copy that does not match the song's length or lines is thrown away. It only knows songs people have already looked up there, so many songs, mostly less common ones, get nothing from it. The lines are shown as soon as they are found, and the time of every word follows a moment later. Kugou also holds many machine-made covers of popular songs (a first line that announces the cover, timed to a different length); a file that opens with such a notice is refused. A song first looked at by an older version was only checked once for word timing, so each new version asks again once (the notes behind that carry a version number).
- **Your own lyrics folder**: in **Settings → Lyrics → Lyrics folder**, pick a folder of `.lrc` (or `.txt`) files named `Artist - Title.lrc`, `Title - Artist.lrc` or just `Title.lrc` (an artist's own folder inside it works too). They are used before anything online, unless you picked a match by hand. Optionally, **Save the lyrics I find into it** writes each timed Spotify or Apple Music song there as `Artist - Title.lrc`, so you build a library you own and can use offline. A file that is already there is never replaced.
- **Share a line**: **Copy This Line as a Picture** in the menu puts the line being sung on a square card in the colours of the album cover, with the song and artist, on the clipboard (and the line as text), ready to paste into a chat or a post.
- **Search in Settings**: type what you want to change at the top of Settings (or press `⌘F`): a setting's name, or another word for it such as "headphones" or "karaoke". It opens the right page, scrolls there and lights the setting up. Typing slips are forgiven.
- **Current song page**: **Settings → Current song** shows the song that is playing, with its cover, which source the lyrics came from and whether they are timed by word or by line, every source LyricBar looks at (and which are on), how the lyrics were found, and the whole lyrics list following the song. From there you can reload the lyrics, look for another version, or copy them.
- **Arrange the full screen by dragging**: **Settings → Full screen → Arrange…** outlines the lyrics, cover, song, times, clock and sound bars on the real full-screen view; drag each where you want it (the lyrics to the left, the cover on the far right) and resize the cover. Layouts are kept as fractions of the screen, so they carry over to another display. The lock-screen block can be arranged the same way from its position preview (**Arrange the parts**), and the floating window can put its album art on either side.
- **Listen to the music to line the lyrics up** (on by default for new installs, **Settings → Lyrics → Timing**, macOS 14.2 or later): the one way to learn when words are really sung instead of trusting a lyrics copy's timing. **Hearing each word**: while a song plays, LyricBar takes the voice out of the music and finds where every word of the lyrics is sung, on your Mac, and remembers the times (numbers only). The first time a song plays its words follow the lyrics' own timing or a worked-out pace, which learns the song's rhythm from the lines already heard; from the next time on each word lights up when it is sung, whatever app the song comes from, and a repeated chorus gains at once. On 16 songs timed by hand, 95% of the words came within 0.3 seconds, against 55% for the pace alone. Macs with an Apple chip can have a larger network join in, for songs in Chinese, Japanese and Korean, and for others while the Mac is plugged in. It is **off until you turn it on** (**Settings → Lyrics → Timing → Hear words as exactly as possible**), because that downloads 78 MB from this repository's releases; turning it off deletes them. With it Mandarin went from 95% to 97% in tests; for the European songs it adds less than half a point ([how that was measured](scripts/word-model)). Lyrics that are **text only** get their times the same way, after the song has been heard once, almost to its end; and lines that a television or live version leaves out are found and left out. Mandarin did well in tests with a single voice over music, Korean and Japanese less so. The words also say **where the lyrics belong**, from the first play on: in a test where 16 songs started 37 seconds late, as a music video does, 12 were lined up after 30 seconds of singing, 13 after 42 and 14 after a minute, none wrongly; a **cover sung faster or slower** than the lyrics is followed too (with lyrics that ran 6% too fast or too slow, 26 of 32 were lined up after a minute, none wrongly); **when the words do not fit what is sung**, LyricBar looks for other lyrics of that name and takes the ones that do (in a test it found the right ones among five other songs' for 11 of 13 songs, and never took wrong ones); a scene in the middle of a video is noticed the same way, and the lines after it follow. Two more things help from the first play. **Following the singing**: a small network made for LyricBar hears *when* somebody sings, in any language and without speech recognition, and lays that pattern over the lyrics. On 79 songs it had never heard it was sure of an answer for three in four after three minutes, right 99 times in 100 when sure, and typically 0.12 seconds off ([how that was measured](scripts/singing-model)). When it is not sure it changes nothing. What it finds is remembered (numbers only, on your Mac), so the song is right from its first second the next time. When a recording has a part cut out or added, as a radio edit does, it can find the place and move only the lines after it; and a line that starts at the wrong moment after a pause is put right the next time the song plays. **Settings → Lyrics → Remembered timing** forgets one song or all of them. **Hearing the words**: LyricBar takes the sound of your other apps (a Core Audio tap, before LyricBar's own sound effects are added), feeds a window of 40 seconds at a time to Apple's speech recognition running **on your Mac** (it refuses to use the network-based recognizer), and gets back the words with when each was heard. It compares those with the lyric lines the same way the YouTube caption check does (words, not letters, and only when at least four lines agree on the same shift, twice in a row or seven at once; a shift under 0.5 s is treated as none), then moves the lyrics by that shift, and for a video it replaces the guess made from the video's length. It listens to at most four windows of one song, only while the song plays at normal speed, and throws the sound away as it goes: nothing is recorded, saved or sent. It needs two permissions, System Audio Recording and Speech Recognition, which macOS asks for the first time; the languages are English, Chinese, Japanese and Korean (picked from the writing of the lyrics), and the Mac needs on-device recognition for that language (System Settings → Keyboard → Dictation; for Chinese, a Mac that lacks Mainland Mandarin is tried with Taiwan's and Hong Kong's, and the words are compared in one script). It has been seen to move a song by one second on a real Mac, and to report "no speech recognition of its own for zh-CN" on a Mac without that model. **Little tested on real Macs**: recognition of singing over instruments is far less reliable than of speech, so it often finds too few lines to be sure and then changes nothing; **Copy Diagnostics** (`⌘I`) says what it heard and why it did or did not move the lyrics. With the setting on, a song that has only just started is listened to from its first second: its lyrics wait until the first line is heard, then start from there (if it is not heard they follow their own timing after a while, and listening goes on in case it turns up later). **Check by listening** (a button on the song page and on the "timing is a guess" notice) runs the same check once for the song playing, whatever the setting says: it is the way to settle a music video whose length is the only evidence, and when it finds the shift it replaces the length guess; when the lyrics already fit it drops the guess. It needs the same two permissions.
- **Sound bars**: an optional row of bars on the full screen. **Just animate** needs nothing. **Follow the music** listens to the sound your Mac is playing through a Core Audio tap (macOS 14.2 or later) and draws bars from it; macOS asks for System Audio Recording the first time. The sound is only measured to draw the bars: it is not recorded, saved or sent anywhere, and this tap is a plain copy that never mutes or changes it. If nothing is heard while a song plays, Settings says so and points to the right pane in System Settings.
- **Other music sites in the browser (beta)**: the same **Music in the browser** option also follows Amazon Music, TIDAL, Deezer, SoundCloud, KKBOX, LINE MUSIC, NetEase Cloud Music, QQ Music, Pandora, Bandcamp, Qobuz, Napster, Anghami, JioSaavn, Audiomack, Yandex Music, and Apple Music and Spotify on the web, when a tab of one is open and playing. These sites tell the browser what is playing (a "media session": the title, the artist, the album and the cover), and the page's own player says where it is in the song; LyricBar reads just that, and only on these sites (you can add more addresses next to **More sites**), then looks the lyrics up by name and length like for any other song. The page script has been run against a mock page; no one has tried any of these sites on a real Mac yet, and a site that does not fill in its media session cannot be followed. The desktop apps for Amazon Music, TIDAL and Deezer cannot be read at all (they offer nothing for LyricBar to ask), only their websites.
- **YouTube and YouTube Music in the browser (beta)**: off by default, in **Settings → Music → Music in the browser**. When Spotify and Apple Music aren't playing, LyricBar follows the YouTube or YouTube Music tab that is playing in Chrome, Brave, Edge, Vivaldi, Arc or Safari. If a person wrote captions for the video (YouTube's automatic ones are never used) and they are marked with ♪ or the video is in YouTube's Music category, the sung lines become the timed lyrics, so live and fan videos line up (spoken intros and sound notes are left out, and a talk's captions are never shown as a song); otherwise the song is looked up by its name, with the same strict check on its length. A video that starts with an intro or is cut differently would show the lyrics too early, so when the lyrics are timed LyricBar also reads the video's automatic captions, only to learn when each line is actually sung, and moves all the lines by the shift that most lines agree on (at least 1.5 s; a time you set yourself is left alone; **Line the lyrics up with the video** turns it off). A music video is the studio recording behind an intro, sometimes with a stretch cut in or out, and word-timed sources only have the studio recording. So when the video's own captions (or a lyrics copy timed against the video) are showing, LyricBar asks Kugou and Better Lyrics for the studio recording by its own length and moves each stretch of it onto the video by where the captions have the same lines: one distance per stretch, when most lines turn up at a steady distance. When they do not (another edit, lines timed another way), the copy is not dropped: each line keeps the start the video's lyrics give it and takes the studio's pauses between its words, stretched by how much longer or shorter the song runs, and no word goes past the next line's start; a line the studio copy does not have is lit up at an even pace. Unless you turn on **Listen to the music to line the lyrics up** (below), it does not listen to the audio, so for a live clip, a cover or a remix the pauses between words are the studio's, not the clip's. It needs **Allow JavaScript from Apple Events** switched on in the browser (Chrome and Brave: **View → Developer**; Edge: **View** or **Tools → Developer**; Vivaldi: **Tools → Developer**; Safari: tick **Show features for web developers** in **Settings → Advanced**, then **Settings → Developer**) and macOS's one-time OK for LyricBar to control the browser. That setting lives inside the browser, so macOS can't ask for it the way it asks for the OK; when the option is on and a browser needs it, **Settings → Music** shows the steps for that browser with an **Open** button, and a button for the macOS OK, and the status turns green on its own once it works. There is also a [step-by-step guide](https://ethanyen-nthu.github.io/LyricBar/browser-setup.html). It is new: the page script has been run on a real YouTube video and on a real YouTube Music page in a browser (the song was identified, an ad was noticed, the captions came back timed), and the rest against a mock page. The link from LyricBar into a real Chrome has been seen working on one Mac, other browsers have not been tried, and a title can be guessed wrong. A title that holds more than the song and the artist (a programme name, a description, a channel) is read several ways and checked against the lyrics database: a lyrics record is only used when its own track name appears in the video's title and its length matches. When YouTube itself lists the song under the video's description (the **Music** section with its Song, Artist and Album rows, or the small music cards), that song and singer are what is looked up, so a title written to catch the eye ("only the original singer can top the original! …") still finds the right lyrics and the sources that time each word; a video that lists background music of some other kind of video (nothing in its title or channel names the song, and it is not in the Music category) keeps the reading of its title, and a list of three or more songs is never taken as one song. The page's own data is read first, then the description's section on the page, then the watch page is asked for its data once; Copy Diagnostics shows which of them held the music section and what songs came out of it. The row labels are matched in English, Chinese, Japanese, Korean, Spanish, French, German, Italian, Portuguese and Russian, and in a language not known here the first two rows are taken as song and singer. This is checked against pages built from made-up data, not against a real YouTube page, since YouTube has changed the shape of this section before. **Copy Diagnostics** (`⌘I`) says what it saw.
- **Click a line to jump there** (optional, off by default): click any lyric in the floating window and the song jumps to it. Turn it on in **Settings → Floating window → Behavior**. It needs timed lyrics.
- **Time the lyrics yourself**: for a song whose lyrics have no timing, or the wrong one, play it and press Space as each line starts (**Fix the Lyrics → Time the Lyrics Yourself…**). Delete takes back a tap. The result is saved on your Mac for that song.
- **Hide in some apps**: pick apps such as Zoom, Keynote or a game, and the lyrics stay out of sight while one of them is in front (**Settings → General → Hide in these apps**).
- **A player panel in the menu bar**: click the icon and a drop-down shows the song with back, play/pause and next (Spotify, Apple Music and YouTube), a bar to click or drag to jump, the lyrics scrolling along (click a line to jump to it), −0.5 s and +0.5 s buttons to line the lyrics up for this song, a menu to fix them (another version, find, time them yourself, import), and quick switches for the floating window, the top bar and full screen. Right-click the icon for the full menu, or turn the panel off in **Settings → General → Menu bar** to get the menu on a plain click.
- **The current line in the menu bar** (optional): next to the LyricBar icon, for when you'd rather not have a window at all. On a Mac with a notch, a wide icon can end up behind it.
- **Full screen when you're away** (optional): opens the full-screen view after the Mac has been left alone for a while with music playing, and closes it again the moment you touch the Mac and gives the screen back to the app you were in (**Settings → Full screen → When you're away**). **Close the moment anything moves** (on by default) counts the pointer too; switch it off and only a key press, a click or a scroll closes it. On the lock screen (**Settings → Lock screen**), **Full screen** (experimental, off by default) goes one step further: when you lock the Mac with music playing and leave it alone for a few seconds, the lyrics are drawn in a window above the lock screen, and the first key or movement takes them away so you can type your password. Windows in the ordinary layers cannot be seen above the lock screen however high their level is (an early version did exactly that and showed nothing), because macOS keeps the lock screen in a space of its own. These two options therefore move their window into a space of its own above the lock screen's, which is what other apps that draw there (notch and island apps) do, using private functions of macOS's window server (SkyLight) that are looked up by name and simply missing, not crashing, on a Mac that lacks them. It does not touch the password box or the lock screen itself. They are one choice in **Settings → Full screen → On the lock screen**: **Off**, **In the middle** or **Full screen**, so the screen never switches from one to the other by itself. **In the middle** draws the current line between the clock and the password box as soon as the Mac locks and takes it away when it unlocks, and you choose what goes with it: the album cover, the song and artist, the next line, a progress bar, the time played and left, the text size, how dark a panel sits behind it, and where on the screen it sits (**Place on screen…** shows a preview you drag to the spot you want, away from the clock and the password box). Both are experimental and have not been seen on a real lock screen by me; the diagnostics (`⌘I`) say whether the display was awake, how long the Mac stayed locked and whether that layer was made. Pressing the power button or choosing Sleep turns the display off, which no app can prevent.
- **An equalizer for everything your Mac plays**: **Settings → Sound** has ten bands from 32 Hz to 16 kHz, shown as a curve you shape by dragging a dot on each band (or pick Flat, Bass boost, Treble boost, Vocal, Rock, Electronic, Loudness, Pop or Acoustic). It works on Spotify, Apple Music, browsers and everything else. It is drawn from the same filter maths the sound goes through, so what you see is what you hear, and it turns the whole sound down a little when you boost, so loud music stays clean. See [How the sound effects work](#how-the-sound-effects-work).
- **8D audio**: the sound circles slowly around your head, with the delay between your ears, the loudness difference, the dulling of a sound behind you and an optional room echo. Set how long one trip round takes, how far to the sides it goes and how much room. Best with headphones. ("8D" is a name, not a standard: there is no real 16D or 64D, so there is no such setting.)
- **Reverb**: space around everything your Mac plays, from a small room to a long hall (about three seconds), with or without 8D. Pick Small room, Hall or Cathedral, or set the amount and how long it rings yourself.
- **Lo-fi, Muffled, Vocal remover and Wider sound**: four more effects for everything your Mac plays, each with its own amount. *Lo-fi* narrows the band, adds a little warm distortion and a slow tape wobble. *Muffled* closes the top end, as if the music were in the next room. *Vocal remover* takes out what is exactly in the middle of the stereo picture, which is usually the singer, so you can sing along; it only works as well as the singer is centred in the mix, and it also thins a centred snare or bass above 160 Hz (the low bass is kept). *Wider sound* raises the side part of the stereo picture and keeps the bass in the middle.
- **Pitch** (**Settings → Sound → Pitch**): lowers or raises everything your Mac plays, by up to an octave either way, at the same speed. Or pick a key, say D major, and every song is played in it: LyricBar works out each song's key by listening, usually in a few seconds, follows it if it changes, and remembers it for the next time. On 740 real songs it had never heard it was right for about three in four, so when it is wrong it offers the next likeliest keys, one click each. A minor song stays minor, in the minor key with the same notes. It is a real-time two-head delay-line shifter, good for a few semitones; further than that it sounds like an effect. It adds about 30 ms of delay.
- **Block out noise** (**Settings → Sound → Block out noise**): lifts the quiet parts of a song so a fan or a café doesn't bury them, and plays brown noise underneath (or pink noise, rain or nothing), with music or without. With AirPods Pro or AirPods Max it also points to their own noise cancelling, which only System Settings can switch on.
- **Sound quality** (**Settings → Sound → Sound quality**): tune the equalizer for your headphones (29 models, from the open measurements in [AutoEq](https://github.com/jaakkopasanen/AutoEq), MIT License), switch off the effects that cover detail with one button, and see what limits the sound right now, such as Bluetooth or an app that has put the headphones in call mode. It covers noise up; it is not noise cancelling, which needs a microphone and a chip inside the headphones.
- **Choose where the sound comes out** (**Settings → Sound → Output**): AirPods, a Bluetooth speaker, a display or the Mac's own speakers. It switches the whole Mac, the same as the Sound menu, and the effects follow.
- **Quick looks** (top of **Settings → Sound**): one tap sets several effects at once: Dreamy (reverb and a softer top: the sound of "slowed and reverb" songs, at normal speed), Next room, Lo-fi, Karaoke, Concert hall and 8D. They only set the same controls you see below, so you can change anything after, and Off puts the sound back.
- **Video speed** (**Settings → Sound**): slows a YouTube or YouTube Music video in your browser down (Slowed 0.85×, Slower 0.75×) or speeds it up, from 0.5× to 2×, with a choice of whether the pitch follows. The lyrics keep up, because they follow the video's own time. **It is only for videos in a browser**: LyricBar hears Spotify's and Apple Music's sound live, so it cannot play it slower than it arrives, and neither app has a speed control for other apps to use.
- **Resync and jump to a line**: on the **Current song** page and in the menu bar panel, **Resync** lines the lyrics up with what you hear (click the line that is being sung, as it starts; the shift is kept for that song and can be fine-tuned with the ±0.5 s buttons in the panel). If a song starts in sync and then drifts, **Resync a second time** on a line further into the song: the two clicks give a shift and a stretch, kept for that song (**Reset** in the panel clears both). The **Current song** page says how the lyrics are timed (per line or per word) and, when the source says how long its copy was, how that compares with yours; the timing is the source's own and can differ from your copy of the song. For a YouTube video that runs well past where its lyrics end (a music video with an intro the song doesn't have), LyricBar says so and offers **Start 25 s later** (the number is what it measured); it never shifts by itself, and Resync is the precise fix. Clicking any line the song to it, whether it plays in Spotify, Apple Music or a browser video (the floating window does this when **Click a line to jump there** is on).
- **Apple Music's own equalizer** (**Settings → Music**): bass boost, treble boost, vocal, opera, rock and electronic starting points, or ten bands of your own. This changes Apple Music's own equalizer, so it only works with Apple Music (Spotify doesn't let other apps change its equalizer), applies to everything Music plays, and stays after you quit LyricBar. LyricBar keeps one preset called "LyricBar" in Music's equalizer for it.
- **Apple Music's own lyrics as a last resort**: when no timed lyrics are found, LyricBar reads the lyrics saved in the song's tags in Music, if there are any (usually untimed, so they follow the unsynced-lyrics setting).
- **Settings you can take with you**: **Settings → App → Settings file** exports your look, hotkeys and per-song timings to a file and imports them on another Mac.
- **Links for other tools**: Shortcuts, Raycast, Stream Deck or a script can drive LyricBar with `lyricbar://` links ([list below](#control-it-from-other-tools)).
- **Private by design**: no account, no tracking. It asks the Spotify or Music app on your Mac what is playing, and fetches lyrics from [LRCLIB](https://lrclib.net), a free community database (and Kugou, Better Lyrics, NetEase Cloud Music, VocaDB and Apple's song search, which you can switch off in Settings).

## How the sound effects work

**Getting the sound.** Core Audio, the part of macOS that handles sound, lets an app make a "tap" on other apps' output (macOS 14.2 and later). LyricBar taps every app except itself, which mutes their direct output while the tap is on, and plays what it heard back through your Mac's output device, changed. LyricBar's own sound is never tapped, so nothing is heard twice. Quit LyricBar, or let it crash, and macOS removes the tap, which gives the sound back to the apps at once. The tap is made only while an effect is switched on, and it is torn down if no sound arrives. **After a restart or a sleep.** Just after the Mac starts, or wakes, its sound output is often not ready, so the first try can fail. LyricBar then tries again by itself, 3, 8, 20 and 45 seconds later (and again whenever the output or the apps making sound change), and starts the effects from scratch a few seconds after the Mac wakes, so you do not have to switch an effect off and on. If the effects were taken away because no sound came through while music played, it tries once more, since that mutes the music for a few seconds each time. If it still fails, **Copy Diagnostics** has the reason in its event log. This is written from the code and unit-tested for its timing; nobody has watched it on a real Mac after a restart yet.

**The equalizer.** Ten bands, one every octave from 31.25 Hz to 16 kHz: a low shelf at the bottom, a high shelf at the top and eight bells between, each up to ±12 dB. They are state-variable filters in the trapezoidal ("zero-delay feedback") form, run in double precision. That form stays well behaved while its settings change, so dragging a dot or switching preset moves the sound smoothly instead of clicking. Every setting eases to its new value over a few milliseconds. The curve in Settings is the same filter's own transfer function, so it matches what you hear.

**Keeping loud music clean.** A boost can push loud music past full scale. LyricBar first turns the whole sound down by an amount worked out from your boosts (the average boost, weighted towards the low and middle bands where music keeps most of its energy, plus a share of the biggest boost), then passes it through a look-ahead limiter: a millisecond of foresight, so the sound comes down before a peak arrives and is let go slowly afterwards. There is no hard clipping. The cost is about a millisecond of delay.

**Keeping the volume steady, and what it costs.** Switching an effect on is not free. The equalizer turns the whole song down to leave room for its boosts, Lo-fi and Muffled take away highs, the Vocal remover takes away the middle, and 8D halves the stereo difference and darkens the sound while it is behind you. While any effect is on, the apps are muted and LyricBar plays their sound itself, so it is not a bit-for-bit copy of what Spotify sent: it costs about a millisecond of delay, and the last-resort soft clip above 90% of full scale rounds off the very top of peaks. **Keep the volume steady** (on by default, in **Settings → Sound**) gives back what the effects took away: it compares the loudness going in with the loudness coming out over the last few seconds, and raises the output by the difference, by up to 6 dB, and never so far that the music's own peaks would pass about 97% of full scale. It only ever gives back, it never turns anything down, it waits about two seconds after you change which effects are on before it starts, and it lets go quickly when you switch them off. The Sound page shows a measured "dB against the original" while music plays, and Copy Diagnostics has a "Sound level" line with the same numbers, so you can see what the effects really do on your Mac. Unit tests check the give-back on noise with a music-like spectrum; nobody has listened to it on a real Mac yet.

**8D audio.** A mono copy of the sound is placed on a circle around your head that turns once every few seconds. For each position the far ear hears it up to 0.66 ms later (the time difference between ears), the near ear louder than the far (a constant-power pan), and a sound behind you is darker and a little quieter (the head shadows high frequencies). The side (stereo difference) part of the music is kept as it was, so it still has width, and a small room (a Freeverb-style reverb) sits behind it.

**What it does not do.** It is not a virtual audio driver, there is no per-app setting, and the bands are fixed (no frequency or Q controls). The effects have been run on one real Mac, not on many different outputs and headphones. If the sound ever misbehaves, switch the effects off in **Settings → Sound**, or quit LyricBar.

**Lo-fi, Muffled, Vocal remover, Wider sound.** They sit after the equalizer and before 8D and the reverb. *Muffled* is four one-pole low-pass filters in a row, with the cut-off moving down from 7 kHz as you turn it up. *Lo-fi* is a gentle high-pass, a soft saturator (`tanh`, with its loudness compensated), a slow and a fast wobble of a very short delay (tape wow and flutter) and a low-pass from 12 kHz down to 2.8 kHz. *Vocal remover* subtracts the middle of the stereo picture (left plus right, with the lows kept out of it) from both channels, so whatever is centred, usually the lead vocal, drops by around 30 dB while the sides and the bass stay. *Wider sound* raises the side signal's highs and leaves the middle alone. Each one fades in and out over about 60 milliseconds, so switching one on in the middle of a song does not click. Unit tests measure each of them on test tones (for example the remover takes a centred 1 kHz tone down by more than 20 dB and leaves a side tone and an 80 Hz bass tone), but none of it has been listened to on a real Mac yet.

## Honest status

What a Mac-based test run checks on every change: the unit tests, a self-test that runs the real app (windows, settings, a real lyrics lookup, a live check that Kugou gives word timing for six real songs, the lock-screen window with a sample cover, the lyric card), and the settings screenshots here. What has **not** been tried by anyone on a real Mac: most of the browser features (YouTube and the other music sites are beta), the lock screen in the middle or full screen (experimental), the word-timed source with a long listening session, and hearing the words of a song (0.7.66 is the first version that really does it: it was missing from the published 0.7.61 to 0.7.65). The sound effects are new in how they are built (the equalizer filters, the limiter, the reverb, Lo-fi, Muffled, the Vocal remover and Wider sound are checked by unit tests that measure the sound, but nobody has listened for clicks on a real Mac across every setting yet; Video speed and Resync have only been run against a mock page and in unit tests, not on a real YouTube tab), and so are the away full screen that closes on any movement, the comment reading for YouTube song lists, and the redrawn logo and Dock icon. A bug report with **Copy Diagnostics** (`⌘I`) is the fastest way to get something fixed.

## Install

### Download the .dmg

1. Download the latest `LyricBar-x.y.z.dmg` from the [download page](https://ethanyen-nthu.github.io/LyricBar/) (or from [Releases](https://github.com/ethanyen-nthu/LyricBar/releases/latest)).
2. Open it and drag **LyricBar** into **Applications**.
3. Open LyricBar. It is signed with a Developer ID and notarized by Apple, so macOS can check it. At most you get the usual "downloaded from the internet" question: click **Open**.

Versions 0.5.6 and earlier were not notarized and show a "could not verify" warning. If you have one, click **Done**, open **System Settings → Privacy & Security**, scroll to the bottom and click **Open Anyway** next to LyricBar. Updates from inside the app never show the warning.

### Other ways to install

**Terminal.** Open the **Terminal** app (press `⌘ Space`, type "Terminal", press Return), paste this and press Return:

```sh
curl -fsSL https://raw.githubusercontent.com/ethanyen-nthu/LyricBar/main/scripts/install.sh | bash
```

It looks up the latest release on GitHub, downloads it, puts **LyricBar** in **Applications** (or in your own `~/Applications` folder if your account can't write to the main one) and opens it. It stops with a clear message if the Mac is older than macOS 13. You can [read the script](scripts/install.sh) first.

**Homebrew.**

```sh
brew tap ethanyen-nthu/lyricbar https://github.com/ethanyen-nthu/LyricBar
brew install --cask lyricbar
```

The cask installs the same signed and notarized release. A workflow in this repository keeps it on the latest version a little after each release, and LyricBar still updates itself, so `brew upgrade` is only needed if you turn that off.

### First launch

Play something in the Spotify or Music app (pick yours in the welcome window or **Settings → Music**). macOS asks whether LyricBar may control it. Click **OK**. That is how it reads the song and your place in it.

Requires macOS 13 or later and the Spotify **desktop app**, Apple's **Music** app, or a browser tab playing YouTube, YouTube Music or another music site (turn on **Browser** under Settings → Music). Works on Apple silicon and Intel. The source is right here, so you can read what it does or [build it yourself](#build-from-source).

## How to use it

LyricBar lives in the **menu bar** (the icon at the top right of your screen, a small L). A welcome window shows you where on first launch.

1. **Play a song in Spotify or Music.** The lyrics appear on their own.
2. **Click the LyricBar icon** to turn the floating lyrics or top bar on and off, move the lyrics, fix the timing, find lyrics by hand or import a `.lrc` file. **Report a Problem…** opens a pre-filled GitHub issue with your diagnostics copied.
3. **Open Settings** from that menu (or press `⌘,`) to pick a theme, fonts, colors and layout.
4. **Can't find the icon?** Open LyricBar again from Applications or Spotlight and Settings opens. You can also turn on **Settings → App → Show LyricBar in the Dock** (the icon steps out of the Dock while a full-screen app is showing, because macOS won't draw lyrics over full-screen apps otherwise). On a Mac with a notch, extra menu bar icons can hide behind it: hold `⌘` and drag icons off the bar to make room.

### Keyboard shortcuts

| Shortcut | Does |
| --- | --- |
| `⌘L` | Show or hide the lyrics |
| `⌘T` | Turn the top bar on or off |
| `⌘R` | Reload the lyrics for this song (look for them again) |
| `⌘I` | Copy diagnostics to the clipboard (works over a full-screen app; you hear a pop) |
| `⌘,` | Open Settings |
| `⌘E` | Edit layout: drag and resize the lyrics on screen |
| `⌘K` | Click-through mode |
| `⌘[` and `⌘]` | Lyrics earlier or later for this song |
| `⌥⌘F` | Full-screen lyrics on or off |

In the full-screen view: `Esc` closes it, `←` and `→` or `1` to `4` change the look, `M` switches calm and lively motion, `C` shows or hides the clock, `I` shows or hides the song, and the pointer brings up a row of controls (it hides again after a few seconds).

These work from any app, so they replace the same shortcut in whatever is in front (`⌘R` in a browser, for example). If you'd rather keep those, turn on **Settings → Hotkeys → Only when Spotify or LyricBar is in front** (it says Music if you picked Apple Music). Each shortcut has a line under it in Settings that says what it does with the keys it is currently set to. There is also a **Reload** button at the bottom left of Settings and in **Settings → Lyrics**.

You can re-record all of them in **Settings → Hotkeys**.

## What you can customize

| Tab | Options |
| --- | --- |
| **General** | **LyricBar On** (the master switch for everything). **Where do you want lyrics?** Switches for the **floating window**, the **island** and the **top bar** (the last two share a place, so one of them is on), each with a small picture and what it is doing right now (showing, waiting, off, or why it is hidden). Turn on as many as you like; they show together, and one switch hides the floating window while the top bar is up if you prefer that. Hide when paused or when a song has no lyrics, **hide in these apps**, the current line in the menu bar, demo lyrics to tune the look without playing anything. Each place lyrics show has its own page, listed below |
| **Music** | **Music app**: Spotify or Apple Music, with the app's icon and whether it is connected, and **Follow whichever app is playing** (on by default: if the other app starts playing while the one you picked isn't, LyricBar switches to it and says so). **Music in the browser**: follow YouTube, YouTube Music and other music sites (Amazon Music, TIDAL, Deezer and more) in a browser tab (beta, off by default), with a line saying what it sees and what is missing, extra site addresses, and whether to use a video's own captions as the lyrics, and whether to line the lyrics up with the video. **Apple Music's equalizer** (modes or ten bands) |
| **Sound** | Quick looks, the equalizer (an on/off switch, presets and a curve with a draggable dot on each of ten bands), 8D audio (one trip round, how far to the sides, room echo), reverb, Lo-fi, Muffled, Vocal remover and Wider sound, for everything the Mac plays, with a line saying whether it is working and what to do if macOS has not allowed it; and **Video speed** for YouTube and YouTube Music in a browser |
| **Floating window** | One switch, then three small tabs. **Look**: five themes (Noir, Champagne, Frosted, Minimal, Amber) with a live preview, any installed font, weight, size, alignment, the size of the other lines and the line spacing, colors for the current and other lines, a solid, frosted (glass) or fully transparent background with its own color and opacity, corner radius, an edge highlight, text shadow, album art, song title and artist. **Position**: **Edit layout** mode (drag the lyrics anywhere and pull an edge or corner to resize them, right on your screen), or choose the display and snap to nine positions with an adjustable margin, and set the width and height. **Behavior**: show over full-screen apps, **click a line to jump there**, lock position, click-through mode |
| **Top bar** | A live preview and two tabs. **Show**: the **shape** (an island around the camera, or a strip across the top of the screen), when it appears (only while the menu bar is hidden, or always), whether it steps aside when you point at the top, the next line, and the option to keep each line on its side. **Look**: text size, its own font and weight or the floating window's, bar color, line colors, and **word by word** (light up each word as it is sung, or show each word only when it is sung; needs timed lyrics) |
| **Lock screen** | Experimental. **Show lyrics**: off, in the middle (between the clock and the password box) or full screen. For the middle, a small picture of the lock screen that follows every choice, and four tabs. **Lines**: text size, the line before and the next line (the lines glide up into place as the song moves on), and **word by word** (light up or reveal). **Look**: text color, left, centre or right, and how much to darken the background. **Show**: album cover, song and artist (above or below the lines), progress bar, time played and left. **Size**: the width and height of the space, and where the cover goes (above, left or right) and how big it is. **Place on screen** lets you drag it to where you want |
| **Full screen** | Open it, pick the look (colour glow, big type, cover stage or abstract art) with a live **preview** drawn from your choices, then four tabs: **Lyrics** (**lyric effects** (how sung words light up, how the current line moves, how many lines show, calm or lively motion), **Text** (**text size**, **font** and how much to darken the background), **Show** (what to show: song and artist, album cover, progress bar, time played and left, clock, translation, dots in breaks), and **Display** (which display it fills (the one with the pointer by default), whether to keep the screen awake, and whether colours and the cover come from the album art, and **When you're away**: open it by itself after the Mac has been idle for 1 to 120 minutes. The song, clock and bar drift a pixel or two over time, to be gentle on OLED screens. The macOS Reduce motion setting always wins |
| **Current song** | The song playing now with its cover, where the lyrics came from and how they are timed, every source LyricBar looks at, how the lyrics were found, the full lyrics following the song, and buttons to reload, find another version or copy |
| **Lyrics** | Global timing offset, per-song offset, lines shown before and after the current one, ♪ for every music-only part (before the first line, in a long gap, after the last line, shown ahead of time as the next line), romanization of non-Latin scripts, translation into one of twenty languages (macOS 15+), unsynced fallback, optional Better Lyrics and NetEase Cloud Music sources, reload the lyrics for this song, manual lyric search, sharing a timing fix with LRCLIB, import a `.lrc` or `.txt` file, **time the lyrics yourself**, **listen to the music to line the lyrics up** (off by default), clear cache |
| **Hotkeys** | Global shortcuts you can re-record, switch off, or limit to when your music app or LyricBar is in front |
| **App** | How LyricBar's own windows look: light, dark or the same as macOS, and an accent color (seven presets or any color you pick) for switches, sliders and highlights. Also launch at login, show in the Dock, automatic update checks, installing updates automatically, the interface language, and **Settings file**: export or import your settings |

<p align="center">
  <img src="docs/screenshots/fullscreen-stage.png" alt="LyricBar full-screen lyrics, cover stage look: the album cover on the left and the lyrics on the right" width="420">
  <img src="docs/screenshots/fullscreen-abstract.png" alt="LyricBar full-screen lyrics, abstract art look: flowing lines of light behind the current line" width="420">
</p>

<p align="center">
  <img src="docs/screenshots/general.png" alt="LyricBar general settings: the master switch and where lyrics show, with a page of its own for each place in the sidebar" width="420">
  <img src="docs/screenshots/general-zh-hant.png" alt="LyricBar 一般設定，繁體中文介面" width="420">
</p>

<p align="center">
  <img src="docs/screenshots/app-dark.png" alt="LyricBar App settings in dark mode with a violet accent color" width="420">
  <img src="docs/screenshots/app-light.png" alt="LyricBar App settings in light mode with a blue accent color" width="420">
</p>

<p align="center">
  <img src="docs/screenshots/settings-floating.png" alt="LyricBar floating window settings: Look, Position and Behavior tabs, with themes, fonts and colors" width="420">
  <img src="docs/screenshots/settings-lockScreen.png" alt="LyricBar lock screen settings: a small picture of the lock screen that follows your choices, with the cover on the left and the line before" width="420">
</p>

The settings screenshots are the real settings window (rendered from the code of the release they sit next to), and the full-screen ones are the real full-screen views with sample lyrics, all rendered by the build on a Mac. See `scripts/screenshots.sh`. That Mac has no Spotify installed, which is why the Spotify card says **Not installed**.

## Questions

**What is the best lyrics app for Mac?** That depends on what you want. If you want synced lyrics for Spotify or Apple Music in the menu bar and nothing else, Lyric Fever and LyricsX are small and good. If you also want lyrics for YouTube and other music sites, beside the camera notch, full screen, on the lock screen, word by word, or with a built-in equalizer and 8D audio, LyricBar is built for that. It is free and open source, so you can try it without an account.

**Is there a free, open-source alternative to LyricsX or Lyric Fever?** LyricBar is one: free, GPL-3.0 licensed, no account, with the source in this repository. It reads what is playing from the Spotify and Music apps (and from browser tabs, as a beta) and finds lyrics on LRCLIB, with word-timed sources that can be switched off.

**How do I show song lyrics in the Mac menu bar, on the desktop or full screen?** Install LyricBar, play a song, and the lyrics appear in a floating window. Turn on the top bar to use the strip beside the notch, press `⌥⌘F` for full screen, and see Settings → Lock screen for the lock screen.

**Can I put an equalizer or 8D audio on Spotify, YouTube and everything else on my Mac?** Yes: **Settings → Sound**. LyricBar listens to the other apps' sound through a Core Audio tap, runs it through the equalizer and 8D, and plays it in their place. It needs macOS 14.2 or later and asks for System Audio Recording once. Nothing is recorded or sent anywhere, and if anything goes wrong it switches itself off and gives the sound back.

**Why is it GPL-3.0?** So that it stays free for everyone: you can use it, read it, change it and share it, and anyone who shares a changed version has to share their changes too. Versions up to 0.7.29 were first released under the MIT license. Since 14 December 2026 every one of them is also licensed under the GPL-3.0, so the whole project, old and new, can be used under it. A copy someone already has under the MIT terms keeps those terms, because a license once given can't be taken back.

**Is LyricBar free?** Yes. It is licensed under the GNU GPL v3, with no ads, no account and no paid tier.

**Does it work with Apple Music, YouTube Music, Amazon Music or the web players?** Apple Music (the Music app) works, and so does the Spotify desktop app. Music playing in a browser tab works through the **Browser** option (Settings → Music → Where you listen; still in beta): YouTube and YouTube Music, and sites such as Amazon Music, TIDAL, Deezer, SoundCloud, KKBOX, the Spotify and Apple Music web players and others (the list is in Settings, and you can add a site). The desktop apps of Amazon Music, TIDAL and Deezer don't work, because there is nothing on your Mac for LyricBar to ask; use their website in a browser tab instead. None of the extra sites has been tried on a real Mac yet.

**Does it work with a YouTube playlist or a Mix, where each video is a different song?** It is meant to. LyricBar reads which video is playing every moment, so when the playlist moves on (or you press Next) the next video is a new song: its title and channel are read again, its lyrics are looked up on their own, and the lyrics of the song before are cleared. This is checked against a mock YouTube page, not against a real Mix on a real Mac. A long video that holds many songs (a "1 hour of hits" video, or a "[playlist]" upload) is one video to YouTube. If its description lists the songs with times (`0:00 Artist - Song`, `3:41 Artist - Song`, …), LyricBar splits it at those times: each song gets its own name and lyrics, timed from where it starts. If the description names the songs in order but gives no times (a "Tracklist" heading, a numbered list, or lines of `Artist - Song`), LyricBar looks up each song's length in the lyric database and lays the songs end to end. It does this only when those lengths add up to the length of the video, and the start of a song can then be a few seconds out (use **Fix the Lyrics** for that song). The video must be at least ten minutes long and list at least three songs. With no list in the description, or one that does not add up, there is nothing to split by, and LyricBar looks up the one title; it does not listen to the audio. The description is read from the player, or from the data the watch page holds, or by asking the page for it once (YouTube's page text alone only has its first lines until the description is opened). It can be a little out: how long the lengths add up to against the video decides whether the split is called "rough", and a song's start can be tens of seconds out then (**A Song Starts Here Now** moves it). Copy Diagnostics says what was found in a long video's description and which of those it came from. The splitting is checked on the list readers and on a mock page, and the description routes on a public YouTube page in a browser, not on real YouTube videos on a real Mac.

**Where do the lyrics come from?** [LRCLIB](https://lrclib.net), a free community database of synced lyrics, first. Unless you turn them off, Kugou and Better Lyrics (both word-timed, and songs LRCLIB lacks) and NetEase Cloud Music come next. When none of them has the song, the lyrics written in a YouTube video's description and VocaDB (Vocaloid songs) are used; those are text only and are timed by hearing the song once. A folder of your own `.lrc` files comes before all of these. If a song isn't there, or the match is wrong, use **Find Lyrics…** in the menu (under **Fix the Lyrics**).

**It shows the Cantonese lyrics and I'm playing the Mandarin version (or the other way round).** LyricBar cannot hear which one is playing, and the two are filed under nearly the same title at nearly the same length. It uses what the title, the track name or the video's captions say (粵語, 國語, Cantonese, Mandarin), and otherwise takes the first copy it finds. **Fix the Lyrics → Try Another Version** switches to the other version, and **Find Lyrics…** lists every version with its first line and marks the one in use. Your choice is remembered for that song or video.

**Spotify shows lyrics for a song, but LyricBar doesn't. Why?** Spotify's own lyrics are licensed to Spotify and are not available to other apps, so LyricBar can only show what LRCLIB has. Most popular songs are there, many newer, regional or niche ones are not yet. Some songs have several entries, and LyricBar takes the one with timing. If a song only has plain text, LyricBar can spread it evenly across the song (a switch in **Settings → Lyrics**), and it looks again every week in case a timed copy was added. A song with no lyrics anywhere is not looked up again for a day, so replaying it doesn't hit the network; **Reload** (`⌘R`) skips that wait. If you think a song should be found, use **Find Lyrics…**, or [open an issue](https://github.com/ethanyen-nthu/LyricBar/issues) with the song and **Copy Diagnostics**, which now says what each lookup tried.

**Does it log into my Spotify or Apple Music account?** No. LyricBar never signs in to either and never talks to their servers, except to fetch Spotify album art if you turn that on. It only asks the app on your own Mac what is playing.

**What does it send over the internet?** The song's title, artist, album and length go to lrclib.net to find lyrics. With Spotify, the full-screen view also downloads the album cover from Spotify's image servers while it is open (switch off **Settings → Full screen → Use the cover** to stop that). **Share Timing Fix…** is the only thing that uploads lyrics, and only after you confirm a dialog that names the song and the shift: it sends the song's title, artist, album, length and the lyrics with your timing to lrclib.net, and LRCLIB decides what to do with it. Translation never goes over the internet: Apple's Translation runs on your Mac, and the first time, macOS may download that language's data from Apple. With **Settings → Lyrics → Word-by-word lyrics from Kugou** on (it is on for a new install), the title, artist and length go to lyrics.kugou.com for every song (to find word timing, and songs LRCLIB lacks). With **Apple Music's word-by-word lyrics from Better Lyrics** on (also on for a new install), the title, artist, album and length go to api.betterlyrics.org for every song. With **Also search NetEase Cloud Music** on (also on for a new install), the title and artist go to music.163.com when LRCLIB has nothing. With **Look songs up by their names on Apple Music** on (also on for a new install), the title and artist go to Apple's public search, itunes.apple.com, when a song is not found under its own name or its words have no times. The welcome window says this, and each of the four can be switched off in **Settings → Lyrics**; a copy that already had them off keeps them off. Once a day it asks GitHub whether a newer version exists, and updates are checked against a SHA-256 checksum before they are installed. Nothing else.

**Why does macOS ask before opening it?** Every app downloaded from the internet gets a one-time "downloaded from the internet" question, and **Open** answers it. Since 0.5.7 LyricBar is also signed with a Developer ID and notarized by Apple, so the stronger "could not verify" warning no longer appears. Versions up to 0.5.6 weren't notarized and still show it (see Option 2 above). Neither warning is about what the app does, and the code is open for anyone to read.

**Does it work on a MacBook with a notch?** Yes, and the top bar is built for it.

## Control it from other tools

LyricBar answers to `lyricbar://` links, so Shortcuts ("Open URLs"), Raycast, Stream Deck, a script (`open "lyricbar://fullscreen"`) or a link in a note can drive it. They do what the menu already does, and nothing is read or sent.

| Link | Does |
| --- | --- |
| `lyricbar://fullscreen` | Full-screen lyrics on or off (add `/on` or `/off` to set it instead of toggling) |
| `lyricbar://lyrics` | Floating lyrics on or off (`/on`, `/off`) |
| `lyricbar://topbar` | Top bar on or off (`/on`, `/off`) |
| `lyricbar://power` | The whole app on or off: the master switch (`/on`, `/off`) |
| `lyricbar://reload` | Look for this song's lyrics again |
| `lyricbar://offset?by=0.5` | Move this song's lyrics later by that many seconds (negative for earlier, up to 5) |
| `lyricbar://settings` | Open Settings |

Real Shortcuts actions (the kind that show up in the Shortcuts app's list) need an Xcode-built app, which LyricBar's build doesn't have, so for now it is links only.

## Updating

LyricBar checks this repository's [Releases](https://github.com/ethanyen-nthu/LyricBar/releases) every few hours (turn it off in **Settings → General**). **It installs updates by itself** (on by default from 0.7.31; copies that had it off are switched on once, with a notice, and it is a switch in **Settings → General → Install updates automatically**). A new version is downloaded, checked against the checksum published with the release, unpacked, checked again (it must be LyricBar, at the version that was announced, with a whole code signature that names LyricBar), and only then does it replace the old copy and relaunch. It waits until nothing is playing, or half an hour if something always is, because the restart takes a couple of seconds; after it, LyricBar says "updated to …". If an automatic install fails it waits a day before trying again, and the reason is on the About page and in **Copy Diagnostics**. With the switch off, it asks instead, and an **Update and restart** button also appears at the bottom of the Settings sidebar, in the menu bar menu and on the About page. You can also use **Check for Updates…** in the menu bar. Nothing but the version check goes to GitHub. It needs LyricBar to be in a folder you can write to, such as Applications.

If you download a new version by hand instead, open it from the disk image or Downloads. LyricBar sees it isn't in Applications and offers to replace the old copy there.

Releases from 0.5.7 on are signed with a Developer ID certificate. Earlier ones were signed ad hoc, so the first update from one of those may make macOS ask once more whether LyricBar can control Spotify or Music. Click **OK**. After that the permission carries over between updates.

## Nothing showing?

1. Look at the card at the bottom left of **Settings**. If it says **Lyrics ready**, LyricBar has the lyrics but neither the floating window nor the top bar is switched on to show them (the top bar alone only appears when the menu bar is hidden). Tap the card, or open **Settings → General**, and turn on **Floating window**.
2. Turn on **Settings → General → Show demo lyrics**. If sample lyrics appear, the app works and the problem is the connection to your music app (steps 3 and 4).
3. Use the Spotify **desktop app** or the **Music** app (or turn on **Browser** to follow a browser tab), make sure the app is picked under **Settings → Music → Where you listen**, and press play. For a few seconds after launch, and whenever access is missing, the lyrics window says what it is waiting for. If the window is hidden while a song plays, the menu bar icon's menu says why (a hide setting, a song without lyrics, or an app on your hide list in front).
4. Check **System Settings → Privacy & Security → Automation** and make sure **LyricBar → Spotify** (or **Music**) is on. If it was refused once, switch it on there and reopen LyricBar.
5. No permission prompt ever appears, and LyricBar isn't listed under Automation? macOS sometimes loses track of the question. Quit LyricBar, run `tccutil reset AppleEvents io.github.ethanyen-nthu.LyricBar` in Terminal, open LyricBar again with Spotify running, and click **OK** on the prompt. If it still doesn't show, restart your Mac. Meanwhile, LyricBar follows Spotify's own play/pause and track-change notifications, so lyrics appear after you change track or press pause then play.
6. The top bar isn't showing? By default it only appears while the menu bar is hidden (full-screen apps, or when macOS is set to auto-hide the menu bar). To check it works at all, open **Settings → Top bar** and set **When it appears** to **Always**. In Always mode the bar covers the menu bar and its icons, including LyricBar's own; point at the top edge to bring them back. It also steps aside while your pointer is at the top of the screen. The empty strip it uses exists on Macs with a camera notch; on other Macs a full-screen app fills the whole screen, so the bar sits over the top of the app.
7. Lyrics missing for one song only? Click the menu bar icon, open the sliders menu in the panel and try **Find Lyrics…** (or **Import Lyrics File…** if you have a `.lrc`), or reload with the button at the bottom left of Settings, or **⌘R**. See the question above about why Spotify can have lyrics that LyricBar can't find.
8. Pressed play and nothing happened? Lyrics are looked up over the internet, so the first line can take a second or two to appear. If a lookup runs longer than that, the window shows **Loading lyrics…** even with "hide when no lyrics" on. If it says the lookup failed, LyricBar tries again by itself (after 3 seconds, then 6, 12, 24 and every 48), straight away when your network comes back, and again a few seconds after the Mac wakes up or is unlocked. **Reload** does it right now.
9. Lyrics don't show over a full-screen app? Put the app in full screen, wait a few seconds, press **⌘I** (you hear a pop), leave full screen and paste. The report ends with a **Full-screen log**: each time the Space changed, whether the floating window and top bar were really drawn, and what the top bar decided. LyricBar also checks twice a second that the bar is really drawn, and if macOS leaves it out of a full-screen Space it orders it in again, steps its Dock icon aside, or registers it with the Space again; the log says when it had to.
10. Still stuck? Right after it happens, press **⌘I** (or right-click the menu bar icon and choose **Copy Diagnostics**) and paste the result into an [issue](https://github.com/ethanyen-nthu/LyricBar/issues). It shows how long Spotify or Music took to answer, how many of its notifications arrived, and what the lyrics lookup tried. A list of **recent events** at the end (your music app announcing a song, each lookup and how long it took, the Mac waking up) explains a lyric that didn't show a few minutes ago. It includes the title and artist of the song that is playing.

## How it works

- **Song info:** AppleScript asks the app you picked (Spotify or Music) for the track and position once a second, and LyricBar interpolates between samples. Album art comes from Spotify's image servers (if you turn it on) or, for Music, from the Music app itself, once per song, saved in a cache on your Mac. Each question has a 5 second limit, so a busy player can't stall it. Spotify's own play/pause and track-change notifications are applied the moment they arrive, and Music's make LyricBar ask again straight away, so pressing play doesn't wait for the next second. If you decline the Automation permission, Spotify falls back to those notifications alone, which work but can't see seeks or artwork. LyricBar also tells macOS it is doing live work, so it isn't put to sleep while you listen with every window hidden.
- **Lyrics:** LRCLIB, with no account or API key (Spotify doesn't provide lyrics to other apps). If a song has several entries, the timed one wins over a plain-text one, and one failed request doesn't end the search. Results are cached on disk; plain-text-only results are looked up again every week, and a song with no lyrics is not retried for a day. With Kugou on, it is asked about every song: its copy replaces LRCLIB's only when it has the time of every word and agrees with LRCLIB's lines and times, and it is used on its own when LRCLIB has none. With NetEase Cloud Music on, it is tried only when LRCLIB has no timed lyrics. For Chinese songs LyricBar also tries the Traditional and Simplified spelling of the title and artist, since LRCLIB stores whichever the uploader used.
- **YouTube (testing option):** every second, while no music app is playing, AppleScript asks each running supported browser for its YouTube tabs and runs a short script in them that reads the video's title, who uploaded it, the playing time, whether an ad is showing and which caption tracks exist. It never opens a browser that isn't running. A title like "Artist - Song (Official Video) [4K]" is cleaned into a song and an artist (YouTube Music gives them directly). If a person wrote captions in the language of the audio, the page has YouTube's own player ask for them (YouTube only serves them to its player), with the captions hidden meanwhile and the player's caption settings put back afterwards, and the sung lines become the lyrics (several captions of one video are not guessed between, and automatic captions are never used as the lyrics); otherwise the usual lookup runs. For timed lyrics found by name, the same way, the page also has the player fetch the video's automatic captions, which are compared with the lyrics and used for timing only. If that finds nothing, the title is read other ways (the pieces between dashes and bars, in both orders, and each word group searched on its own) and a record counts only when its own track name appears in the video's title and its length agrees.
- **Nothing is sent anywhere else.** LyricBar sends the song's title, artist, album and duration to lrclib.net, fetches album art from Spotify's image servers if you turn that on, and talks to lyrics.kugou.com, api.betterlyrics.org, music.163.com and itunes.apple.com unless you switch those sources off. With the YouTube option on it also fetches the video's thumbnail from YouTube's image server for the cover, and for another music site the cover address that the site's own page gives.

## Build from source

```sh
git clone https://github.com/ethanyen-nthu/LyricBar.git
cd LyricBar
swift test                   # parser, sync and lookup tests
scripts/build-app.sh 0.7.9   # builds build/LyricBar.app (universal, ad-hoc signed)
scripts/make-dmg.sh 0.7.9    # optional: .dmg and .zip
```

You need Xcode or the Xcode command line tools (Swift 5.9+). Publishing a release on GitHub (with a new tag such as `v0.7.9`) makes GitHub Actions build the app and attach the `.dmg` and `.zip` to it. The releases on GitHub are then signed and notarized by a separate signer ([how that works](docs/SIGNING.md)); a build you make yourself is ad-hoc signed and shows the macOS warning.

## Roadmap

The window code is separate from the lyrics engine, so more display styles can be added without touching it.

- Word timing from online sources (none of the free ones serve it yet; it works today with an enhanced `.lrc` you import)
- Real Shortcuts actions, which need an Xcode-built app
- More interface languages, furigana for Japanese, and more players (YouTube and other music sites in the browser are in testing)
- Translation in the top bar

## Contributing and support

Found a bug or have an idea? [Open an issue](https://github.com/ethanyen-nthu/LyricBar/issues). If LyricBar is useful to you, a star on the repository helps other people find it.

## Notes

Lyrics belong to their rights holders. LyricBar only displays what LRCLIB serves and stores nothing beyond a local cache. LyricBar is not affiliated with Spotify or Apple.

Made by [Ethanyen-nthu](https://github.com/ethanyen-nthu). Licensed under the [GNU General Public License v3.0](LICENSE): free to use, study, change and share, and changed versions you share must stay open under the same license. Every version, including 0.7.29 and earlier (first released under the MIT license), is also licensed under the GPL-3.0 from 14 December 2026.
