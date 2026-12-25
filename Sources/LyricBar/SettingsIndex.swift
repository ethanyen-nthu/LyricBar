// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import LyricBarCore
import SwiftUI

/// A setting the search can take someone to: its page, the tab or folded group it is in, and its row.
/// `scripts/check-search.py` checks that every row in Settings is listed here, and the self-test opens each one.
struct SettingsItem: Identifiable, Equatable {
    /// The row's name in English, which is also the key of its translations.
    let key: String
    let tab: SettingsTab
    /// The small tab of a long page (`FloatingPart` and its like), by its raw value.
    var part: String?
    /// The group it is in, by its English name. A folded one is opened.
    var section: String?
    /// The row to show when this one is not there, because it only appears with that one switched on.
    var fallback: String?
    /// Other words people use for it.
    var words: String = ""

    var id: String { "\(tab.rawValue)/\(part ?? "")/\(section ?? "")/\(key)" }
    var title: String { tr(key) }

    /// "Floating window, Type"
    var place: String {
        ([tab.title] + [section].compactMap { $0 }.map { tr($0) }.filter { $0 != title && $0 != tab.title }).joined(separator: ", ")
    }

    /// Items that are a group's heading rather than a row in it.
    static let headings = ["Where do you want lyrics?", "Where you listen", "Quick looks", "Theme", "Color", "Placement", "Look"]

    /// Items that are a whole page, with no row to point at.
    var isPage: Bool { title == tab.title }

    var entry: SettingsSearch.Entry {
        SettingsSearch.Entry(titles: title == key ? [key] : [title, key], words: [words], places: [place, tab.rawValue, section ?? ""])
    }
}

enum SettingsIndex {
    static func search(_ query: String) -> [SettingsItem] {
        let all = items
        return SettingsSearch.find(query, in: all.map(\.entry)).map { all[$0] }
    }

    static var items: [SettingsItem] {
        fixed + HotKeyAction.allCases.map {
            // "toggleTopBar" also says it in English when the interface is in another language.
            let spelled = $0.rawValue.reduce(into: "") { text, letter in text += letter.isUppercase ? " \(letter)" : String(letter) }
            return SettingsItem(key: $0.title, tab: .hotkeys, section: "Shortcuts", words: "shortcut key keyboard hotkey command " + spelled)
        }
    }

    private static func on(_ tab: SettingsTab, _ part: String?, _ section: String?, _ rows: [(key: String, words: String, fallback: String?)]) -> [SettingsItem] {
        rows.map { SettingsItem(key: $0.key, tab: tab, part: part, section: section, fallback: $0.fallback, words: $0.words) }
    }

    private static func row(_ key: String, _ words: String = "", or fallback: String? = nil) -> (key: String, words: String, fallback: String?) {
        (key, words, fallback)
    }

    private static let fixed: [SettingsItem] = groups.flatMap { $0 }

    private static let groups: [[SettingsItem]] = [
        on(.general, nil, "Master switch", [
            row("LyricBar On", "power disable enable off quit stop everything master 開關 開啟 關閉"),
        ]),
        on(.general, nil, "Where do you want lyrics?", [
            row("Where do you want lyrics?", "display place show floating window top bar notch 位置 顯示"),
        ]),
        on(.general, nil, "When both are on", [
            row("Hide the floating window while the top bar shows", "duplicate both twice", or: "Where do you want lyrics?"),
        ]),
        on(.general, nil, "Visibility", [
            row("Hide when paused", "pause stop disappear"),
            row("Hide when a song has no lyrics", "missing not found empty"),
        ]),
        on(.general, nil, "Hide in these apps", [
            row("Add an app", "hide zoom keynote meeting presentation game exclude block apps 隱藏"),
        ]),
        on(.general, nil, "Menu bar", [
            row("Open a player panel when clicking the menu bar icon", "menubar player controls dropdown popover click"),
            row("Show the current line in the menu bar", "menubar text ticker scrolling 選單列"),
        ]),
        on(.general, nil, "Try it", [
            row("Show demo lyrics", "sample test preview example"),
        ]),
        on(.currentSong, nil, nil, [
            row("Current song", "now playing resync line up reload cover artwork whole lyrics copy wrong 歌曲 同步"),
        ]),
        on(.music, nil, "Where you listen", [
            row("Where you listen", "spotify apple music itunes player source app connect 播放器"),
        ]),
        on(.music, nil, "Switching", [
            row("Follow whichever app is playing", "switch automatic spotify apple music both"),
        ]),
        on(.music, nil, "Music in the browser", [
            row("Follow music in the browser", "youtube chrome safari brave edge arc vivaldi web video tab javascript 瀏覽器"),
            row("Other music sites", "web tidal deezer soundcloud kkbox amazon bandcamp website", or: "Follow music in the browser"),
            row("More sites", "add website url domain", or: "Follow music in the browser"),
            row("Use the video's own captions", "youtube subtitles cc 字幕", or: "Follow music in the browser"),
            row("Line the lyrics up with the video", "youtube sync timing intro mv", or: "Follow music in the browser"),
            row("Skip videos that aren't music", "youtube podcast tutorial ignore", or: "Follow music in the browser"),
            row("Read the comments for a song list", "youtube mix playlist tracklist timestamps pinned", or: "Follow music in the browser"),
        ]),
        on(.music, nil, "Apple Music's equalizer", [
            row("Apple Music's equalizer", "eq bass treble preset itunes sound mode"),
        ]),
        on(.sound, nil, nil, [
            row("Quick looks", "preset dreamy slowed reverb karaoke concert effect one tap 效果"),
            row("Play the sound on", "output device airpods bluetooth speaker headphones earphones airplay display export audio 輸出 耳機 喇叭 藍牙"),
            row("Tune for your headphones", "quality better sound airpods sony bose beats sennheiser autoeq correction harman headphone 耳機 音質"),
            row("Clearest sound", "quality better detail clean lossless hifi 音質"),
            row("What limits it now", "quality bluetooth aac lossless spotify very high normalize call microphone 音質"),
            row("Noise cancelling on your AirPods", "anc active noise cancellation transparency 降噪", or: "Block out noise"),
            row("Equalizer", "eq bass treble boost bands frequency preset rock pop loudness 低音 高音"),
            row("8D audio", "surround spatial rotate circle headphones 3d 環繞"),
            row("Reverb", "echo hall room cathedral space 混響 迴音"),
            row("Lo-fi", "lofi tape vintage warm vinyl"),
            row("Muffled", "next room low pass underwater club"),
            row("Vocal remover", "karaoke instrumental remove singer voice sing along 伴奏 去人聲"),
            row("Wider sound", "stereo width wide spacious"),
            row("Pitch", "key tone semitone transpose lower raise higher deeper c major d major minor scale sing nightcore 升降調 變調"),
            row("Block out noise", "noise cancelling cancellation anc brown pink white rain sleep focus study background mask quiet parts 降噪 白噪音 雨聲"),
            row("Keep the volume steady", "loudness quiet normalize level louder 音量"),
            row("Video speed", "slow slowed fast sped up tempo rate youtube playback 速度"),
        ]),
        on(.floating, nil, "Show", [
            row("Show the floating window", "overlay desktop lyrics on off widget"),
        ]),
        on(.floating, "look", "Theme", [
            row("Theme", "noir champagne frosted minimal amber style skin preset 主題"),
        ]),
        on(.floating, "look", "Type", [
            row("Font", "typeface family letters 字型"),
            row("Style", "font serif rounded monospaced design", or: "Font"),
            row("Weight", "font bold thin heavy thick 粗體"),
            row("Size", "font text bigger smaller large 字體大小"),
            row("Alignment", "left center right centre align"),
            row("Other lines", "size previous next inactive smaller"),
            row("Line spacing", "gap leading distance between lines 行距"),
        ]),
        on(.floating, "look", "Color", [
            row("Color", "colour text highlight sung current line 顏色"),
        ]),
        on(.floating, "look", "Window", [
            row("Background", "blur glass transparent solid 背景"),
            row("Background opacity", "transparency see through 透明度", or: "Background"),
            row("Corner radius", "round rounded corners", or: "Background"),
            row("Edge highlight", "border outline stroke", or: "Background"),
            row("Space inside the window", "padding margin inset"),
            row("Fade the whole window", "opacity transparency transparent dim 透明"),
        ]),
        on(.floating, "look", "Effects", [
            row("Word by word", "karaoke highlight sung follow"),
            row("Text shadow", "drop shadow readable glow"),
            row("Soft fade at top and bottom", "edge gradient mask"),
            row("Album art", "cover artwork picture image 封面"),
            row("Album art on the", "cover side left right", or: "Album art"),
            row("Song title and artist", "header name track info"),
        ]),
        on(.floating, "position", "Edit on screen", [
            row("Drag and resize", "move edit layout position 移動"),
        ]),
        on(.floating, "position", "Placement", [
            row("Placement", "position corner top bottom left right center middle move 位置"),
            row("Distance from edge", "margin offset padding", or: "Placement"),
        ]),
        on(.floating, "position", "Size", [
            row("Width", "wide narrow resize"),
            row("Height", "tall short resize"),
        ]),
        on(.floating, "position", "Display", [
            row("Show on", "monitor screen external second display 螢幕"),
        ]),
        on(.floating, "behavior", "Behavior", [
            row("Over full-screen apps", "fullscreen above games video on top spaces"),
            row("Click a line to jump there", "seek skip tap"),
        ]),
        on(.floating, "behavior", "Interaction", [
            row("Lock position", "drag fixed pin move stop"),
            row("Click-through", "mouse pass through ignore clicks 穿透"),
        ]),
        on(.topBar, "show", "Show", [
            row("Show lyrics in the top bar", "notch menu bar strip on off 瀏海"),
            row("When it appears", "always full screen only menu bar hidden"),
            row("Step aside when I point at the top", "mouse hover hide menu", or: "When it appears"),
            row("Follow the app in front", "monitor screen display active", or: "When it appears"),
        ]),
        on(.topBar, "show", "Lines", [
            row("Show the next line", "two lines upcoming"),
            row("Keep each line on its side", "swing alternate", or: "Show the next line"),
            row("Lines sit", "notch edge near position", or: "Show the next line"),
            row("Text position", "left right center side", or: "Show the next line"),
            row("Show ♪ in instrumental breaks", "note music gap"),
            row("Romanization", "pinyin romaji latin"),
        ]),
        on(.topBar, "text", "Text", [
            row("Use a different font here", "typeface own"),
            row("Font", "typeface family letters", or: "Use a different font here"),
            row("Style", "font serif rounded", or: "Use a different font here"),
            row("Weight", "font bold thin", or: "Use a different font here"),
            row("Text shadow", "drop shadow readable"),
            row("Fade between lines", "animation transition"),
            row("Word by word", "karaoke highlight sung"),
        ]),
        on(.topBar, "colors", "Colors", [
            row("Solid bar across the top", "background black fill"),
            row("Opacity", "transparency see through", or: "Solid bar across the top"),
            row("Bar color", "colour background", or: "Solid bar across the top"),
            row("Current line", "text color colour highlight sung"),
            row("Next line", "text color colour upcoming", or: "Current line"),
            row("Colors", "colour text highlight reset"),
        ]),
        on(.topBar, "size", "Size and position", [
            row("Bar height", "automatic tall thick"),
            row("Height", "tall bar size", or: "Bar height"),
            row("Text height", "vertical offset move up down", or: "Bar height"),
            row("Distance from the notch and edges", "margin gap spacing padding"),
            row("Layout", "reset default position"),
        ]),
        on(.lockScreen, nil, "Show", [
            row("Show lyrics", "lock screen locked on off 鎖定畫面"),
            row("Position", "lock screen move place drag", or: "Show lyrics"),
            row("Line before", "previous last", or: "Show lyrics"),
            row("Next line", "upcoming after", or: "Show lyrics"),
            row("Album cover", "artwork picture art 封面", or: "Show lyrics"),
        ]),
        on(.lockScreen, "lines", "Lines shown", [
            row("Text size", "font bigger smaller large", or: "Show lyrics"),
            row("Word by word", "karaoke highlight sung", or: "Show lyrics"),
        ]),
        on(.lockScreen, "look", "Text and background", [
            row("Text color", "colour highlight sung", or: "Show lyrics"),
            row("Align text", "left center right alignment", or: "Show lyrics"),
            row("Darken the background", "dim black readable", or: "Show lyrics"),
        ]),
        on(.lockScreen, "show", "On screen", [
            row("Cover size", "artwork album bigger", or: "Show lyrics"),
            row("Song and artist", "title name track", or: "Show lyrics"),
            row("Song and artist below the lines", "title name track under", or: "Show lyrics"),
            row("Progress bar", "time timeline", or: "Show lyrics"),
            row("Time played and left", "elapsed remaining duration", or: "Show lyrics"),
        ]),
        on(.lockScreen, "size", "Size", [
            row("Width", "wide narrow", or: "Show lyrics"),
            row("Height", "tall short", or: "Show lyrics"),
        ]),
        on(.fullScreen, nil, "Start", [
            row("Full-screen lyrics", "open fullscreen tv party monitor 全螢幕"),
        ]),
        on(.fullScreen, nil, "Look", [
            row("Look", "style theme glow big type poster cover stage abstract art"),
        ]),
        on(.fullScreen, "lyrics", "Lyric effects", [
            row("Words as they are sung", "karaoke word by word highlight fill colour"),
            row("Current line", "breathing zoom float glow animation"),
            row("Lines on screen", "how many number amount"),
            row("Background motion", "calm lively animation moving"),
        ]),
        on(.fullScreen, "text", "Text and background", [
            row("Text size", "font bigger smaller large"),
            row("Font", "typeface family letters"),
            row("Darken the background", "dim black readable"),
        ]),
        on(.fullScreen, "show", "Arrange", [
            row("Arrange the parts", "drag move layout position"),
            row("Lyrics line up", "align left center right"),
            row("Sound bars", "visualizer spectrum equalizer bars music level 頻譜"),
            row("Cover size", "artwork album bigger"),
            row("Put every part back", "reset default layout"),
        ]),
        on(.fullScreen, "show", "On screen", [
            row("Song and artist", "title name track info"),
            row("Album cover", "artwork picture art 封面"),
            row("Progress bar", "time timeline"),
            row("Time played and left", "elapsed remaining duration"),
            row("Clock", "time hour 時鐘"),
            row("Translation", "translate translated line"),
            row("Dots in breaks", "instrumental gap wait"),
        ]),
        on(.fullScreen, "display", "Display", [
            row("Show on", "monitor screen external second tv 螢幕"),
            row("Keep the screen awake", "sleep dim caffeine"),
            row("Use the cover", "album art colours picture"),
        ]),
        on(.fullScreen, "display", "When you're away", [
            row("Open full screen when idle", "screensaver screen saver automatic away 螢幕保護"),
            row("After", "minutes wait idle time", or: "Open full screen when idle"),
            row("Close the moment anything moves", "mouse wake", or: "Open full screen when idle"),
        ]),
        on(.lyrics, nil, "Timing", [
            row("Offset for all songs", "delay sync early late timing latency 延遲 時間"),
            row("Languages it can hear", "listening dictation speech chinese japanese korean english download add 聽寫", or: "Listen to the music to line the lyrics up"),
            row("Hear words as exactly as possible", "word timing accuracy network model large download megabytes better precise 準確 逐字", or: "Listen to the music to line the lyrics up"),
            row("Remembered timing", "forget saved sync listening song learned reset 記住 忘記", or: "Listen to the music to line the lyrics up"),
            row("Listen to the music to line the lyrics up", "sync timing microphone speech recognition align automatic accurate wrong late early 同步"),
        ]),
        on(.lyrics, nil, "Lines shown", [
            row("Previous lines", "how many number before"),
            row("Upcoming lines", "how many number after next"),
            row("Show ♪ in instrumental breaks", "note music gap"),
        ]),
        on(.lyrics, nil, "Non-Latin lyrics", [
            row("Romanization", "pinyin romaji latin pronunciation chinese japanese korean 拼音 羅馬字"),
        ]),
        on(.lyrics, nil, "Translation", [
            row("Translate lyrics", "translation language english chinese 翻譯"),
            row("Translate into", "translation language target", or: "Translate lyrics"),
            row("Show in the floating window", "translation overlay", or: "Translate lyrics"),
        ]),
        on(.lyrics, nil, "Sources", [
            row("Use unsynced lyrics as a fallback", "plain text no timing"),
            row("Hand-timed word-by-word lyrics from AMLL TTML DB", "karaoke source"),
            row("Word-by-word lyrics from Kugou", "karaoke source chinese 酷狗"),
            row("Apple Music's word-by-word lyrics from Better Lyrics", "karaoke source"),
            row("Look songs up by their names on Apple Music", "korean english artist alias itunes search not found missing"),
            row("Vocaloid lyrics from VocaDB", "miku vocaloid japanese source ボカロ 初音 lyrics"),
            row("Lyrics folder", "lrc files own local import"),
            row("Save the lyrics I find into it", "export download lrc file backup", or: "Lyrics folder"),
            row("Also search NetEase Cloud Music", "source chinese 網易雲"),
        ]),
        on(.lyrics, nil, "Fix this song's lyrics", [
            row("Reload lyrics", "refresh again search retry"),
            row("Wrong lyrics?", "incorrect different version find search match"),
            row("Share a timing fix", "upload lrclib contribute correct"),
            row("Time them yourself", "sync manual tap space timing"),
            row("Have a lyrics file?", "import lrc txt load"),
            row("Lyrics cache", "clear delete storage saved"),
        ]),
        on(.hotkeys, nil, "Where they work", [
            row("Enable global hotkeys", "keyboard shortcuts keys disable 快捷鍵"),
        ]),
        on(.app, nil, "Interface", [
            row("Appearance", "dark light mode theme night 深色 淺色"),
            row("Accent color", "colour highlight black white gold blue 強調色"),
        ]),
        on(.app, nil, "Startup", [
            row("Open at login", "start startup boot launch automatically 開機 登入"),
            row("Show the menu bar icon", "menubar missing hidden icon"),
            row("Show LyricBar in the Dock", "dock icon"),
            row("Check for updates automatically", "update version new"),
            row("Install updates automatically", "update version upgrade 更新"),
        ]),
        on(.app, nil, "Settings file", [
            row("Export settings", "backup save move transfer"),
            row("Import settings", "restore backup load transfer"),
        ]),
        on(.app, nil, nil, [
            row("Language", "english chinese japanese korean traditional simplified translate interface 語言 中文"),
        ]),
        on(.about, nil, nil, [
            row("About", "version update help bug report problem diagnostics github welcome guide contact license 關於 問題"),
        ]),
    ]
}

// MARK: - Going to a setting

/// Where the search is taking someone, while the page scrolls there and the row lights up.
struct SettingsTarget: Equatable {
    var item: SettingsItem
    /// The name to look for on the page: the row's own, or the one to fall back on.
    var title: String
    var token: Int
}

/// Marks a row so the search can scroll to it, and lights it up for a moment when it does.
private struct SettingsAnchor: ViewModifier {
    let title: String
    @State private var lit = false
    @State private var seen = 0

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous)
                    .fill(UI.accent.opacity(lit ? 0.14 : 0))
                    .padding(.horizontal, -10)
                    .allowsHitTesting(false)
            }
            .id(SettingsAnchorID.of(title))
            .onReceive(SettingsRouter.shared.$target) { target in
                guard let target, target.title == title, target.token != seen else { return }
                seen = target.token
                SettingsRouter.shared.noteFound(target.token)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    withAnimation(.lbOut(0.25)) { lit = true }
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    withAnimation(.lbOut(0.6)) { lit = false }
                }
            }
    }
}

extension View {
    func settingsAnchor(_ title: String) -> some View { modifier(SettingsAnchor(title: title)) }
}

enum SettingsAnchorID {
    static func of(_ title: String) -> String { "setting:" + title }
}

// MARK: - The search field and its results

/// The field at the top of the sidebar. Command-F goes to it, Return opens the first result, Esc clears it.
struct SettingsSearchField: View {
    @ObservedObject var router: SettingsRouter
    @FocusState private var focused: Bool
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous)
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(focused ? UI.accent : UI.textTertiary)
                .accessibilityHidden(true)
            TextField(tr("Search settings"), text: $router.query)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(UI.textPrimary)
                .focused($focused)
                .onSubmit {
                    if let first = SettingsIndex.search(router.query).first { open(first) }
                }
                .onExitCommand {
                    if router.query.isEmpty { focused = false } else { router.query = "" }
                }
            if !router.query.isEmpty {
                Button { router.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(UI.textTertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Clear the search"))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(shape.fill(UI.ink.opacity(focused || hovering ? 0.08 : 0.05)))
        .overlay(shape.strokeBorder(focused ? UI.accent.opacity(0.7) : UI.ink.opacity(0.12), lineWidth: 1))
        .contentShape(shape)
        .onTapGesture { focused = true }
        .onHover { hovering = $0 }
        .animation(.lbOut(0.12), value: focused)
        .animation(.lbOut(0.12), value: hovering)
        .background {
            // Command-F from anywhere in the window.
            Button("") { focused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private func open(_ item: SettingsItem) {
        focused = false
        router.reveal(item)
    }
}

/// What the search found, in place of the page.
struct SettingsSearchResults: View {
    @ObservedObject var router: SettingsRouter

    var body: some View {
        let found = SettingsIndex.search(router.query)
        SettingsPage(tr("Search"), found.isEmpty
            ? String(format: tr("No setting matches “%@”."), router.query)
            : tr("Click a setting to go to it. Return opens the first one.")) {
            if found.isEmpty {
                Text(tr("Try another word, such as font, volume or YouTube."))
                    .font(.system(size: 13))
                    .foregroundStyle(UI.textSecondary)
            } else {
                SettingsCard {
                    ForEach(found.prefix(14)) { item in
                        ResultRow(item: item, first: item == found.first) { router.reveal(item) }
                    }
                }
            }
        }
    }

    private struct ResultRow: View {
        let item: SettingsItem
        let first: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 14) {
                    Image(systemName: item.tab.symbol)
                        .font(.system(size: 13))
                        .foregroundStyle(hovering || first ? UI.accent : UI.textTertiary)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(UI.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(item.place)
                            .font(.system(size: 11.5))
                            .foregroundStyle(UI.textSecondary)
                    }
                    Spacer(minLength: 12)
                    Image(systemName: first ? "return" : "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(UI.textTertiary)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous)
                        .fill(UI.ink.opacity(hovering ? 0.06 : 0))
                        .padding(.horizontal, -10)
                }
                .overlay(alignment: .bottom) { UI.line.frame(height: 1) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.lbOut(0.12), value: hovering)
        }
    }
}
