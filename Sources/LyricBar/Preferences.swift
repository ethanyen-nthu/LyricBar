// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Carbon.HIToolbox
import Combine
import LyricBarCore
import SwiftUI

// MARK: - Value types

struct RGBAColor: Codable, Equatable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.white
        self.init(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent), Double(ns.alphaComponent))
    }

    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            Double((hex >> 16) & 0xFF) / 255,
            Double((hex >> 8) & 0xFF) / 255,
            Double(hex & 0xFF) / 255,
            alpha
        )
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    /// Rough perceived brightness, 0...1, ignoring alpha.
    var luminance: Double { 0.299 * r + 0.587 * g + 0.114 * b }
}

/// How the top bar shows a line as it is sung.
enum TopBarWordMode: String, Codable, CaseIterable, Identifiable {
    /// The whole line at once.
    case off
    /// The whole line, with each word brightening when it is sung.
    case highlight
    /// Each word appears when it is sung.
    case reveal
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return tr("Off")
        case .highlight: return tr("Light up")
        case .reveal: return tr("Reveal")
        }
    }
}

/// Where the album cover sits next to the lyrics on the lock screen.
enum LockCoverPlace: String, Codable, CaseIterable, Identifiable {
    case above, left, right
    var id: String { rawValue }

    var title: String {
        switch self {
        case .above: return tr("Above the lyrics")
        case .left: return tr("Left of the lyrics")
        case .right: return tr("Right of the lyrics")
        }
    }
}

/// Which side of the floating lyrics the album art sits on.
enum ArtSide: String, Codable, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }

    var title: String {
        switch self {
        case .left: return tr("Left")
        case .right: return tr("Right")
        }
    }
}

enum TextAlignChoice: String, Codable, CaseIterable, Identifiable {
    case leading, center, trailing
    var id: String { rawValue }

    var title: String {
        switch self {
        case .leading: return tr("Left")
        case .center: return tr("Center")
        case .trailing: return tr("Right")
        }
    }
    var alignment: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
    var horizontal: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
    var textAlignment: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

enum FontWeightChoice: String, Codable, CaseIterable, Identifiable {
    case regular, medium, semibold, bold, heavy
    var id: String { rawValue }

    var title: String { rawValue.capitalized }
    var weight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }
    var nsWeight: NSFont.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }
}

enum FontDesignChoice: String, Codable, CaseIterable, Identifiable {
    case standard, rounded, serif, monospaced
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return tr("Sans")
        case .rounded: return tr("Rounded")
        case .serif: return tr("Serif")
        case .monospaced: return tr("Mono")
        }
    }
    var design: Font.Design {
        switch self {
        case .standard: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
    var nsDesign: NSFontDescriptor.SystemDesign {
        switch self {
        case .standard: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
}

enum ScreenAnchor: String, Codable, CaseIterable, Identifiable {
    case topLeft, topCenter, topRight
    case middleLeft, middleCenter, middleRight
    case bottomLeft, bottomCenter, bottomRight
    case custom

    var id: String { rawValue }

    static let grid: [[ScreenAnchor]] = [
        [.topLeft, .topCenter, .topRight],
        [.middleLeft, .middleCenter, .middleRight],
        [.bottomLeft, .bottomCenter, .bottomRight],
    ]

    /// 0 = left, 1 = center, 2 = right
    var column: Int {
        switch self {
        case .topLeft, .middleLeft, .bottomLeft: return 0
        case .topCenter, .middleCenter, .bottomCenter, .custom: return 1
        case .topRight, .middleRight, .bottomRight: return 2
        }
    }

    /// 0 = top, 1 = middle, 2 = bottom
    var row: Int {
        switch self {
        case .topLeft, .topCenter, .topRight: return 0
        case .middleLeft, .middleCenter, .middleRight, .custom: return 1
        case .bottomLeft, .bottomCenter, .bottomRight: return 2
        }
    }

    var title: String {
        switch self {
        case .topLeft: return tr("Top left")
        case .topCenter: return tr("Top center")
        case .topRight: return tr("Top right")
        case .middleLeft: return tr("Middle left")
        case .middleCenter: return tr("Center")
        case .middleRight: return tr("Middle right")
        case .bottomLeft: return tr("Bottom left")
        case .bottomCenter: return tr("Bottom center")
        case .bottomRight: return tr("Bottom right")
        case .custom: return tr("Custom (dragged)")
        }
    }
}

// MARK: - Hotkeys

enum HotKeyAction: String, Codable, CaseIterable, Identifiable {
    case toggleOverlay, toggleClickThrough, offsetEarlier, offsetLater, toggleEditLayout, openSettings, toggleTopBar, reloadLyrics, copyDiagnostics, toggleFullScreen, toggleSound
    var id: String { rawValue }

    /// One line under the shortcut, with the keys it is currently set to.
    func detail(for binding: HotKeyBinding) -> String {
        let keys = binding.display
        switch self {
        case .toggleOverlay: return String(format: tr("%@ hides the floating lyrics, or brings them back."), keys)
        case .toggleClickThrough: return String(format: tr("%@ lets clicks pass through the lyrics to the app underneath."), keys)
        case .offsetEarlier: return String(format: tr("%@ shows this song's lyrics half a second earlier, if they run late."), keys)
        case .offsetLater: return String(format: tr("%@ shows this song's lyrics half a second later, if they run early."), keys)
        case .toggleEditLayout: return String(format: tr("%@ lets you drag the lyrics anywhere and resize them on screen."), keys)
        case .openSettings: return String(format: tr("%@ opens this window."), keys)
        case .toggleTopBar: return String(format: tr("%@ shows or hides the lyrics at the top of the screen."), keys)
        case .reloadLyrics: return String(format: tr("%@ looks for this song's lyrics again."), keys)
        case .copyDiagnostics: return String(format: tr("%@ copies a report to paste when you ask for help."), keys)
        case .toggleFullScreen: return String(format: tr("%@ opens the lyrics full screen, or closes them."), keys)
        case .toggleSound: return String(format: tr("%@ switches all sound effects off, or back on as they were."), keys)
        }
    }

    var title: String {
        switch self {
        case .toggleOverlay: return tr("Show / hide floating lyrics")
        case .toggleClickThrough: return tr("Toggle click-through")
        case .offsetEarlier: return tr("Lyrics earlier (−0.5 s)")
        case .offsetLater: return tr("Lyrics later (+0.5 s)")
        case .toggleEditLayout: return tr("Edit layout (drag and resize)")
        case .openSettings: return tr("Open Settings")
        case .toggleTopBar: return tr("Show / hide top bar lyrics")
        case .reloadLyrics: return tr("Reload lyrics")
        case .copyDiagnostics: return tr("Copy diagnostics")
        case .toggleFullScreen: return tr("Show / hide full-screen lyrics")
        case .toggleSound: return tr("Sound effects on / off")
        }
    }

    /// Command with a letter. A global hotkey is handled before the app in front sees it, so
    /// these replace ⌘L, ⌘T, ⌘R and friends in other apps; "Only when Spotify or LyricBar is in
    /// front" in Settings → Hotkeys leaves them alone.
    var defaultBinding: HotKeyBinding {
        let mods = HotKeyBinding.command
        switch self {
        case .toggleOverlay: return HotKeyBinding(keyCode: 37, modifiers: mods, label: "L")
        case .toggleClickThrough: return HotKeyBinding(keyCode: 40, modifiers: mods, label: "K")
        case .offsetEarlier: return HotKeyBinding(keyCode: 33, modifiers: mods, label: "[")
        case .offsetLater: return HotKeyBinding(keyCode: 30, modifiers: mods, label: "]")
        case .toggleEditLayout: return HotKeyBinding(keyCode: 14, modifiers: mods, label: "E")
        case .openSettings: return HotKeyBinding(keyCode: 43, modifiers: mods, label: ",")
        case .toggleTopBar: return HotKeyBinding(keyCode: 17, modifiers: mods, label: "T")
        case .reloadLyrics: return HotKeyBinding(keyCode: 15, modifiers: mods, label: "R")
        case .copyDiagnostics: return HotKeyBinding(keyCode: 34, modifiers: mods, label: "I")
        case .toggleFullScreen: return HotKeyBinding(keyCode: 3, modifiers: mods | UInt32(optionKey), label: "F")
        case .toggleSound: return HotKeyBinding(keyCode: 1, modifiers: mods | UInt32(optionKey), label: "S")
        }
    }
}

struct HotKeyBinding: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32   // Carbon modifier mask
    var label: String

    static let command = UInt32(cmdKey)
    /// What the defaults were before they became plain Command shortcuts.
    static let legacyControlCommand = UInt32(controlKey | cmdKey)

    /// How a menu item shows this shortcut, or nil for keys a menu can't show (arrows, F-keys).
    var menuKeyEquivalent: (key: String, mask: NSEvent.ModifierFlags)? {
        guard label.count == 1 else { return nil }
        var mask: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { mask.insert(.command) }
        if modifiers & UInt32(optionKey) != 0 { mask.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { mask.insert(.control) }
        if modifiers & UInt32(shiftKey) != 0 { mask.insert(.shift) }
        return (label.lowercased(), mask)
    }

    /// Shift alone would take a letter away from typing in every app.
    var hasRealModifier: Bool { modifiers & UInt32(cmdKey | controlKey | optionKey) != 0 }

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + label
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.shift) { m |= shiftKey }
        return UInt32(m)
    }

    private static let specialKeys: [UInt16: String] = [
        123: "←", 124: "→", 125: "↓", 126: "↑", 49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦",
        115: "Home", 119: "End", 116: "PgUp", 121: "PgDn",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    static func label(for event: NSEvent) -> String {
        if let special = specialKeys[event.keyCode] { return special }
        return (event.charactersIgnoringModifiers ?? "?").uppercased()
    }
}

// MARK: - Preferences

struct Preferences: Codable, Equatable {
    // General
    var showOverlay = true
    /// Which music app LyricBar follows.
    var musicApp = MusicApp.spotify
    /// Switch to the other music app by itself when that one is playing and this one is not.
    var followPlayingApp = true
    /// Testing: follow a YouTube or YouTube Music tab in the browser when no music app is
    /// playing. Off unless chosen.
    var youTubeEnabled = false
    /// With it, captions a person wrote for the video are used as the timed lyrics.
    var youTubeCaptions = true
    /// Compare the lyrics with the video's captions and move them when the video starts with an intro.
    var youTubeAlign = true
    /// A video's automatic captions when no lyrics are found anywhere: to find out which song it is, and to show.
    var youTubeAutoLyrics = true
    /// On unless turned off (macOS asks for System Audio Recording and Speech Recognition the first time). Listen to the music itself (on this Mac, with Apple's speech recognition) and start or move the lyrics to when the words are really sung.
    var listenToAlign = true
    /// Hear the words with the large network too (Macs with an Apple chip). It is 78 MB to fetch, so only who asks for it gets it.
    /// (Up to 0.7.67 this was `useSpeechModel`, on for everybody; what was saved under that name was nobody's choice.)
    var getSpeechModel = false
    /// When no lyrics are found by a song's name, listen to it to find out which song it is.
    var hearWhenMissing = true
    /// Skip a YouTube video that lists no music, has no music hashtags and is not in the Music category (a podcast, a lecture), instead of looking up lyrics for it.
    var youTubeSongsOnly = true
    /// For a long YouTube video that shows no song list, scroll its page down to the comments and back once, so YouTube loads them and a pinned comment that lists the songs can be read.
    var youTubeReadComments = true
    /// Plays YouTube and YouTube Music videos in the browser at `browserSpeed` times normal speed.
    var browserSpeedOn = false
    var browserSpeed = 0.85
    /// Whether the pitch follows the speed (a record played slower) or stays the same.
    var browserSpeedPitch = true
    /// The icon in the menu bar. macOS remembers an icon that was dragged out of the bar (Command-drag) and keeps it hidden; this brings it back.
    var showMenuBarIcon = true
    /// Also follow Amazon Music, TIDAL, Deezer, SoundCloud and the other music sites open in a browser tab.
    var webPlayersEnabled = true
    /// More sites to follow, typed by the person (host names, separated by commas).
    var webPlayerSites = ""
    var hideWhenPaused = false
    var hideWhenNoLyrics = true
    var showOverFullscreen = true
    var checkForUpdates = true
    /// Install a new version without asking, once nothing is playing. Off unless chosen.
    var autoInstallUpdates = true
    /// On by default, so the app shows in the Dock and the app switcher (⌘Tab) and is easy to find.
    var showInDock = true
    /// Whether the Dock icon's new default has been applied to this install. Settings saved before it
    /// existed lack it, and get the icon switched on once; after that the choice is theirs.
    var dockDefaultApplied = true
    var language: UILanguage = .system
    /// The current line as text beside the menu bar icon. Off unless chosen: on a Mac with a
    /// notch a wider icon can end up hidden behind it.
    var menuBarLyric = false
    /// A click on the menu bar icon opens the player panel; the plain menu is a right-click away.
    /// Off, a click opens the menu, as it did before the panel.
    var menuBarPanel = true
    /// Bundle IDs of apps that hide the lyrics while they are in front.
    var hideInApps: [String] = []

    // Full-screen lyrics
    var fullScreenStyle = FullScreenStyle.glow
    var fullScreenLively = false
    var fullScreenShowInfo = true
    var fullScreenShowProgress = true
    var fullScreenShowClock = false
    var fullScreenShowTranslation = true
    /// A small cover beside the song name, on the looks that don't show the cover large.
    var fullScreenShowCover = false
    /// Time played and time left, in the bottom corner.
    var fullScreenShowTimes = false
    /// Dots that fill up while nobody is singing.
    var fullScreenShowBreaks = true
    var fullScreenReach = FullScreenReach.many
    var fullScreenWordEffect = FullScreenWordEffect.lightUp
    var fullScreenLineEffect = FullScreenLineEffect.still
    var fullScreenTextScale = 1.0
    /// Where the person has dragged the lyrics, cover, song, time and clock to. Untouched, each
    /// sits where its look puts it.
    var fullScreenLayout = StageLayout()
    /// How the full-screen lines line up; by default as each look has it.
    var fullScreenLyricsAlign = FullScreenAlign.look
    /// Bars that rise and fall on the full-screen lyrics: off, following the Mac's sound, or just moving.
    var soundBars = SoundBarsMode.off
    /// An equalizer and "8D" for the sound of everything the Mac plays. Off, and untouched, until switched on.
    var audioEffects = AudioEffectSettings()
    /// Sounds the person set up, named and saved, and which of them is in use.
    var soundProfiles = SoundProfiles()
    var fullScreenFont = FontDesignChoice.standard
    /// 0 to 1: black laid over the background.
    var fullScreenDim = 0.0
    /// Use the cover for colours and art. Spotify's covers come from Spotify's servers.
    var fullScreenUsesCover = true
    /// Open the full-screen view by itself when the Mac has been idle for a while with music playing.
    var fullScreenWhenIdle = false
    var fullScreenIdleMinutes = 5
    /// Whether the full screen that idle opened closes at the first pointer movement as well as at a
    /// key press, click or scroll.
    var fullScreenIdleExitOnMove = true
    var fullScreenKeepAwake = true
    /// Experimental: show the full-screen view over the lock screen while the Mac is locked with music playing.
    var fullScreenOnLockScreen = false
    /// The current and next line in the middle of the lock screen, between the clock and the password box.
    var lockScreenMiddle = false
    /// How far down the screen the middle of those lines sits, from the top (0...1).
    var lockScreenMiddleHeight = 0.46
    /// Where the middle of the lyrics sits across the lock screen, from the left edge.
    var lockScreenMiddleX = 0.5
    /// What the lines in the middle of the lock screen carry besides the lyrics.
    var lockScreenCover = true
    var lockScreenSong = true
    var lockScreenProgress = false
    var lockScreenTimes = false
    var lockScreenNext = true
    /// The line before the one being sung, above it.
    var lockScreenPrevious = false
    /// The colour of the lines on the lock screen.
    var lockScreenColor = RGBAColor(hex: 0xFFFFFF)
    /// Whether the line being sung lights up (or appears) word by word.
    var lockScreenWordMode = TopBarWordMode.highlight
    /// How wide the lyrics' space is, as a share of the screen's width.
    var lockScreenWidth = 0.55
    /// How tall the lyrics' space is, in points.
    var lockScreenBlockHeight = 360.0
    var lockScreenCoverPlace = LockCoverPlace.above
    var lockScreenCoverSize = 104.0
    var lockScreenAlign = TextAlignChoice.center
    /// The song and artist under the lyrics instead of over them.
    var lockScreenSongBelow = false
    var lockScreenTextSize = 32.0
    /// How dark the panel behind them is (0 = none).
    var lockScreenBacking = 0.0
    /// Where each part of the lock-screen block sits inside it, when the person has moved them.
    var lockScreenLayout = LockBlockLayout()
    /// Which display the full-screen view opens on. Empty: the one with the pointer.
    var fullScreenDisplayName = ""

    // The look of LyricBar's own windows (not the lyrics)
    var uiAppearance = UIAppearanceChoice.dark
    var accent = AccentPalette.mono

    // Top bar: one line of lyrics in the band at the top of the screen
    var showTopBar = false
    var topBarStyle = TopBarStyle.strip
    /// For the style in use. The other one keeps its own answer below, so that trying the island does not hide the strip.
    var topBarOnlyWhenMenuBarHidden = true
    private var otherStyleOnlyWhenMenuBarHidden = false
    var topBarHideOnHover = true
    var topBarFontSize = 15
    var topBarShowBackground = true
    var topBarShowNext = true
    var topBarAlternate = false
    var topBarBackgroundColor = RGBAColor(hex: 0x000000)
    var topBarTextColor = RGBAColor(hex: 0xFFFFFF)
    var topBarNextColor = RGBAColor(hex: 0xFFFFFF, alpha: 0.45)
    /// Put the top bar on the screen with the app in front, instead of the one chosen under
    /// Position. A full-screen app on a second display is where the menu bar is hidden.
    var topBarFollowsActiveDisplay = false
    var topBarOwnFont = false           // false: the font comes from Appearance
    var topBarFontFamily = "System"
    var topBarFontDesign = FontDesignChoice.standard
    var topBarFontWeight = FontWeightChoice.semibold
    var topBarWordMode = TopBarWordMode.highlight
    /// Keep the floating window out of the way while the top bar shows. Off by default:
    /// turning on a way of showing lyrics should show them.
    var hideFloatingBehindTopBar = false

    /// The strip and the island share a place, so turning one on turns the other off.
    func shows(_ style: TopBarStyle) -> Bool { showTopBar && topBarStyle == style }
    mutating func show(_ style: TopBarStyle, _ on: Bool) {
        if on, topBarStyle != style {
            topBarStyle = style
            swap(&topBarOnlyWhenMenuBarHidden, &otherStyleOnlyWhenMenuBarHidden)
        }
        if on || topBarStyle == style { showTopBar = on }
    }

    // Appearance (defaults are the "Noir" theme)
    var fontFamily = "System"
    var fontDesign = FontDesignChoice.standard
    var fontSize = 30.0
    var fontWeight = FontWeightChoice.semibold
    var textAlign = TextAlignChoice.center
    var activeColor = RGBAColor(hex: 0xFFFFFF)
    var inactiveColor = RGBAColor(hex: 0xFFFFFF, alpha: 0.38)
    var inactiveScale = 0.74
    var lineSpacing = 10.0
    var textShadow = true
    var showBackground = true
    var blurBackground = true
    var backgroundColor = RGBAColor(hex: 0x0B0B0D)
    var backgroundOpacity = 0.42
    var cornerRadius = 22.0
    var showBorder = true
    var borderColor = RGBAColor(hex: 0xFFFFFF, alpha: 0.16)
    var overlayWidth = 760.0
    var overlayHeight = 180.0
    var showAlbumArt = false
    /// The floating lyrics' album art on the left, or on the right.
    var albumArtSide = ArtSide.left
    var showTrackHeader = false

    // Position & behavior
    var anchor = ScreenAnchor.bottomCenter
    var margin = 60.0
    var customX = 0.0
    var customY = 0.0
    var displayName = ""            // empty = main display
    var lockPosition = false
    var clickThrough = false
    /// Clicking a line of the floating lyrics jumps the song to it. Off unless chosen, because
    /// the window then handles the mouse itself.
    var clickToSeek = false

    // Lyrics
    var globalOffset = 0.0          // seconds; positive = lyrics later
    /// Lines appear this long before their timestamp. Reading takes a moment, and the
    /// fade-in and Spotify's own reporting add a little more.
    var lyricLead = 0.3
    var trackOffsets: [String: Double] = [:]
    /// Songs whose time was set by hand after they had been heard: listening does not change those.
    var ownTimesFinal: Set<String> = []
    /// Per song, how much its lyrics are stretched to stop them drifting: player seconds per lyric
    /// second, set by lining up one line early and one late in the song.
    var trackScales: [String: Double] = [:]
    /// The keys of songs, found by listening or set by hand (`SoundEffects.songKeyID`).
    var songKeys: [String: SongKey] = [:]
    var linesBefore = 1
    var linesAfter = 1
    var showRomanization = false
    /// Translate lyrics on this Mac with Apple's Translation (macOS 15 and later).
    var translateLyrics = false
    /// A language code from `LyricTranslation.targets`; empty follows the interface language.
    var translationTarget = ""
    var translationInOverlay = true
    var showNoteForGaps = true
    /// Also look on NetEase Cloud Music when LRCLIB has nothing. On for a new install, because it
    /// finds songs LRCLIB lacks; it sends the song's name and artist to a second service, and the
    /// welcome window and Settings say so.
    var useNetEase = true
    /// Also use Kugou's lyrics: it times every word, and it has songs LRCLIB lacks. On for a new
    /// install, with the same note as NetEase: it sends the song's name to another service.
    var useKugou = true
    /// Also ask Better Lyrics for Apple Music's word-by-word lyrics. On for a new install, like
    /// Kugou: it sends the song's name, artist, album and length to api.betterlyrics.org.
    var useBetterLyrics = true
    /// Ask Apple's public search what a song is called abroad when its lyrics are not found under the name it plays as.
    var useAppleNames = true
    /// Ask VocaDB, a community database of Vocaloid songs, when nothing else has the lyrics.
    var useVocaDB = true
    /// The floating window lights up the words of the current line as they are sung.
    var overlayWordByWord = true
    /// Which set of defaults this copy has been given. Raised when a default is changed that people should also get
    /// when they already have the app.
    var defaultsGiven = 2
    /// Also use AMLL TTML DB, a public-domain library of word-by-word lyrics timed by hand. On for
    /// everyone, old settings included: the whole index is downloaded and searched on the Mac, so
    /// only the one lyric file that is wanted names a song, and it is asked of GitHub.
    var useAMLL = true
    /// A folder of the person's own lyrics files, used before anything online. Empty for none.
    var lyricsFolder = ""
    /// Also write the timed lyrics LyricBar finds into that folder as "Artist - Title.lrc".
    var saveLyricsToFolder = false

    // Apple Music equalizer: "off", the id of one of LyricBar's sounds, or "custom".
    var musicEQMode = "off"
    var musicEQBands = [Double](repeating: 0, count: MusicEQ.bandCount)

    // Hotkeys
    /// The master switch: off, nothing is shown and nothing is read or looked up.
    var appEnabled = true
    var hotKeysEnabled = true
    /// Register the hotkeys only while Spotify or LyricBar is the app in front.
    var hotKeysOnlyWithSpotify = false
    var hotKeys: [String: HotKeyBinding] = [:]

    func hotKey(for action: HotKeyAction) -> HotKeyBinding {
        hotKeys[action.rawValue] ?? action.defaultBinding
    }
}

private extension KeyedDecodingContainer {
    /// Missing or malformed keys fall back to the default, so settings saved by
    /// an older version keep loading after an update adds new options.
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

extension Preferences {
    /// The accent an older version saved, if it was a color someone picked. Gold was the default then, so it says
    /// nothing about what they like and gives way to the new default.
    private static func accentBefore0754(_ decoder: Decoder) -> RGBAColor? {
        enum Old: String, CodingKey { case uiAccent }
        guard let saved = try? decoder.container(keyedBy: Old.self).decodeIfPresent(RGBAColor.self, forKey: .uiAccent),
              !AccentPalette.matches(saved, AccentPalette.gold) else { return nil }
        return saved
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showOverlay = c.value(.showOverlay, showOverlay)
        musicApp = c.value(.musicApp, musicApp)
        followPlayingApp = c.value(.followPlayingApp, followPlayingApp)
        youTubeEnabled = c.value(.youTubeEnabled, youTubeEnabled)
        youTubeCaptions = c.value(.youTubeCaptions, youTubeCaptions)
        youTubeAlign = c.value(.youTubeAlign, youTubeAlign)
        youTubeAutoLyrics = c.value(.youTubeAutoLyrics, youTubeAutoLyrics)
        listenToAlign = c.value(.listenToAlign, listenToAlign)
        getSpeechModel = c.value(.getSpeechModel, getSpeechModel)
        hearWhenMissing = c.value(.hearWhenMissing, hearWhenMissing)
        youTubeSongsOnly = c.value(.youTubeSongsOnly, youTubeSongsOnly)
        youTubeReadComments = c.value(.youTubeReadComments, youTubeReadComments)
        browserSpeedOn = c.value(.browserSpeedOn, browserSpeedOn)
        let speed = c.value(.browserSpeed, browserSpeed)
        browserSpeed = speed.isFinite ? min(max(speed, 0.5), 2) : 0.85
        browserSpeedPitch = c.value(.browserSpeedPitch, browserSpeedPitch)
        showMenuBarIcon = c.value(.showMenuBarIcon, showMenuBarIcon)
        webPlayersEnabled = c.value(.webPlayersEnabled, webPlayersEnabled)
        webPlayerSites = c.value(.webPlayerSites, webPlayerSites)
        topBarFollowsActiveDisplay = c.value(.topBarFollowsActiveDisplay, topBarFollowsActiveDisplay)
        // Settings saved before these were on by default keep what they had: off.
        useNetEase = c.value(.useNetEase, false)
        useKugou = c.value(.useKugou, false)
        useBetterLyrics = c.value(.useBetterLyrics, false)
        // New in 0.7.57. Someone who switched the other sources off wanted less asked about their songs, so it starts off for them.
        useAppleNames = c.value(.useAppleNames, useKugou || useBetterLyrics)
        // New in 0.7.61, off for the same people.
        useVocaDB = c.value(.useVocaDB, useKugou || useBetterLyrics)
        overlayWordByWord = c.value(.overlayWordByWord, overlayWordByWord)
        useAMLL = c.value(.useAMLL, useAMLL)
        lyricsFolder = c.value(.lyricsFolder, lyricsFolder)
        saveLyricsToFolder = c.value(.saveLyricsToFolder, saveLyricsToFolder)
        hideWhenPaused = c.value(.hideWhenPaused, hideWhenPaused)
        hideWhenNoLyrics = c.value(.hideWhenNoLyrics, hideWhenNoLyrics)
        showOverFullscreen = c.value(.showOverFullscreen, showOverFullscreen)
        checkForUpdates = c.value(.checkForUpdates, checkForUpdates)
        autoInstallUpdates = c.value(.autoInstallUpdates, autoInstallUpdates)
        showTopBar = c.value(.showTopBar, showTopBar)
        topBarStyle = c.value(.topBarStyle, topBarStyle)
        topBarOnlyWhenMenuBarHidden = c.value(.topBarOnlyWhenMenuBarHidden, topBarOnlyWhenMenuBarHidden)
        otherStyleOnlyWhenMenuBarHidden = c.value(.otherStyleOnlyWhenMenuBarHidden, false)
        // 0.7.70 and 0.7.71 lost "Always" when someone tried the island and went back, and then no lyrics were on screen at all.
        if c.contains(.topBarStyle), !c.contains(.otherStyleOnlyWhenMenuBarHidden), topBarStyle == .strip, showTopBar, !showOverlay {
            topBarOnlyWhenMenuBarHidden = false
        }
        topBarHideOnHover = c.value(.topBarHideOnHover, topBarHideOnHover)
        topBarFontSize = c.value(.topBarFontSize, topBarFontSize)
        topBarShowBackground = c.value(.topBarShowBackground, topBarShowBackground)
        topBarShowNext = c.value(.topBarShowNext, topBarShowNext)
        topBarAlternate = c.value(.topBarAlternate, topBarAlternate)
        hideFloatingBehindTopBar = c.value(.hideFloatingBehindTopBar, hideFloatingBehindTopBar)
        topBarOwnFont = c.value(.topBarOwnFont, topBarOwnFont)
        topBarFontFamily = c.value(.topBarFontFamily, topBarFontFamily)
        topBarFontDesign = c.value(.topBarFontDesign, topBarFontDesign)
        topBarFontWeight = c.value(.topBarFontWeight, topBarFontWeight)
        topBarWordMode = c.value(.topBarWordMode, topBarWordMode)
        topBarBackgroundColor = c.value(.topBarBackgroundColor, topBarBackgroundColor)
        topBarTextColor = c.value(.topBarTextColor, topBarTextColor)
        topBarNextColor = c.value(.topBarNextColor, topBarNextColor)
        if c.value(.dockDefaultApplied, false) {
            showInDock = c.value(.showInDock, showInDock)
        } else {
            showInDock = true
        }
        dockDefaultApplied = true
        language = c.value(.language, language)
        menuBarLyric = c.value(.menuBarLyric, menuBarLyric)
        menuBarPanel = c.value(.menuBarPanel, menuBarPanel)
        hideInApps = c.value(.hideInApps, hideInApps)
        fullScreenWhenIdle = c.value(.fullScreenWhenIdle, fullScreenWhenIdle)
        fullScreenIdleMinutes = min(max(c.value(.fullScreenIdleMinutes, fullScreenIdleMinutes), 1), 120)
        fullScreenIdleExitOnMove = c.value(.fullScreenIdleExitOnMove, fullScreenIdleExitOnMove)
        musicEQMode = c.value(.musicEQMode, musicEQMode)
        musicEQBands = MusicEQ.clamped(c.value(.musicEQBands, musicEQBands))
        fullScreenStyle = c.value(.fullScreenStyle, fullScreenStyle)
        fullScreenLively = c.value(.fullScreenLively, fullScreenLively)
        fullScreenShowInfo = c.value(.fullScreenShowInfo, fullScreenShowInfo)
        fullScreenShowProgress = c.value(.fullScreenShowProgress, fullScreenShowProgress)
        fullScreenShowClock = c.value(.fullScreenShowClock, fullScreenShowClock)
        fullScreenShowTranslation = c.value(.fullScreenShowTranslation, fullScreenShowTranslation)
        fullScreenShowCover = c.value(.fullScreenShowCover, fullScreenShowCover)
        fullScreenShowTimes = c.value(.fullScreenShowTimes, fullScreenShowTimes)
        fullScreenShowBreaks = c.value(.fullScreenShowBreaks, fullScreenShowBreaks)
        fullScreenReach = c.value(.fullScreenReach, fullScreenReach)
        fullScreenWordEffect = c.value(.fullScreenWordEffect, fullScreenWordEffect)
        fullScreenLineEffect = c.value(.fullScreenLineEffect, fullScreenLineEffect)
        fullScreenTextScale = min(max(c.value(.fullScreenTextScale, fullScreenTextScale), 0.5), 2)
        fullScreenLayout = c.value(.fullScreenLayout, fullScreenLayout).clamped()
        fullScreenLyricsAlign = c.value(.fullScreenLyricsAlign, fullScreenLyricsAlign)
        soundBars = c.value(.soundBars, soundBars)
        audioEffects = c.value(.audioEffects, audioEffects).clamped()
        soundProfiles = c.value(.soundProfiles, soundProfiles)
        fullScreenFont = c.value(.fullScreenFont, fullScreenFont)
        fullScreenDim = min(max(c.value(.fullScreenDim, fullScreenDim), 0), 0.85)
        fullScreenUsesCover = c.value(.fullScreenUsesCover, fullScreenUsesCover)
        fullScreenKeepAwake = c.value(.fullScreenKeepAwake, fullScreenKeepAwake)
        fullScreenOnLockScreen = c.value(.fullScreenOnLockScreen, fullScreenOnLockScreen)
        lockScreenMiddle = c.value(.lockScreenMiddle, lockScreenMiddle)
        lockScreenMiddleHeight = c.value(.lockScreenMiddleHeight, lockScreenMiddleHeight)
        lockScreenMiddleX = c.value(.lockScreenMiddleX, lockScreenMiddleX)
        lockScreenCover = c.value(.lockScreenCover, lockScreenCover)
        lockScreenSong = c.value(.lockScreenSong, lockScreenSong)
        lockScreenProgress = c.value(.lockScreenProgress, lockScreenProgress)
        lockScreenTimes = c.value(.lockScreenTimes, lockScreenTimes)
        lockScreenNext = c.value(.lockScreenNext, lockScreenNext)
        lockScreenPrevious = c.value(.lockScreenPrevious, lockScreenPrevious)
        lockScreenColor = c.value(.lockScreenColor, lockScreenColor)
        lockScreenWordMode = c.value(.lockScreenWordMode, lockScreenWordMode)
        defaultsGiven = c.value(.defaultsGiven, 1)
        if defaultsGiven < 2 {
            // Until 0.7.57 lines were lit whole unless this was found in Settings. After this the choice stands.
            if topBarWordMode == .off { topBarWordMode = .highlight }
            if lockScreenWordMode == .off { lockScreenWordMode = .highlight }
            defaultsGiven = 2
        }
        lockScreenWidth = c.value(.lockScreenWidth, lockScreenWidth)
        lockScreenBlockHeight = c.value(.lockScreenBlockHeight, lockScreenBlockHeight)
        lockScreenCoverPlace = c.value(.lockScreenCoverPlace, lockScreenCoverPlace)
        lockScreenCoverSize = c.value(.lockScreenCoverSize, lockScreenCoverSize)
        lockScreenAlign = c.value(.lockScreenAlign, lockScreenAlign)
        lockScreenSongBelow = c.value(.lockScreenSongBelow, lockScreenSongBelow)
        lockScreenTextSize = c.value(.lockScreenTextSize, lockScreenTextSize)
        lockScreenBacking = c.value(.lockScreenBacking, lockScreenBacking)
        lockScreenLayout = c.value(.lockScreenLayout, lockScreenLayout).clamped()
        fullScreenDisplayName = c.value(.fullScreenDisplayName, fullScreenDisplayName)
        uiAppearance = c.value(.uiAppearance, uiAppearance)
        accent = c.value(.accent, Self.accentBefore0754(decoder) ?? accent)
        fontFamily = c.value(.fontFamily, fontFamily)
        fontDesign = c.value(.fontDesign, fontDesign)
        showBorder = c.value(.showBorder, showBorder)
        borderColor = c.value(.borderColor, borderColor)
        fontSize = c.value(.fontSize, fontSize)
        fontWeight = c.value(.fontWeight, fontWeight)
        textAlign = c.value(.textAlign, textAlign)
        activeColor = c.value(.activeColor, activeColor)
        inactiveColor = c.value(.inactiveColor, inactiveColor)
        inactiveScale = c.value(.inactiveScale, inactiveScale)
        lineSpacing = c.value(.lineSpacing, lineSpacing)
        textShadow = c.value(.textShadow, textShadow)
        showBackground = c.value(.showBackground, showBackground)
        blurBackground = c.value(.blurBackground, blurBackground)
        backgroundColor = c.value(.backgroundColor, backgroundColor)
        backgroundOpacity = c.value(.backgroundOpacity, backgroundOpacity)
        cornerRadius = c.value(.cornerRadius, cornerRadius)
        overlayWidth = c.value(.overlayWidth, overlayWidth)
        overlayHeight = c.value(.overlayHeight, overlayHeight)
        showAlbumArt = c.value(.showAlbumArt, showAlbumArt)
        albumArtSide = c.value(.albumArtSide, albumArtSide)
        showTrackHeader = c.value(.showTrackHeader, showTrackHeader)
        anchor = c.value(.anchor, anchor)
        margin = c.value(.margin, margin)
        customX = c.value(.customX, customX)
        customY = c.value(.customY, customY)
        displayName = c.value(.displayName, displayName)
        lockPosition = c.value(.lockPosition, lockPosition)
        clickThrough = c.value(.clickThrough, clickThrough)
        clickToSeek = c.value(.clickToSeek, clickToSeek)
        globalOffset = c.value(.globalOffset, globalOffset)
        lyricLead = c.value(.lyricLead, lyricLead)
        trackOffsets = c.value(.trackOffsets, trackOffsets)
        ownTimesFinal = c.value(.ownTimesFinal, ownTimesFinal)
        trackScales = c.value(.trackScales, trackScales)
        songKeys = c.value(.songKeys, songKeys).filter(\.value.isTrusted)
        linesBefore = c.value(.linesBefore, linesBefore)
        linesAfter = c.value(.linesAfter, linesAfter)
        showRomanization = c.value(.showRomanization, showRomanization)
        translateLyrics = c.value(.translateLyrics, translateLyrics)
        translationTarget = c.value(.translationTarget, translationTarget)
        translationInOverlay = c.value(.translationInOverlay, translationInOverlay)
        showNoteForGaps = c.value(.showNoteForGaps, showNoteForGaps)
        appEnabled = c.value(.appEnabled, appEnabled)
        hotKeysEnabled = c.value(.hotKeysEnabled, hotKeysEnabled)
        hotKeysOnlyWithSpotify = c.value(.hotKeysOnlyWithSpotify, hotKeysOnlyWithSpotify)
        hotKeys = c.value(.hotKeys, hotKeys)
        // A saved ⌃⌘ copy of an old default would keep the old shortcut for good.
        hotKeys = hotKeys.filter { key, binding in
            guard let action = HotKeyAction(rawValue: key) else { return true }
            return !(binding.modifiers == HotKeyBinding.legacyControlCommand
                && binding.keyCode == action.defaultBinding.keyCode)
        }
    }
}

// MARK: - Store

final class PreferencesStore: ObservableObject {
    static let shared = PreferencesStore()

    @Published var prefs: Preferences {
        didSet {
            save()
            if prefs.language != oldValue.language { Translator.shared.setLanguage(prefs.language) }
        }
    }
    let isFirstRun: Bool

    private static let defaultsKey = "LyricBar.preferences.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let stored = try? JSONDecoder().decode(Preferences.self, from: data) {
            prefs = stored
            isFirstRun = false
        } else {
            prefs = Preferences()
            isFirstRun = true
        }
        Translator.source = { Embedded.strings }
        Translator.shared.setLanguage(prefs.language)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(prefs) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func resetAppearance() {
        LyricTheme.noir.apply(to: &prefs)
        prefs.textAlign = .center
        prefs.overlayWidth = 760
        prefs.overlayHeight = 180
        prefs.albumArtSide = .left
    }

    func colorBinding(_ keyPath: WritableKeyPath<Preferences, RGBAColor>) -> Binding<Color> {
        Binding(
            get: { self.prefs[keyPath: keyPath].color },
            set: { self.prefs[keyPath: keyPath] = RGBAColor($0) }
        )
    }
}
