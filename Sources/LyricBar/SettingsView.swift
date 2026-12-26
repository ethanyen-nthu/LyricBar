// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    @ObservedObject var router: SettingsRouter
    var actions: SettingsActions

    init(
        store: PreferencesStore,
        controller: LyricsController,
        router: SettingsRouter = .shared,
        actions: SettingsActions = SettingsActions()
    ) {
        self.store = store
        self.controller = controller
        self.router = router
        self.actions = actions
    }

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(router: router, controller: controller, store: store)
            ZStack {
                if router.isSearching {
                    SettingsSearchResults(router: router)
                        .transition(.lbPage)
                } else {
                    page
                        .id(router.tab)
                        .transition(.lbPage)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The sidebar is the clearer pane; the page is calmer, so text stays easy to read.
            .background(UI.window)
            .animation(.lbOut(0.34), value: router.tab)
            .animation(.lbOut(0.25), value: router.isSearching)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appTheme(store.prefs)
        .ignoresSafeArea()
        // Everything reads its text through tr(), so a new language needs a fresh view tree.
        .id("\(store.prefs.language.rawValue) \(AccentPalette.matches(store.prefs.accent, AccentPalette.mono))")
    }

    @ViewBuilder
    private var page: some View {
        switch router.tab {
        case .general: GeneralPage(store: store, controller: controller)
        case .currentSong: CurrentSongPage(store: store, controller: controller, findAnother: actions.openSearch)
        case .music: MusicPage(store: store, controller: controller, browser: controller.browser)
        case .sound: SoundPage(store: store, browser: controller.browser)
        case .floating: FloatingPage(store: store, editLayout: actions.editLayout)
        case .topBar: TopBarPage(store: store, controller: controller)
        case .lockScreen: LockScreenPage(store: store, placeLockLyrics: actions.placeLockLyrics)
        case .fullScreen: FullScreenPage(store: store, openFullScreen: actions.openFullScreen, arrange: actions.arrangeFullScreen)
        case .lyrics: LyricsPage(store: store, controller: controller, openSearch: actions.openSearch, importFile: actions.importLyrics, syncLyrics: actions.syncLyrics)
        case .hotkeys: HotKeysPage(store: store)
        case .app: AppPage(store: store, exportSettings: actions.exportSettings, importSettings: actions.importSettings)
        case .about: AboutPage(copyDiagnostics: actions.copyDiagnostics, showWelcome: actions.showWelcome, reportProblem: actions.reportProblem)
        }
    }
}

/// Says whether "Follow the music" is hearing anything, and what to do when it is not.
private struct SoundBarsStatusRow: View {
    @ObservedObject private var bars = SoundBars.shared

    private var text: String {
        switch bars.status {
        case .idle: return tr("It listens while full screen is open. macOS asks for System Audio Recording the first time.")
        case .listening: return tr("Listening to the sound your Mac is playing.")
        case .heardNothing: return tr("Nothing is coming through. Allow LyricBar under System Settings, Privacy & Security, Screen & System Audio Recording.")
        case .unavailable(let why): return String(format: tr("Can't listen: %@. The bars just animate instead."), why)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(bars.status == .heardNothing ? UI.warn : UI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if bars.status == .heardNothing {
                Button(tr("Open Settings")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UI.row)
        .overlay(alignment: .bottom) { UI.line.frame(height: 1) }
    }
}

/// The small tabs at the top of a long page: one part of the page at a time.
private struct PartTabs<T: Hashable & RawRepresentable>: View where T.RawValue == String {
    @Binding var selection: T
    let options: [(value: T, title: String)]

    var body: some View {
        HStack(spacing: 0) {
            SegmentedPicker(selection: $selection, options: options)
            Spacer(minLength: 0)
        }
        // The search is going to something on another tab: turn to it.
        .onReceive(SettingsRouter.shared.$target) { target in
            if let raw = target?.item.part, let part = T(rawValue: raw), part != selection { selection = part }
        }
    }
}

// MARK: - General

private struct GeneralPage: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController

    // What each way of showing lyrics is doing right now, in words.

    private var floatingStatus: (ModeState, String) {
        let p = store.prefs
        guard p.showOverlay else { return (.off, tr("Off")) }
        if p.showTopBar && p.hideFloatingBehindTopBar && controller.topBarActive {
            return (.waiting, tr("Hidden while the top bar is showing"))
        }
        if controller.shouldShowOverlay(prefs: p) { return (.showing, tr("Showing now")) }
        guard let snapshot = controller.snapshot else { return (.waiting, String(format: tr("Waiting for a song in %@"), controller.playerName)) }
        if p.hideWhenPaused && !snapshot.isPlaying { return (.waiting, tr("Hidden while paused")) }
        return (.waiting, tr("Hidden: no lyrics for this song"))
    }

    private var topBarStatus: (ModeState, String) {
        let p = store.prefs
        guard p.showTopBar else { return (.off, tr("Off")) }
        if controller.topBarActive { return (.showing, tr("Showing now")) }
        if !controller.hasSomethingToShow(prefs: p) { return (.waiting, tr("Waiting for lyrics")) }
        if p.topBarOnlyWhenMenuBarHidden {
            return (.waiting, tr("Appears when the menu bar is hidden, such as in a full-screen app"))
        }
        return (.waiting, tr("Waiting"))
    }

    var body: some View {
        let floating = floatingStatus
        let topBar = topBarStatus

        SettingsPage(tr("General"), tr("What is on, and when lyrics hide. Each place lyrics show has its own page on the left.")) {
            if controller.accessMissing && controller.playerRunning {
                AccessBanner(controller: controller)
            }

            SettingsSection(
                tr("Master switch"),
                footnote: tr("The menu bar icon turns it back on.")
            ) {
                ToggleRow(
                    title: tr("LyricBar On"),
                    detail: tr("Turn off to stop everything: nothing is shown, the music app and browser aren't asked what's playing, and no lyrics are looked up. Your settings are kept."),
                    isOn: $store.prefs.appEnabled
                )
            }

            SettingsSection(tr("Where do you want lyrics?"), footnote: tr("Turn on as many as you like. The look and layout of each is on its own page."), card: false) {
                VStack(spacing: 10) {
                    ModeCard(
                        kind: .floating,
                        title: tr("Floating window"),
                        detail: tr("A window that stays above your other apps. Drag it anywhere."),
                        state: floating.0, status: floating.1,
                        isOn: $store.prefs.showOverlay
                    )
                    ModeCard(
                        kind: .topBar,
                        title: tr("Top bar"),
                        detail: tr("Lyrics across the top of the screen, on either side of the camera notch."),
                        state: topBar.0, status: topBar.1,
                        isOn: $store.prefs.showTopBar
                    )
                }
            }

            if store.prefs.showOverlay && store.prefs.showTopBar {
                SettingsSection(tr("When both are on"), footnote: tr("Both show lyrics. Turn this on if you only want the top bar while it is showing.")) {
                    ToggleRow(
                        title: tr("Hide the floating window while the top bar shows"),
                        isOn: $store.prefs.hideFloatingBehindTopBar
                    )
                }
            }

            CollapsibleSection(tr("Visibility")) {
                ToggleRow(title: tr("Hide when paused"), isOn: $store.prefs.hideWhenPaused)
                ToggleRow(title: tr("Hide when a song has no lyrics"), isOn: $store.prefs.hideWhenNoLyrics)
            }

            HideInAppsSettings(store: store)

            CollapsibleSection(tr("Menu bar")) {
                ToggleRow(
                    title: tr("Open a player panel when clicking the menu bar icon"),
                    detail: tr("Song controls, the lyrics and their timing in one drop-down. Right-click the icon for the full menu. Off: a click opens the menu."),
                    isOn: $store.prefs.menuBarPanel
                )
                ToggleRow(
                    title: tr("Show the current line in the menu bar"),
                    detail: tr("Next to the LyricBar icon. On a Mac with a notch, a wider icon can end up hidden behind it."),
                    isOn: $store.prefs.menuBarLyric
                )
            }

            CollapsibleSection(tr("Try it")) {
                ToggleRow(
                    title: tr("Show demo lyrics"),
                    detail: tr("Test the look and position without playing a song. Drag the window to place it. Turns off when you close Settings."),
                    isOn: Binding(get: { controller.demoMode }, set: { controller.setDemo($0) })
                )
            }
        }
    }
}

// MARK: - Music

/// Which app LyricBar follows: Spotify, Apple Music, or music playing in a browser.
private struct MusicPage: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    @ObservedObject var browser: BrowserVideoMonitor

    var body: some View {
        SettingsPage(tr("Music"), tr("Which music LyricBar follows.")) {
            if controller.accessMissing && controller.playerRunning {
                AccessBanner(controller: controller)
            }

            SettingsSection(
                tr("Where you listen"),
                footnote: tr("Pick Spotify or Apple Music. Turn on Browser to follow YouTube, YouTube Music and music websites too; whatever is playing is shown. macOS asks for your OK once per app."),
                card: false
            ) {
                MusicAppPicker(selection: $store.prefs.musicApp, browserOn: $store.prefs.youTubeEnabled, controller: controller)
            }

            if store.prefs.youTubeEnabled {
                SettingsSection(tr("Your browser")) {
                    BrowserStatusRow(browser: browser)
                    BrowserSetupRow(browser: browser)
                }
            }

            SettingsSection(tr("Switching")) {
                ToggleRow(
                    title: tr("Follow whichever app is playing"),
                    detail: tr("If the other music app starts playing while this one isn't, LyricBar switches to it."),
                    isOn: $store.prefs.followPlayingApp
                )
            }

            SettingsSection(
                tr("Music in the browser"),
                footnote: tr("Each browser needs one setting turned on, once. The steps show above when you play something in it. macOS also asks once whether LyricBar may control the browser. LyricBar reads only what is playing from the page (the title, the artist, the cover and the playing time), and only on YouTube and the music sites listed here; the song's name is sent for the lyrics lookup, as usual.")
            ) {
                ToggleRow(
                    title: tr("Follow music in the browser"),
                    detail: tr("When Spotify and Apple Music aren't playing, follow what plays in a tab of Chrome, Brave, Edge, Vivaldi, Arc or Safari: YouTube and YouTube Music, and the music sites below. Still in beta: it can miss a song or get a title wrong."),
                    isOn: $store.prefs.youTubeEnabled
                )
                if store.prefs.youTubeEnabled {
                    ToggleRow(
                        title: tr("Other music sites"),
                        detail: tr("Amazon Music, TIDAL, Deezer, SoundCloud, KKBOX, LINE MUSIC, NetEase, QQ Music, Pandora, Bandcamp, Qobuz, and Apple Music and Spotify on the web. These sites tell the browser what is playing, and LyricBar reads that. The site has to be open in a tab."),
                        isOn: $store.prefs.webPlayersEnabled
                    )
                    if store.prefs.webPlayersEnabled {
                        Row(
                            tr("More sites"),
                            detail: tr("Another music site's address, such as music.example.com. Separate several with commas.")
                        ) {
                            SiteListField(text: $store.prefs.webPlayerSites)
                        }
                    }
                    ToggleRow(
                        title: tr("Use the video's own captions"),
                        detail: tr("When a person wrote captions for the video, they become the timed lyrics, so live and fan versions match. YouTube's automatic captions are never used as the lyrics."),
                        isOn: $store.prefs.youTubeCaptions
                    )
                    ToggleRow(
                        title: tr("Line the lyrics up with the video"),
                        detail: tr("Some videos start with an intro, so the lyrics come too early. LyricBar compares the video's automatic captions with the lyrics and moves them to match. The captions are used only for timing, and a time you set yourself is left alone."),
                        isOn: $store.prefs.youTubeAlign
                    )
                    ToggleRow(
                        title: tr("Skip videos that aren't music"),
                        detail: tr("A YouTube video that lists no music under its description, has no music hashtags and is not in the Music category (a podcast, a lecture) is not looked up for lyrics. Turn this off to look up every video."),
                        isOn: $store.prefs.youTubeSongsOnly
                    )
                    ToggleRow(
                        title: tr("Read the comments for a song list"),
                        detail: tr("When a long video lists its songs only in a pinned comment, LyricBar scrolls the page down to the comments and back, once for that video, so YouTube loads them. Turn this off if you would rather the page never moves."),
                        isOn: $store.prefs.youTubeReadComments
                    )
                }
            }

            SoundSettings(store: store)
        }
    }
}

// MARK: - App

/// How LyricBar's own windows look, and how the app starts. The lyrics are styled under
/// each lyrics page.
private struct AppPage: View {
    @ObservedObject var store: PreferencesStore
    var exportSettings: () -> Void
    var importSettings: () -> Void

    var body: some View {
        SettingsPage(tr("App"), tr("Theme, language and startup.")) {
            SettingsSection(tr("Interface"), footnote: tr("Applies to Settings and the other LyricBar windows. The lyrics keep their own colors, set on each lyrics page.")) {
                Row(tr("Appearance"), detail: tr("Light, dark, or the same as macOS.")) {
                    SegmentedPicker(
                        selection: $store.prefs.uiAppearance,
                        options: UIAppearanceChoice.allCases.map { (value: $0, title: $0.title) }
                    )
                }
                Row(tr("Accent color"), detail: tr("Switches, sliders and highlights.")) {
                    AccentPicker(accent: $store.prefs.accent)
                }
            }

            SettingsSection(tr("Startup")) {
                LaunchAtLoginRow()
                ToggleRow(
                    title: tr("Show the menu bar icon"),
                    detail: tr("If the icon is missing from the top of the screen, switch this on. macOS keeps an icon hidden once it has been dragged out of the menu bar, and hides icons when the bar is full. Copy Diagnostics says where macOS put it."),
                    isOn: $store.prefs.showMenuBarIcon
                )
                ToggleRow(
                    title: tr("Show LyricBar in the Dock"),
                    detail: tr("Makes it easy to find. Click its Dock icon to open Settings. It steps aside in full-screen apps so lyrics can show."),
                    isOn: $store.prefs.showInDock
                )
                ToggleRow(
                    title: tr("Check for updates automatically"),
                    detail: tr("Looks at this project's GitHub releases every few hours. Nothing else is sent."),
                    isOn: $store.prefs.checkForUpdates
                )
                ToggleRow(
                    title: tr("Install updates automatically"),
                    detail: tr("When a new version is out, LyricBar downloads it, checks it against its published checksum and its signature, installs it and restarts, as soon as nothing is playing (or after half an hour, if something always is). It needs LyricBar to be somewhere you can write to, like Applications."),
                    isOn: Binding(
                        get: { store.prefs.autoInstallUpdates && store.prefs.checkForUpdates },
                        set: { on in
                            store.prefs.autoInstallUpdates = on
                            if on { store.prefs.checkForUpdates = true }
                        }
                    )
                )
            }

            CollapsibleSection(
                tr("Settings file"),
                footnote: tr("Keeps your look, hotkeys and per-song timings in a file you can back up or move to another Mac.")
            ) {
                Row(tr("Export settings")) {
                    Button(tr("Export…"), action: exportSettings)
                        .buttonStyle(PillButtonStyle())
                }
                Row(tr("Import settings"), detail: tr("Replaces your current settings.")) {
                    Button(tr("Import…"), action: importSettings)
                        .buttonStyle(PillButtonStyle())
                }
            }

            SettingsSection(tr("Language")) {
                Row(tr("Language"), detail: "語言 · 语言") {
                    MenuPicker(
                        selection: $store.prefs.language,
                        options: UILanguage.allCases.map { (value: $0, title: $0.nativeName ?? tr("Same as the system")) },
                        width: 200
                    )
                }
            }
        }
    }
}

/// A line to type site addresses in.
private struct SiteListField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
        TextField("music.example.com", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(UI.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: 210)
            .background(shape.fill(UI.surface))
            .overlay(shape.strokeBorder(focused ? UI.accent.opacity(0.75) : UI.ink.opacity(0.09), lineWidth: focused ? 1.5 : 1))
            .focused($focused)
            .animation(.lbOut(0.15), value: focused)
    }
}

/// What the YouTube option sees right now, and what to do when it can't see anything.
private struct BrowserStatusRow: View {
    @ObservedObject var browser: BrowserVideoMonitor

    private var copy: (label: String, detail: String, dot: Color) {
        switch browser.status {
        case .off:
            return (tr("Looking…"), tr("Play a song in your browser and LyricBar will pick it up."), UI.textTertiary)
        case .musicPlaying:
            return (tr("Waiting"), tr("A music app is playing, so LyricBar follows that. The browser is read when it isn't."), UI.textTertiary)
        case .noBrowser:
            return (tr("No browser open"), tr("Open Chrome, Brave, Edge, Vivaldi, Arc or Safari and play a song."), UI.accent)
        case .noVideoTab(let names):
            return (tr("No song found in the browser"),
                    String(format: tr("Looked in %@. Play a YouTube video or a song on one of the music sites."), names.joined(separator: ", ")),
                    UI.accent)
        case .watching(let browserName, let title):
            return (tr("Following"), String(format: tr("“%@” in %@"), title, browserName), UI.ok)
        case .notASong(let browserName, let title):
            return (tr("Not a song"),
                    String(format: tr("“%@” in %@ lists no music, so lyrics aren't looked up for it."), title, browserName),
                    UI.textTertiary)
        case .needsAutomation(let browserName):
            return (tr("Needs your OK"),
                    String(format: tr("Allow LyricBar to control %@: System Settings, Privacy & Security, Automation."), browserName),
                    UI.warn)
        case .needsJavaScript(let browserName):
            return (String(format: tr("Needs a setting in %@"), browserName),
                    tr("Turn on one setting in the browser. The steps are just below."),
                    UI.warn)
        case .failed(let browserName, let message):
            return (String(format: tr("Can't read %@"), browserName), message, UI.warn)
        }
    }

    var body: some View {
        let c = copy
        Row(tr("Status"), detail: c.detail) {
            HStack(spacing: 6) {
                Circle().fill(c.dot).frame(width: 7, height: 7)
                Text(c.label)
                    .font(.system(size: 12))
                    .foregroundStyle(UI.textSecondary)
            }
        }
    }
}

/// What to do when the browser can't be read yet: the macOS OK, or the one switch inside the
/// browser. The status above turns green by itself once it works.
private struct BrowserSetupRow: View {
    @ObservedObject var browser: BrowserVideoMonitor
    @State private var asking = false

    var body: some View {
        switch browser.status {
        case .needsAutomation(let name):
            if let target = VideoBrowser.named(name) {
                Row(String(format: tr("LyricBar needs your OK to read %@"), name),
                    detail: tr("macOS will ask once. Click OK on the prompt that appears.")) {
                    Button(tr("Allow Access")) { allow(target) }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                        .disabled(asking)
                }
            }
        case .needsJavaScript(let name):
            if let target = VideoBrowser.named(name) {
                Row(String(format: tr("Set up %@"), name), detail: steps(for: target).joined(separator: "\n")) {
                    HStack(spacing: 8) {
                        Button(tr("Check again")) { browser.refreshNow() }
                            .buttonStyle(PillButtonStyle())
                        Button(String(format: tr("Open %@"), name)) { target.open() }
                            .buttonStyle(PillButtonStyle(kind: .primary))
                    }
                    .fixedSize()
                }
            }
        default:
            EmptyView()
        }
    }

    private func steps(for target: VideoBrowser) -> [String] {
        let last = tr("The status above turns green by itself once it works.")
        if target.isSafari {
            return [
                tr("In Safari's menu bar choose Safari, Settings, Advanced and tick “Show features for web developers”."),
                tr("Then open Settings, Developer and tick “Allow JavaScript from Apple Events”."),
                last,
            ]
        }
        return [
            String(format: tr("In %@'s menu bar choose %@, then “Allow JavaScript from Apple Events”."), target.displayName, target.developerMenuPath),
            last,
        ]
    }

    /// Shows the macOS prompt when it has not been answered. After a refusal macOS never asks
    /// again, so the person is taken to the Automation list instead.
    private func allow(_ target: VideoBrowser) {
        asking = true
        Task { @MainActor in
            var result = await target.askAutomation()
            if result == -600 {
                target.open()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                result = await target.askAutomation()
            }
            if result != noErr, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
            browser.refreshNow()
            asking = false
        }
    }
}

private struct AccessBanner: View {
    @ObservedObject var controller: LyricsController

    private var copy: (title: String, detail: String, button: String) {
        switch controller.access {
        case .waiting:
            return (tr("Waiting for your OK"),
                    String(format: tr("macOS is asking whether LyricBar may control %@. Click OK on that prompt. If you don't see it, open the settings pane below."), controller.playerName),
                    tr("Open Settings"))
        case .notAsked:
            return (String(format: tr("LyricBar needs your OK to read %@"), controller.playerName),
                    tr("macOS will ask once. Click OK on the prompt that appears."),
                    tr("Allow Access"))
        default:
            return (String(format: tr("LyricBar can't read %@ yet"), controller.playerName),
                    tr("Allow it under Privacy & Security, Automation. Without it, timing is less exact and seeking and album art don't work."),
                    tr("Open Settings"))
        }
    }

    var body: some View {
        let c = copy
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(c.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(UI.textPrimary)
                Text(c.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(UI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(c.button) {
                if controller.access == .notAsked {
                    controller.monitor.requestAccess()
                } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(PillButtonStyle(kind: .primary))
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).fill(UI.warn.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.warn.opacity(0.35), lineWidth: 1))
    }
}

private struct LaunchAtLoginRow: View {
    @State private var enabled = LaunchAtLogin.isEnabled
    @State private var error: String?

    var body: some View {
        ToggleRow(
            title: tr("Open at login"),
            detail: error ?? tr("Start LyricBar in the menu bar when you log in."),
            isOn: Binding(
                get: { enabled },
                set: { newValue in
                    do {
                        try LaunchAtLogin.set(newValue)
                        error = nil
                    } catch {
                        self.error = tr("Couldn't change this. Move LyricBar to your Applications folder and try again.")
                    }
                    enabled = LaunchAtLogin.isEnabled
                }
            )
        )
    }
}

// MARK: - Floating window

private enum FloatingPart: String, Hashable {
    case look, position, behavior
}

/// The floating window's own page. It is long, so it is split into three small tabs.
private struct FloatingPage: View {
    @ObservedObject var store: PreferencesStore
    var editLayout: () -> Void
    @State private var part: FloatingPart = .look

    var body: some View {
        SettingsPage(tr("Floating window"), tr("A window that stays above your other apps. Drag it anywhere.")) {
            SettingsSection(tr("Show")) {
                ToggleRow(title: tr("Show the floating window"), isOn: $store.prefs.showOverlay)
            }

            PartTabs(
                selection: $part,
                options: [
                    (value: FloatingPart.look, title: tr("Look")),
                    (value: FloatingPart.position, title: tr("Position")),
                    (value: FloatingPart.behavior, title: tr("Behavior")),
                ]
            )

            TurningPart(part: part) {
                switch part {
                case .look: FloatingLook(store: store)
                case .position: FloatingPosition(store: store, editLayout: editLayout)
                case .behavior: FloatingBehavior(store: store)
                }
            }
        }
    }
}

/// What the window does: over full-screen apps, clicks, dragging.
private struct FloatingBehavior: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            SettingsSection(tr("Behavior")) {
                ToggleRow(
                    title: tr("Over full-screen apps"),
                    detail: tr("Keep the window visible when an app is full screen."),
                    isOn: $store.prefs.showOverFullscreen
                )
                ToggleRow(
                    title: tr("Click a line to jump there"),
                    detail: tr("Jumps the song to that line. Needs timed lyrics. While this is on, the window handles the mouse itself to tell a click from a drag. New, so tell me if dragging feels off."),
                    isOn: $store.prefs.clickToSeek
                )
            }

            SettingsSection(tr("Interaction"), footnote: tr("Click-through turns dragging off. Use the menu bar icon or its hotkey to turn it back on.")) {
                ToggleRow(title: tr("Lock position"), detail: tr("Stop the window from being dragged."), isOn: $store.prefs.lockPosition)
                ToggleRow(title: tr("Click-through"), detail: tr("Mouse clicks pass through the lyrics to the app underneath."), isOn: $store.prefs.clickThrough)
            }
        }
    }
}

/// How the floating lyrics look.
private struct FloatingLook: View {
    @ObservedObject var store: PreferencesStore
    private static let fontFamilies = NSFontManager.shared.availableFontFamilies
    private static var fontOptions: [(value: String, title: String)] {
        [(value: "System", title: tr("System"))] + fontFamilies.map { (value: $0, title: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            PreviewStage(store: store)

            SettingsSection(tr("Theme"), card: false) {
                HStack(spacing: 10) {
                    ForEach(LyricTheme.all) { theme in
                        ThemeTile(theme: theme, selected: theme.matches(store.prefs)) {
                            theme.apply(to: &store.prefs)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            SettingsSection(tr("Type")) {
                Row(tr("Font")) {
                    MenuPicker(selection: $store.prefs.fontFamily, options: Self.fontOptions, width: 200)
                }
                if store.prefs.fontFamily == "System" {
                    Row(tr("Style")) {
                        SegmentedPicker(
                            selection: $store.prefs.fontDesign,
                            options: FontDesignChoice.allCases.map { (value: $0, title: $0.title) }
                        )
                    }
                }
                Row(tr("Weight")) {
                    MenuPicker(
                        selection: $store.prefs.fontWeight,
                        options: FontWeightChoice.allCases.map { (value: $0, title: $0.title) },
                        width: 140
                    )
                }
                SliderRow(title: tr("Size"), value: $store.prefs.fontSize, range: 14...72, suffix: " pt")
                Row(tr("Alignment")) {
                    SegmentedPicker(
                        selection: $store.prefs.textAlign,
                        options: TextAlignChoice.allCases.map { (value: $0, title: $0.title) }
                    )
                }
                SliderRow(title: tr("Other lines"), detail: tr("Size relative to the current line."), value: $store.prefs.inactiveScale, range: 0.5...1.0, step: 0.01, suffix: "%", scaled: true)
                SliderRow(title: tr("Line spacing"), value: $store.prefs.lineSpacing, range: 0...30)
            }

            SettingsSection(tr("Color")) {
                ColorRow(title: tr("Current line"), selection: store.colorBinding(\.activeColor))
                ColorRow(title: tr("Other lines"), selection: store.colorBinding(\.inactiveColor))
            }

            CollapsibleSection(
                tr("Window"),
                footnote: store.prefs.backgroundMode == .transparent
                    ? tr("Only the text shows. The text shadow keeps it readable on any wallpaper.")
                    : nil
            ) {
                Row(tr("Background")) {
                    SegmentedPicker(
                        selection: $store.prefs.backgroundMode,
                        options: BackgroundMode.allCases.map { (value: $0, title: $0.title) }
                    )
                }
                if store.prefs.backgroundMode != .transparent {
                    ColorRow(title: tr("Background color"), selection: store.colorBinding(\.backgroundColor), opacity: false)
                    SliderRow(title: tr("Background opacity"), value: $store.prefs.backgroundOpacity, range: 0...1, step: 0.01, suffix: "%", scaled: true)
                    SliderRow(title: tr("Corner radius"), value: $store.prefs.cornerRadius, range: 0...50)
                    ToggleRow(title: tr("Edge highlight"), detail: tr("A thin light edge around the window."), isOn: $store.prefs.showBorder)
                    if store.prefs.showBorder {
                        ColorRow(title: tr("Edge color"), selection: store.colorBinding(\.borderColor))
                    }
                }
                SliderRow(title: tr("Space inside the window"), value: $store.prefs.padding, range: 0...50)
                SliderRow(
                    title: tr("Fade the whole window"),
                    detail: tr("Makes the text and background more see-through together."),
                    value: $store.prefs.overlayOpacity, range: 0.2...1, step: 0.01, suffix: "%", scaled: true
                )
            }

            CollapsibleSection(tr("Effects")) {
                ToggleRow(
                    title: tr("Word by word"),
                    detail: tr("Each word of the current line lights up as it is sung."),
                    isOn: $store.prefs.overlayWordByWord
                )
                ToggleRow(title: tr("Text shadow"), isOn: $store.prefs.textShadow)
                ToggleRow(title: tr("Soft fade at top and bottom"), isOn: $store.prefs.edgeFade)
                ToggleRow(title: tr("Album art"), isOn: $store.prefs.showAlbumArt)
                if store.prefs.showAlbumArt {
                    Row(tr("Album art on the")) {
                        MenuPicker(
                            selection: $store.prefs.albumArtSide,
                            options: ArtSide.allCases.map { (value: $0, title: $0.title) },
                            width: 120
                        )
                    }
                }
                ToggleRow(title: tr("Song title and artist"), isOn: $store.prefs.showTrackHeader)
            }

            HStack {
                Button(tr("Reset lyric style")) { store.resetAppearance() }
                    .buttonStyle(PillButtonStyle())
                Spacer()
            }
        }
    }
}

// MARK: - Top bar

private enum TopBarPart: String, Hashable {
    case show, text, colors, size
}

private struct TopBarPage: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    @State private var part: TopBarPart = .show
    private static let fontFamilies = NSFontManager.shared.availableFontFamilies
    private static var fontOptions: [(value: String, title: String)] {
        [(value: "System", title: tr("System"))] + fontFamilies.map { (value: $0, title: $0) }
    }

    var body: some View {
        let p = store.prefs
        SettingsPage(tr("Top bar"), tr("One or two lines of lyrics across the top of the screen.")) {
            TopBarPreview(store: store)

            PartTabs(
                selection: $part,
                options: [
                    (value: TopBarPart.show, title: tr("Show")),
                    (value: TopBarPart.text, title: tr("Text")),
                    (value: TopBarPart.colors, title: tr("Colors")),
                    (value: TopBarPart.size, title: tr("Size")),
                ]
            )

            TurningPart(part: part) {
                switch part {
                case .show:
                SettingsSection(
                    tr("Show"),
                    footnote: p.topBarOnlyWhenMenuBarHidden ? nil : tr("Always: the bar covers the menu bar and its icons. Point at the top edge to see them.")
                ) {
                    ToggleRow(
                        title: tr("Show lyrics in the top bar"),
                        detail: controller.topBarActive ? tr("Showing now") : nil,
                        isOn: $store.prefs.showTopBar
                    )
                    Row(tr("When it appears"), detail: tr("The menu bar hides in full-screen apps.")) {
                        SegmentedPicker(
                            selection: $store.prefs.topBarOnlyWhenMenuBarHidden,
                            options: [(value: true, title: tr("When the menu bar is hidden")), (value: false, title: tr("Always"))]
                        )
                    }
                    ToggleRow(
                        title: tr("Step aside when I point at the top"),
                        detail: tr("Hides the lyrics so the menu bar can slide down."),
                        isOn: $store.prefs.topBarHideOnHover
                    )
                    if NSScreen.screens.count > 1 {
                        ToggleRow(
                            title: tr("Follow the app in front"),
                            detail: tr("Show the bar on the screen where you are working, such as a full-screen app on a second display."),
                            isOn: $store.prefs.topBarFollowsActiveDisplay
                        )
                    }
                }

                SettingsSection(tr("Lines")) {
                    ToggleRow(
                        title: tr("Show the next line"),
                        detail: tr("On a Mac with a notch it goes on the other side of the notch, so the two lines read across it."),
                        isOn: $store.prefs.topBarShowNext
                    )
                    if p.topBarShowNext {
                        ToggleRow(
                            title: tr("Keep each line on its side"),
                            detail: tr("Lines stay where they are and only the white highlight swings left and right, so your eyes don't have to find a new line."),
                            isOn: $store.prefs.topBarAlternate
                        )
                    }
                    if p.topBarShowNext || Self.screenHasNotch {
                        Row(tr("Lines sit"), detail: tr("Next to the notch, or out toward the screen edges.")) {
                            SegmentedPicker(
                                selection: $store.prefs.topBarHugNotch,
                                options: [(value: true, title: tr("Next to the notch")), (value: false, title: tr("At the edges"))]
                            )
                        }
                    } else {
                        Row(tr("Text position")) {
                            SegmentedPicker(
                                selection: $store.prefs.topBarAlign,
                                options: TextAlignChoice.allCases.map { (value: $0, title: $0.title) }
                            )
                        }
                    }
                    ToggleRow(
                        title: tr("Show ♪ in instrumental breaks"),
                        detail: tr("Shared with the floating window."),
                        isOn: $store.prefs.showNoteForGaps
                    )
                    ToggleRow(
                        title: tr("Romanization"),
                        detail: tr("A small Latin line under non-Latin lyrics. Needs a bar about 32 pt tall. Shared with the floating window."),
                        isOn: $store.prefs.showRomanization
                    )
                }

                case .text:
                SettingsSection(tr("Text")) {
                    StepperRow(title: tr("Size"), value: $store.prefs.topBarFontSize, range: 9...32, unit: tr(" pt"))
                    ToggleRow(
                        title: tr("Use a different font here"),
                        detail: p.topBarOwnFont ? nil : tr("The top bar uses the floating window's font."),
                        isOn: $store.prefs.topBarOwnFont
                    )
                    if p.topBarOwnFont {
                        Row(tr("Font")) {
                            MenuPicker(selection: $store.prefs.topBarFontFamily, options: Self.fontOptions, width: 200)
                        }
                        if p.topBarFontFamily == "System" {
                            Row(tr("Style")) {
                                SegmentedPicker(
                                    selection: $store.prefs.topBarFontDesign,
                                    options: FontDesignChoice.allCases.map { (value: $0, title: $0.title) }
                                )
                            }
                        }
                        Row(tr("Weight")) {
                            MenuPicker(
                                selection: $store.prefs.topBarFontWeight,
                                options: FontWeightChoice.allCases.map { (value: $0, title: $0.title) },
                                width: 140
                            )
                        }
                    }
                    ToggleRow(
                        title: tr("Text shadow"),
                        detail: tr("Only used when the bar has no solid color. Shared with the floating window."),
                        isOn: $store.prefs.textShadow
                    )
                    ToggleRow(title: tr("Fade between lines"), isOn: $store.prefs.topBarAnimate)
                    Row(
                        tr("Word by word"),
                        detail: tr("Light up brightens each word as it is sung. Reveal shows each word only when it is sung. Needs timed lyrics: lyrics with word timing are followed exactly, others at the pace the song is sung.")
                    ) {
                        MenuPicker(
                            selection: $store.prefs.topBarWordMode,
                            options: TopBarWordMode.allCases.map { (value: $0, title: $0.title) },
                            width: 140
                        )
                    }
                }

                case .colors:
                SettingsSection(tr("Colors")) {
                    ToggleRow(
                        title: tr("Solid bar across the top"),
                        detail: tr("Pure black by default, so it blends with the notch."),
                        isOn: $store.prefs.topBarShowBackground
                    )
                    if p.topBarShowBackground {
                        ColorRow(title: tr("Bar color"), selection: store.colorBinding(\.topBarBackgroundColor))
                    }
                    ColorRow(title: tr("Current line"), selection: store.colorBinding(\.topBarTextColor), opacity: false)
                    if p.topBarShowNext {
                        ColorRow(title: tr("Next line"), selection: store.colorBinding(\.topBarNextColor))
                    }
                    SliderRow(title: tr("Opacity"), value: $store.prefs.topBarOpacity, range: 0.2...1, step: 0.05, suffix: "%", scaled: true)
                    Row(tr("Colors")) {
                        Button(tr("Reset to black and white")) {
                            store.prefs.topBarBackgroundColor = RGBAColor(hex: 0x000000)
                            store.prefs.topBarTextColor = RGBAColor(hex: 0xFFFFFF)
                            store.prefs.topBarNextColor = RGBAColor(hex: 0xFFFFFF, alpha: 0.45)
                            store.prefs.topBarOpacity = 1
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }

                case .size:
                SettingsSection(tr("Size and position")) {
                    Row(tr("Bar height")) {
                        SegmentedPicker(
                            selection: $store.prefs.topBarAutoHeight,
                            options: [(value: true, title: tr("Match the menu bar")), (value: false, title: tr("Custom"))]
                        )
                    }
                    if !p.topBarAutoHeight {
                        SliderRow(title: tr("Height"), value: $store.prefs.topBarHeight, range: 14...60, suffix: " pt")
                    }
                    SliderRow(title: tr("Text height"), detail: tr("Moves the text up or down inside the bar."), value: $store.prefs.topBarTextOffset, range: -12...12, format: "%+.0f", suffix: " pt")
                    SliderRow(title: tr("Distance from the notch and edges"), value: $store.prefs.topBarSideInset, range: 0...80, suffix: " pt")
                    Row(tr("Layout")) {
                        Button(tr("Reset size and position")) {
                            store.prefs.topBarAutoHeight = true
                            store.prefs.topBarHeight = 32
                            store.prefs.topBarTextOffset = 0
                            store.prefs.topBarSideInset = 14
                            store.prefs.topBarAlign = .center
                            store.prefs.topBarHugNotch = true
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
                }
            }
        }
    }

    static var screenHasNotch: Bool { (NSScreen.screens.first?.safeAreaInsets.top ?? 0) > 0 }
}

/// The top of a screen with the bar on it, drawn live from the current settings and
/// stepping through sample lines. It shows a notch when this Mac has one.
private struct TopBarPreview: View {
    @ObservedObject var store: PreferencesStore
    private let interval = 3.2

    var body: some View {
        TimelineView(.periodic(from: .now, by: interval)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / interval) % 3
            preview(step: step)
        }
        .frame(height: 112)
        .clipShape(RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: UI.radius + 2, style: .continuous).strokeBorder(UI.ink.opacity(0.07), lineWidth: 1))
    }

    /// A line that fills up and starts over, so the word-by-word options can be seen working.
    private var sampleProgress: TopBarProgress {
        let interval = self.interval
        return TopBarProgress(isPlaying: true, fraction: {
            let t = Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: interval)
            return min(t / (interval * 0.75), 1)
        })
    }

    private func preview(step: Int) -> some View {
        let p = store.prefs
        let notch = TopBarPage.screenHasNotch
        let height = CGFloat(p.topBarAutoHeight ? (notch ? 32 : 24) : p.topBarHeight)
        let notchWidth: CGFloat = notch ? 120 : 0
        let texts = Array(DemoLyrics.texts.prefix(4))
        let current = texts[step]
        let next = p.topBarShowNext ? texts[step + 1] : ""
        let pair = (p.topBarShowNext && p.topBarAlternate) ? LinePair.make(texts: texts, current: step) : nil

        return GeometryReader { geo in
            let width = geo.size.width
            let metrics = TopBarMetrics(leftWidth: (width - notchWidth) / 2, gap: notchWidth, hasNotch: notch, height: height)
            ZStack(alignment: .top) {
                PreviewBackdrop()
                // The menu bar underneath, for the case where the bar has no solid color.
                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: height)
                TopBarBar(p: p, current: current, next: next, pair: pair, metrics: metrics, progress: sampleProgress)
                    .frame(width: width, height: height)
                if notch {
                    // Drawn taller and moved up, so only the bottom corners show.
                    RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
                        .fill(Color.black)
                        .frame(width: notchWidth - 14, height: min(height, 30) + 12)
                        .offset(y: -12)
                }
            }
            .frame(width: width, height: geo.size.height, alignment: .top)
        }
    }
}

private struct FloatingPosition: View {
    @ObservedObject var store: PreferencesStore
    var editLayout: () -> Void

    private var screenNames: [String] { NSScreen.screens.map(\.localizedName) }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            SettingsSection(tr("Edit on screen"), footnote: tr("Settings closes while you edit. Press Done or Esc to finish.")) {
                Row(tr("Drag and resize"), detail: tr("Move the lyrics, pull the edges to resize them, and change the background, all on your screen.")) {
                    Button(tr("Edit layout")) { editLayout() }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                }
            }

            SettingsSection(tr("Placement"), footnote: tr("You can also drag the lyrics window anywhere while it's unlocked.")) {
                HStack(alignment: .center, spacing: 26) {
                    ScreenPicker(store: store)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.prefs.anchor.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(UI.textPrimary)
                        Text(store.prefs.anchor == .custom
                             ? tr("You moved the window by hand. Click a spot on the screen to snap it back.")
                             : tr("Click anywhere on the screen to move the lyrics there."))
                            .font(.system(size: 12))
                            .foregroundStyle(UI.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(UI.row)
                .overlay(alignment: .bottom) { UI.line.frame(height: 1) }

                SliderRow(title: tr("Distance from edge"), value: $store.prefs.margin, range: 0...300, step: 5, suffix: " px")
                    .opacity(store.prefs.anchor == .custom ? 0.4 : 1)
                    .disabled(store.prefs.anchor == .custom)
            }

            CollapsibleSection(tr("Size"), open: true) {
                SliderRow(title: tr("Width"), value: $store.prefs.overlayWidth, range: 280...1600, step: 10, suffix: " px")
                SliderRow(title: tr("Height"), value: $store.prefs.overlayHeight, range: 60...500, step: 5, suffix: " px")
            }

            CollapsibleSection(tr("Display"), footnote: tr("The top bar uses this display too, unless it follows the app in front.")) {
                Row(tr("Show on")) {
                    MenuPicker(
                        selection: $store.prefs.displayName,
                        options: [(value: "", title: tr("Main display"))] + screenNames.map { (value: $0, title: $0) },
                        width: 200
                    )
                }
            }
        }
    }
}

// MARK: - Full screen

private enum FullScreenPart: String, Hashable {
    case lyrics, text, show, display
}

private struct FullScreenPage: View {
    @ObservedObject var store: PreferencesStore
    var openFullScreen: () -> Void
    var arrange: () -> Void
    @State private var part: FullScreenPart = .lyrics

    private var screenNames: [String] { NSScreen.screens.map(\.localizedName) }

    /// The demo frame, drawn with the options as they are set now.
    private var previewScene: FullScreenScene {
        var scene = FullScreenScene.demo(style: store.prefs.fullScreenStyle, time: 40)
        scene.apply(store.prefs)
        if store.prefs.soundBars != .off { scene.bars = SpectrumAnalyzer.animated(time: 3.2, playing: true) }
        scene.elapsed = 74
        scene.duration = 215
        scene.progress = 74.0 / 215.0
        return scene
    }

    var body: some View {
        SettingsPage(tr("Full screen"), tr("The lyrics across a whole display, for a second monitor, a TV or a party. The lock screen has its own page.")) {
            SettingsSection(
                tr("Start"),
                footnote: String(format: tr("Esc closes it. The shortcut is %@, and you can change it under Hotkeys."), store.prefs.hotKey(for: .toggleFullScreen).display)
            ) {
                Row(tr("Full-screen lyrics"), detail: tr("Fills the display you choose below with the lyrics of the song that is playing.")) {
                    Button(tr("Open full screen")) { openFullScreen() }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                }
            }

            SettingsSection(tr("Look"), footnote: store.prefs.fullScreenStyle.detail, card: false) {
                GeometryReader { geo in
                    let width = max((geo.size.width - 36) / 4, 80)
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(FullScreenStyle.allCases) { style in
                            FullScreenStyleCard(
                                style: style,
                                selected: store.prefs.fullScreenStyle == style,
                                size: CGSize(width: width, height: width * 0.5625)
                            ) { store.prefs.fullScreenStyle = style }
                        }
                    }
                }
                .frame(height: 118)
            }

            SettingsSection(tr("Preview"), footnote: tr("Drawn with your choices below."), card: false) {
                GeometryReader { geo in
                    FullScreenStage(scene: previewScene, size: CGSize(width: geo.size.width, height: geo.size.width * 0.5625))
                        .clipShape(RoundedRectangle(cornerRadius: UI.radius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: UI.radius, style: .continuous).strokeBorder(UI.ink.opacity(0.14), lineWidth: 1))
                        .accessibilityHidden(true)
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: 520)
            }

            PartTabs(
                selection: $part,
                options: [
                    (value: FullScreenPart.lyrics, title: tr("Lyrics")),
                    (value: FullScreenPart.text, title: tr("Text")),
                    (value: FullScreenPart.show, title: tr("Show")),
                    (value: FullScreenPart.display, title: tr("Display")),
                ]
            )

            TurningPart(part: part) {
                switch part {
                case .lyrics:
                SettingsSection(tr("Lyric effects"), footnote: tr("The macOS Reduce motion setting always wins: with it on, effects that move stay off and the background stays almost still.")) {
                    Row(tr("Words as they are sung"), detail: store.prefs.fullScreenWordEffect.detail) {
                        MenuPicker(
                            selection: $store.prefs.fullScreenWordEffect,
                            options: FullScreenWordEffect.allCases.map { (value: $0, title: $0.title) },
                            width: 170
                        )
                    }
                    Row(tr("Current line"), detail: store.prefs.fullScreenLineEffect.detail) {
                        MenuPicker(
                            selection: $store.prefs.fullScreenLineEffect,
                            options: FullScreenLineEffect.allCases.map { (value: $0, title: $0.title) },
                            width: 170
                        )
                    }
                    Row(tr("Lines on screen"), detail: tr("How many lines show around the one being sung.")) {
                        SegmentedPicker(
                            selection: $store.prefs.fullScreenReach,
                            options: FullScreenReach.allCases.map { (value: $0, title: $0.title) }
                        )
                    }
                    Row(tr("Background motion"), detail: tr("Press M while it is open to switch.")) {
                        SegmentedPicker(
                            selection: $store.prefs.fullScreenLively,
                            options: [(value: false, title: tr("Calm")), (value: true, title: tr("Lively"))]
                        )
                    }
                }

                case .text:
                SettingsSection(tr("Text and background")) {
                    SliderRow(
                        title: tr("Text size"),
                        value: $store.prefs.fullScreenTextScale, range: 0.6...1.6, step: 0.05, format: "%.0f", suffix: "%", scaled: true
                    )
                    Row(tr("Font")) {
                        MenuPicker(
                            selection: $store.prefs.fullScreenFont,
                            options: FontDesignChoice.allCases.map { (value: $0, title: $0.title) },
                            width: 170
                        )
                    }
                    SliderRow(
                        title: tr("Darken the background"),
                        detail: tr("Makes the lyrics easier to read over a bright cover."),
                        value: $store.prefs.fullScreenDim, range: 0...0.7, step: 0.05, format: "%.0f", suffix: "%", scaled: true
                    )
                }

                case .show:
                SettingsSection(
                    tr("Arrange"),
                    footnote: tr("Drag the lyrics, cover, song, time and clock wherever you like, such as the lyrics on the left and the cover on the far right. The same arrangement is used for every look.")
                ) {
                    Row(tr("Arrange the parts"), detail: tr("Opens full screen with each part outlined, ready to drag.")) {
                        Button(tr("Arrange…"), action: arrange)
                            .buttonStyle(PillButtonStyle())
                    }
                    Row(tr("Lyrics line up")) {
                        MenuPicker(
                            selection: $store.prefs.fullScreenLyricsAlign,
                            options: FullScreenAlign.allCases.map { (value: $0, title: $0.title) },
                            width: 170
                        )
                    }
                    Row(tr("Sound bars"), detail: tr("Bars that rise and fall at the bottom, like a level meter.")) {
                        MenuPicker(
                            selection: $store.prefs.soundBars,
                            options: SoundBarsMode.allCases.map { (value: $0, title: $0.title) },
                            width: 170
                        )
                    }
                    if store.prefs.soundBars == .live {
                        SoundBarsStatusRow()
                    }
                    SliderRow(
                        title: tr("Cover size"),
                        value: $store.prefs.fullScreenLayout.cover.scale, range: 0.5...2, step: 0.05, format: "%.0f", suffix: "%", scaled: true
                    )
                    Row(tr("Put every part back")) {
                        Button(tr("Reset")) { store.prefs.fullScreenLayout = StageLayout() }
                            .buttonStyle(PillButtonStyle())
                            .disabled(store.prefs.fullScreenLayout.isDefault)
                    }
                }

                SettingsSection(tr("On screen")) {
                    ToggleRow(title: tr("Song and artist"), detail: tr("Small, in a corner."), isOn: $store.prefs.fullScreenShowInfo)
                    ToggleRow(
                        title: tr("Album cover"),
                        detail: tr("A small cover beside the song name. The Cover stage look already shows it large."),
                        isOn: $store.prefs.fullScreenShowCover
                    )
                    ToggleRow(title: tr("Progress bar"), detail: tr("A thin line along the bottom edge."), isOn: $store.prefs.fullScreenShowProgress)
                    ToggleRow(
                        title: tr("Time played and left"),
                        detail: tr("In the bottom corner, such as 1:23 and the time left."),
                        isOn: $store.prefs.fullScreenShowTimes
                    )
                    ToggleRow(title: tr("Clock"), detail: tr("The time, in the top corner."), isOn: $store.prefs.fullScreenShowClock)
                    ToggleRow(
                        title: tr("Translation"),
                        detail: tr("A translated line under each lyric, when lyric translation is on."),
                        isOn: $store.prefs.fullScreenShowTranslation
                    )
                    ToggleRow(
                        title: tr("Dots in breaks"),
                        detail: tr("Three dots fill up while nobody is singing, so you can see when the next line comes."),
                        isOn: $store.prefs.fullScreenShowBreaks
                    )
                }

                case .display:
                SettingsSection(tr("Display"), footnote: tr("The song, clock and bar shift a little over time, to be gentle on OLED screens.")) {
                    Row(tr("Show on")) {
                        MenuPicker(
                            selection: $store.prefs.fullScreenDisplayName,
                            options: [(value: "", title: tr("Where the pointer is"))] + screenNames.map { (value: $0, title: $0) },
                            width: 200
                        )
                    }
                    ToggleRow(title: tr("Keep the screen awake"), detail: tr("While full-screen lyrics are open."), isOn: $store.prefs.fullScreenKeepAwake)
                    ToggleRow(
                        title: tr("Use the cover"),
                        detail: tr("Colours and the cover come from the album art. For Spotify, LyricBar downloads the cover from Spotify's servers while this is open."),
                        isOn: $store.prefs.fullScreenUsesCover
                    )
                }

                SettingsSection(
                    tr("When you're away"),
                    footnote: tr("Pick a time shorter than your Mac's display sleep time, or the screen is already off by then.")
                ) {
                    ToggleRow(
                        title: tr("Open full screen when idle"),
                        detail: tr("When the Mac has been left alone with music playing."),
                        isOn: $store.prefs.fullScreenWhenIdle
                    )
                    if store.prefs.fullScreenWhenIdle {
                        StepperRow(title: tr("After"), value: $store.prefs.fullScreenIdleMinutes, range: 1...60, unit: tr(" min"))
                        ToggleRow(
                            title: tr("Close the moment anything moves"),
                            detail: tr("The pointer moving or a key pressed closes it straight away and brings back what you were doing. Off: only a key, a click or a scroll closes it."),
                            isOn: $store.prefs.fullScreenIdleExitOnMove
                        )
                    }
                }
                }
            }
        }
    }
}

// MARK: - Lock screen

private enum LockScreenChoice: Hashable {
    case off, middle, fullScreen
}

private enum LockPart: String, Hashable {
    case lines, look, show, size
}

/// The album cover and where it goes, as one choice: none, above the lines, left of them or right of them.
private enum LockCoverChoice: Hashable, CaseIterable {
    case none, above, left, right

    var title: String {
        switch self {
        case .none: return tr("No album cover")
        case .above: return LockCoverPlace.above.title
        case .left: return LockCoverPlace.left.title
        case .right: return LockCoverPlace.right.title
        }
    }
}

/// Lyrics on the lock screen, with a small picture of it that follows every choice.
private struct LockScreenPage: View {
    @ObservedObject var store: PreferencesStore
    var placeLockLyrics: () -> Void
    @State private var part: LockPart = .lines

    private var lockCoverChoice: Binding<LockCoverChoice> {
        Binding(
            get: {
                guard store.prefs.lockScreenCover else { return .none }
                switch store.prefs.lockScreenCoverPlace {
                case .above: return .above
                case .left: return .left
                case .right: return .right
                }
            },
            set: { choice in
                switch choice {
                case .none: store.prefs.lockScreenCover = false
                case .above: store.prefs.lockScreenCover = true; store.prefs.lockScreenCoverPlace = .above
                case .left: store.prefs.lockScreenCover = true; store.prefs.lockScreenCoverPlace = .left
                case .right: store.prefs.lockScreenCover = true; store.prefs.lockScreenCoverPlace = .right
                }
            }
        )
    }

    /// The two lock-screen options as one choice. Lyrics in the middle win if an older file had both.
    private var lockMode: Binding<LockScreenChoice> {
        Binding(
            get: { store.prefs.lockScreenMiddle ? .middle : (store.prefs.fullScreenOnLockScreen ? .fullScreen : .off) },
            set: { choice in
                store.prefs.lockScreenMiddle = choice == .middle
                store.prefs.fullScreenOnLockScreen = choice == .fullScreen
            }
        )
    }

    var body: some View {
        SettingsPage(tr("Lock screen"), tr("Lyrics while the Mac is locked and music is playing.")) {
            SettingsSection(
                tr("Show"),
                footnote: tr("Experimental. Shows while the Mac is locked with music playing. Lyrics in the middle are drawn between the clock and the password box, and never take keys or clicks.")
            ) {
                Row(
                    tr("Show lyrics"),
                    detail: tr("In the middle: shows at once and stays until you unlock. Full screen: covers the lock screen after a few seconds of being left alone, and the first key or movement takes it away.")
                ) {
                    MenuPicker(
                        selection: lockMode,
                        options: [
                            (value: LockScreenChoice.off, title: tr("Off")),
                            (value: LockScreenChoice.middle, title: tr("In the middle")),
                            (value: LockScreenChoice.fullScreen, title: tr("Full screen")),
                        ],
                        width: 150
                    )
                }
                if store.prefs.lockScreenMiddle {
                    Row(
                        tr("Position"),
                        detail: tr("Drag a preview to where the lines should sit, away from the clock and the password box.")
                    ) {
                        Button(tr("Place on screen…"), action: placeLockLyrics)
                            .buttonStyle(PillButtonStyle())
                    }
                    // The choices people look for first, where they can be seen without scrolling.
                    ToggleRow(title: tr("Line before"), isOn: $store.prefs.lockScreenPrevious)
                    ToggleRow(title: tr("Next line"), isOn: $store.prefs.lockScreenNext)
                    Row(tr("Album cover"), detail: tr("Choose none, or where it goes next to the lines.")) {
                        MenuPicker(
                            selection: lockCoverChoice,
                            options: LockCoverChoice.allCases.map { (value: $0, title: $0.title) },
                            width: 170
                        )
                    }
                }
            }

            if store.prefs.lockScreenMiddle {
                LockSettingsPreview(store: store)

                PartTabs(
                    selection: $part,
                    options: [
                        (value: LockPart.lines, title: tr("Lines")),
                        (value: LockPart.look, title: tr("Look")),
                        (value: LockPart.show, title: tr("Show")),
                        (value: LockPart.size, title: tr("Size")),
                    ]
                )

                TurningPart(part: part) {
                    switch part {
                    case .lines:
                        SettingsSection(tr("Lines shown")) {
                            SliderRow(title: tr("Text size"), value: $store.prefs.lockScreenTextSize, range: 20...64, suffix: " pt")
                            Row(
                                tr("Word by word"),
                                detail: tr("Light up brightens each word as it is sung. Reveal shows each word only when it is sung. Needs timed lyrics: lyrics with word timing are followed exactly, others at the pace the song is sung.")
                            ) {
                                MenuPicker(
                                    selection: $store.prefs.lockScreenWordMode,
                                    options: TopBarWordMode.allCases.map { (value: $0, title: $0.title) },
                                    width: 140
                                )
                            }
                        }
                    case .look:
                        SettingsSection(tr("Text and background")) {
                            ColorRow(title: tr("Text color"), selection: store.colorBinding(\.lockScreenColor))
                            Row(tr("Align text")) {
                                MenuPicker(
                                    selection: $store.prefs.lockScreenAlign,
                                    options: TextAlignChoice.allCases.map { (value: $0, title: $0.title) },
                                    width: 140
                                )
                            }
                            SliderRow(
                                title: tr("Darken the background"),
                                detail: tr("A soft dark panel behind the lines, for bright wallpapers."),
                                value: $store.prefs.lockScreenBacking, range: 0...0.7, step: 0.05, format: "%.0f", suffix: "%", scaled: true
                            )
                        }
                    case .show:
                        SettingsSection(tr("On screen")) {
                            if store.prefs.lockScreenCover {
                                SliderRow(title: tr("Cover size"), value: $store.prefs.lockScreenCoverSize, range: 56...220, step: 4, suffix: " pt")
                            }
                            ToggleRow(title: tr("Song and artist"), isOn: $store.prefs.lockScreenSong)
                            if store.prefs.lockScreenSong {
                                ToggleRow(title: tr("Song and artist below the lines"), isOn: $store.prefs.lockScreenSongBelow)
                            }
                            ToggleRow(title: tr("Progress bar"), isOn: $store.prefs.lockScreenProgress)
                            ToggleRow(title: tr("Time played and left"), isOn: $store.prefs.lockScreenTimes)
                        }
                    case .size:
                        SettingsSection(
                            tr("Size"),
                            footnote: tr("The size is the space the lyrics have. Use Place on screen to see it and move it.")
                        ) {
                            SliderRow(
                                title: tr("Width"),
                                detail: tr("As a share of the screen's width."),
                                value: $store.prefs.lockScreenWidth, range: 0.25...0.95, step: 0.05, format: "%.0f", suffix: "%", scaled: true
                            )
                            SliderRow(title: tr("Height"), value: $store.prefs.lockScreenBlockHeight, range: 200...700, step: 10, suffix: " pt")
                        }
                    }
                }
            }
        }
    }
}

/// One of the four looks, drawn small, to pick from.
private struct FullScreenStyleCard: View {
    let style: FullScreenStyle
    let selected: Bool
    let size: CGSize
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                FullScreenStage(scene: .demo(style: style), size: size)
                    .clipShape(RoundedRectangle(cornerRadius: UI.radius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: UI.radius, style: .continuous)
                            .strokeBorder(selected ? UI.accent : UI.ink.opacity(hovering ? 0.3 : 0.14), lineWidth: selected ? 2 : 1)
                    )
                    .accessibilityHidden(true)
                Text(style.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? UI.textPrimary : UI.textSecondary)
            }
            .frame(width: size.width, alignment: .leading)
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Lyrics

/// The large network, and how far it is on its way.
struct SpeechModelRow: View {
    @Binding var isOn: Bool
    @ObservedObject private var model = SpeechModelStore.shared

    var body: some View {
        ToggleRow(
            title: tr("Hear words as exactly as possible"),
            detail: tr("A larger network listens too, so fewer words end up in the wrong place, mostly in Chinese, Japanese and Korean songs. Turning this on downloads 190 MB. Turning it off deletes them again.") + (isOn ? " " + model.words : ""),
            isOn: $isOn
        )
    }
}

/// Which languages the Mac can listen in, and the way to add the others: without it a song in that language
/// cannot be lined up by ear, and nothing else would say why.
private struct ListeningLanguagesRow: View {
    @State private var languages = AudioListener.languages()

    private var detail: String {
        let ready = languages.filter(\.ready).map(\.name).joined(separator: ", ")
        let missing = languages.filter { !$0.ready }.map(\.name).joined(separator: ", ")
        var parts: [String] = []
        if !ready.isEmpty { parts.append(String(format: tr("Ready: %@."), ready)) }
        if !missing.isEmpty {
            parts.append(String(format: tr("Not on this Mac yet: %@."), missing))
            parts.append(tr("Click Add, turn on Dictation, then choose Edit next to Languages and tick the ones you listen to."))
        }
        return parts.joined(separator: " ")
    }

    var body: some View {
        Row(tr("Languages it can hear"), detail: detail) {
            if languages.contains(where: { !$0.ready }) {
                Button(tr("Add…")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
            } else {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(UI.ok)
                    .accessibilityHidden(true)
            }
        }
        // Back from System Settings: look again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            languages = AudioListener.languages()
        }
    }
}

private struct LyricsPage: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    var openSearch: () -> Void
    var importFile: () -> Void
    var syncLyrics: () -> Void
    @State private var cacheCleared = false

    private var lyricsFolderDetail: String {
        store.prefs.lyricsFolder.isEmpty
            ? tr("Your own .lrc files, named \"Artist - Title.lrc\", are used before anything online.")
            : (store.prefs.lyricsFolder as NSString).abbreviatingWithTildeInPath
    }

    private func chooseLyricsFolder() {
        let panel = NSOpenPanel()
        panel.title = tr("Choose your lyrics folder")
        panel.prompt = tr("Choose")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.prefs.lyricsFolder = url.path
    }

    var body: some View {
        SettingsPage(tr("Lyrics"), tr("Timing, language and where lyrics come from.")) {
            SettingsSection(tr("Timing"), footnote: tr("Positive shows lyrics later, negative earlier. The hotkeys and menu fine-tune a single song on top of this.")) {
                SliderRow(
                    title: tr("Offset for all songs"),
                    detail: tr("Use this if every song feels early or late."),
                    value: $store.prefs.globalOffset, range: -5...5, step: 0.1, format: "%+.1f", suffix: " s"
                )
                if #available(macOS 14.2, *) {
                    ToggleRow(
                        title: tr("Listen to the music to line the lyrics up"),
                        detail: tr("LyricBar hears when each word is sung, moves the lyrics there, and remembers it for the next time. Lyrics without times get them this way too. It happens on this Mac: no sound is recorded or sent."),
                        isOn: $store.prefs.listenToAlign
                    )
                    if store.prefs.listenToAlign {
                        ListeningLanguagesRow()
                        if SpeechModelStore.isForThisMac { SpeechModelRow(isOn: $store.prefs.useSpeechModel) }
                        RememberedTimingRow(controller: controller, timings: controller.songTimings)
                    }
                }
                if controller.currentTrackOffset != 0 {
                    Row(tr("This song")) {
                        HStack(spacing: 12) {
                            Text(String(format: "%+.1f s", controller.currentTrackOffset))
                                .font(.system(size: 12.5))
                                .monospacedDigit()
                                .foregroundStyle(UI.textSecondary)
                            Button(tr("Reset")) { controller.resetTrackOffset() }
                                .buttonStyle(PillButtonStyle())
                        }
                    }
                }
            }

            CollapsibleSection(tr("Lines shown")) {
                StepperRow(title: tr("Previous lines"), value: $store.prefs.linesBefore, range: 0...4)
                StepperRow(title: tr("Upcoming lines"), value: $store.prefs.linesAfter, range: 0...4)
                ToggleRow(title: tr("Show ♪ in instrumental breaks"), isOn: $store.prefs.showNoteForGaps)
            }

            CollapsibleSection(tr("Non-Latin lyrics"), footnote: tr("Transliterates Japanese, Chinese, Korean, Cyrillic and other scripts on your Mac.")) {
                ToggleRow(title: tr("Romanization"), detail: tr("Show a Latin-alphabet line under non-Latin lyrics."), isOn: $store.prefs.showRomanization)
            }

            #if canImport(Translation)
            if #available(macOS 15, *) {
                TranslationSettings(store: store, controller: controller)
            }
            #endif

            SettingsSection(tr("Sources"), footnote: tr("Lyrics come from LRCLIB. With Kugou or Better Lyrics on, lyrics that match LRCLIB's are swapped for the word-timed copy. Unsynced lyrics are spread evenly across the song, so their timing is only approximate.")) {
                ToggleRow(title: tr("Use unsynced lyrics as a fallback"), isOn: $store.prefs.fallbackUnsynced)
                ToggleRow(
                    title: tr("Hand-timed word-by-word lyrics from AMLL TTML DB"),
                    detail: tr("A free, public-domain library of lyrics timed word by word by hand and checked by reviewers. The list of songs is downloaded and searched on your Mac; only the one lyric file it needs is fetched from GitHub."),
                    isOn: $store.prefs.useAMLL
                )
                ToggleRow(
                    title: tr("Word-by-word lyrics from Kugou"),
                    detail: tr("Lights up each word as it is sung, and finds songs LRCLIB doesn't have. Sends the song's name, artist and length to lyrics.kugou.com."),
                    isOn: $store.prefs.useKugou
                )
                ToggleRow(
                    title: tr("Apple Music's word-by-word lyrics from Better Lyrics"),
                    detail: tr("A second source of lyrics that light up word by word, from a free community service. Sends the song's name, artist, album and length to api.betterlyrics.org."),
                    isOn: $store.prefs.useBetterLyrics
                )
                ToggleRow(
                    title: tr("Look songs up by their names on Apple Music"),
                    detail: tr("Finds lyrics filed under another name, such as RESCENE for 리센느. Only asked when the usual name finds nothing or no word timing. Sends the song's name and artist to Apple's public search."),
                    isOn: $store.prefs.useAppleNames
                )
                ToggleRow(
                    title: tr("Vocaloid lyrics from VocaDB"),
                    detail: tr("Asked when nothing else has the song. Its lyrics are text only, so the words are timed by hearing the song once. Sends the song's name to vocadb.net."),
                    isOn: $store.prefs.useVocaDB
                )
                Row(tr("Lyrics folder"), detail: lyricsFolderDetail) {
                    HStack(spacing: 8) {
                        if !store.prefs.lyricsFolder.isEmpty {
                            Button(tr("Stop using it")) { store.prefs.lyricsFolder = "" }
                                .buttonStyle(PillButtonStyle())
                        }
                        Button(tr("Choose…"), action: chooseLyricsFolder)
                            .buttonStyle(PillButtonStyle())
                    }
                }
                if !store.prefs.lyricsFolder.isEmpty {
                    ToggleRow(
                        title: tr("Save the lyrics I find into it"),
                        detail: tr("Writes each timed song as \"Artist - Title.lrc\". A file that is already there is never replaced."),
                        isOn: $store.prefs.saveLyricsToFolder
                    )
                }
                ToggleRow(
                    title: tr("Also search NetEase Cloud Music"),
                    detail: tr("Helps with Chinese songs LRCLIB doesn't have. Sends the song's name and artist to music.163.com."),
                    isOn: $store.prefs.useNetEase
                )
            }

            // What to do when this song's lyrics are wrong, early or missing.
            CollapsibleSection(tr("Fix this song's lyrics")) {
                Row(tr("Reload lyrics"), detail: tr("Look for this song's lyrics again. Shortcut: ⌘R.")) {
                    Button(tr("Reload")) { controller.reloadLyrics() }
                        .buttonStyle(PillButtonStyle())
                        .disabled(controller.snapshot == nil || controller.demoMode)
                }
                Row(tr("Wrong lyrics?"), detail: tr("Search LRCLIB and pick the right match for this song, for example the Mandarin or the Cantonese version.")) {
                    Button(tr("Find lyrics…"), action: openSearch)
                        .buttonStyle(PillButtonStyle())
                        .disabled(controller.snapshot == nil || controller.demoMode)
                }
                Row(
                    tr("Share a timing fix"),
                    detail: tr("After you correct a song's timing here, upload the fix to LRCLIB so it is right for everyone. Nothing is sent unless you confirm.")
                ) {
                    Button(tr("Share…")) { controller.shareTimingFix() }
                        .buttonStyle(PillButtonStyle())
                        .disabled(controller.timingFix == nil)
                }
                Row(tr("Time them yourself"), detail: tr("Play the song and press Space as each line starts. For songs whose lyrics have no timing, or the wrong one.")) {
                    Button(tr("Start…"), action: syncLyrics)
                        .buttonStyle(PillButtonStyle())
                        .disabled(controller.snapshot == nil || controller.demoMode)
                }
                Row(tr("Have a lyrics file?"), detail: tr("Use a .lrc or .txt file for this song.")) {
                    Button(tr("Import…"), action: importFile)
                        .buttonStyle(PillButtonStyle())
                        .disabled(controller.snapshot == nil || controller.demoMode)
                }
                Row(tr("Lyrics cache")) {
                    Button(cacheCleared ? tr("Cleared") : tr("Clear cache")) {
                        controller.clearCache()
                        cacheCleared = true
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
        }
    }
}

/// How many songs LyricBar has lined up by listening and remembers, and taking that back.
private struct RememberedTimingRow: View {
    @ObservedObject var controller: LyricsController
    @ObservedObject var timings: SongTimingStore

    var body: some View {
        Row(
            tr("Remembered timing"),
            detail: timings.count == 0
                ? tr("Once a song has been lined up by listening, it is right from the first second the next time.")
                : String(format: tr("Songs lined up by listening and right from the first second now: %ld. Only numbers are kept, on this Mac."), timings.count)
        ) {
            HStack(spacing: 8) {
                if controller.songIsPutRight {
                    Button(tr("Forget this song")) { controller.forgetSongTiming() }
                        .buttonStyle(PillButtonStyle())
                }
                Button(tr("Forget all")) {
                    timings.forgetAll()
                    controller.forgetSongTiming()
                }
                .buttonStyle(PillButtonStyle())
                .disabled(timings.count == 0)
            }
        }
    }
}

// MARK: - Hotkeys

private struct HotKeysPage: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        SettingsPage(tr("Hotkeys"), tr("Command shortcuts that work in any app.")) {
            SettingsSection(tr("Where they work"), footnote: tr("A global shortcut replaces the same shortcut in the app in front, such as ⌘R in a browser. Limit them to your music app and LyricBar to leave your other apps alone.")) {
                ToggleRow(title: tr("Enable global hotkeys"), isOn: $store.prefs.hotKeysEnabled)
                ToggleRow(
                    title: String(format: tr("Only when %@ or LyricBar is in front"), store.prefs.musicApp.displayName),
                    detail: tr("Leaves ⌘R, ⌘T, ⌘L and the like working in your other apps."),
                    isOn: $store.prefs.hotKeysOnlyWithSpotify
                )
                .opacity(store.prefs.hotKeysEnabled ? 1 : 0.4)
                .disabled(!store.prefs.hotKeysEnabled)
            }

            SettingsSection(tr("Shortcuts"), footnote: tr("Click a shortcut, then press the new combination. It needs ⌘, ⌃ or ⌥. Esc cancels.")) {
                ForEach(HotKeyAction.allCases) { action in
                    HotKeyRow(action: action, store: store)
                        .opacity(store.prefs.hotKeysEnabled ? 1 : 0.4)
                        .disabled(!store.prefs.hotKeysEnabled)
                }
            }
        }
    }
}

private struct HotKeyRow: View {
    let action: HotKeyAction
    @ObservedObject var store: PreferencesStore
    @ObservedObject private var center = HotKeyCenter.shared
    @State private var recording = false
    @State private var monitor: Any?
    /// Why the last key press was refused, shown in place of the description.
    @State private var refusal: String?

    private var detail: String {
        if let refusal { return refusal }
        if center.unavailable.contains(action) {
            return tr("Another app already uses this shortcut. Pick a different one.")
        }
        return action.detail(for: store.prefs.hotKey(for: action))
    }

    var body: some View {
        Row(action.title, detail: detail) {
            HStack(spacing: 10) {
                Button {
                    recording ? stopRecording() : startRecording()
                } label: {
                    Keycap(text: recording ? tr("Press keys…") : store.prefs.hotKey(for: action).display, active: recording)
                }
                .buttonStyle(.plain)

                Button(tr("Reset")) {
                    store.prefs.hotKeys.removeValue(forKey: action.rawValue)
                }
                .buttonStyle(PillButtonStyle())
                .disabled(store.prefs.hotKeys[action.rawValue] == nil)
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        recording = true
        refusal = nil
        // Otherwise a combination that is already a hotkey would run its action instead.
        HotKeyCenter.shared.setSuspended(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {   // Esc
                stopRecording()
                return nil
            }
            let modifiers = HotKeyBinding.carbonModifiers(from: event.modifierFlags)
            let binding = HotKeyBinding(
                keyCode: UInt32(event.keyCode),
                modifiers: modifiers,
                label: HotKeyBinding.label(for: event)
            )
            if !binding.hasRealModifier {
                NSSound.beep()
                refusal = tr("Hold ⌘, ⌃ or ⌥ while you press the key.")
                return nil
            }
            if let other = HotKeyAction.allCases.first(where: {
                $0 != action
                    && store.prefs.hotKey(for: $0).keyCode == binding.keyCode
                    && store.prefs.hotKey(for: $0).modifiers == binding.modifiers
            }) {
                NSSound.beep()
                refusal = String(format: tr("%@ is already used for “%@”."), binding.display, other.title)
                return nil
            }
            store.prefs.hotKeys[action.rawValue] = binding
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { HotKeyCenter.shared.setSuspended(false) }
        recording = false
        refusal = nil
    }
}

// MARK: - About

private struct AboutPage: View {
    var copyDiagnostics: () -> Void
    var showWelcome: () -> Void
    var reportProblem: () -> Void
    @State private var copied = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            BrandMark(size: 104)
            Text("LyricBar")
                .font(UI.title(32))
                .tracking(-0.4)
                .foregroundStyle(UI.textPrimary)
                .padding(.top, 18)
            Text(String(format: tr("Version %@"), version))
                .font(.system(size: 12.5))
                .foregroundStyle(UI.textTertiary)
                .padding(.top, 2)
            UpdateRow()
                .padding(.top, 14)
            Text(tr("Synced lyrics for Spotify, Apple Music and YouTube, on your desktop."))
                .font(.system(size: 13.5))
                .foregroundStyle(UI.textSecondary)
                .padding(.top, 14)
            MadeByLink(size: 12.5)
                .padding(.top, 8)

            HStack(spacing: 10) {
                Button("GitHub") { open("https://github.com/ethanyen-nthu/LyricBar") }
                    .buttonStyle(PillButtonStyle())
                Button(tr("Report a problem")) { reportProblem() }
                    .buttonStyle(PillButtonStyle())
                Button("LRCLIB") { open("https://lrclib.net") }
                    .buttonStyle(PillButtonStyle())
            }
            .padding(.top, 22)

            HStack(spacing: 10) {
                Button(tr("Welcome guide")) { showWelcome() }
                    .buttonStyle(PillButtonStyle())
                Button(copied ? tr("Copied. Paste it into your message") : tr("Copy diagnostics")) {
                    copyDiagnostics()
                    copied = true
                }
                .buttonStyle(PillButtonStyle())
            }
            .padding(.top, 10)

            Text(tr("Lyrics come from LRCLIB, a community database, and belong to their rights holders. LyricBar is free software under the GNU GPL v3 and isn't affiliated with Spotify or Apple."))
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textTertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .padding(.top, 26)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}

/// Update status and the button that goes with it.
private struct UpdateRow: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        VStack(spacing: 8) {
            if !updater.canUpdate {
                Text(tr("Updates are available in the released app."))
                    .font(.system(size: 12))
                    .foregroundStyle(UI.textTertiary)
            } else {
                switch updater.state {
                case .idle:
                    Button(tr("Check for updates")) { Task { await updater.check(userInitiated: true) } }
                        .buttonStyle(PillButtonStyle())
                case .checking:
                    status(tr("Checking…"), busy: true)
                case .upToDate:
                    Text(tr("You're up to date"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(UI.ok)
                    Button(tr("Check again")) { Task { await updater.check(userInitiated: true) } }
                        .buttonStyle(PillButtonStyle())
                case .available(let version):
                    Text(String(format: tr("LyricBar %@ is available"), version))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(UI.textPrimary)
                    Button(tr("Update and restart")) { Task { await updater.installUpdate() } }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                case .downloading:
                    status(tr("Downloading…"), busy: true)
                case .installing:
                    status(tr("Installing. LyricBar will restart."), busy: true)
                case .failed(let message):
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(UI.warn)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                    HStack(spacing: 10) {
                        Button(tr("Try again")) { Task { await updater.check(userInitiated: true) } }
                            .buttonStyle(PillButtonStyle())
                        Button(tr("Open download page")) {
                            if let url = URL(string: "https://github.com/ethanyen-nthu/LyricBar/releases/latest") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
            }
        }
    }

    private func status(_ text: String, busy: Bool) -> some View {
        HStack(spacing: 8) {
            if busy { ProgressView().controlSize(.small) }
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(UI.textSecondary)
        }
    }
}
