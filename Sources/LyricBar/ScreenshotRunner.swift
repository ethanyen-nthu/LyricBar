// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import SwiftUI
import LyricBarCore

/// Renders the real settings and overlay views to PNG files, then quits.
/// Started with `LyricBar --screenshots <folder>`; not reachable from the UI.
@MainActor
final class ScreenshotRunner {
    let app: AppDelegate
    let folder: URL

    init(app: AppDelegate, folder: URL) {
        self.app = app
        self.folder = folder
    }

    func run() async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = app.store
        let controller = app.controller
        let router = SettingsRouter.shared

        AuxWindow.simulateWallpaper = true
        controller.setDemo(true)
        store.prefs.showOverlay = true
        await settle(1.0)

        // The floating window in each theme.
        for theme in LyricTheme.all {
            theme.apply(to: &store.prefs)
            await settle(0.6)
            if let window = app.overlay?.window { snapshot(window, name: "overlay-\(theme.id)") }
        }
        LyricTheme.noir.apply(to: &store.prefs)

        // The welcome window.
        let welcome = AuxWindow(title: "Welcome to LyricBar", size: CGSize(width: 560, height: 810)) {
            WelcomeView(store: store, openSettings: {}, close: {})
        }
        welcome.show()
        await settle(0.8)
        if let w = welcome.nsWindow { snapshot(w, name: "welcome") }
        welcome.close()

        // The full-screen lyrics in each look, and the frames of the README's demo.
        renderFullScreen()

        // Settings at the size people see, and tall enough to show a whole page. The top bar
        // is on while these are taken, so its options show.
        store.prefs.showTopBar = true
        // The lock-screen page only shows its options with the lyrics in the middle switched on.
        store.prefs.lockScreenMiddle = true
        // The Sound page with both effects on, and the Current song page with a cover.
        store.prefs.audioEffects.equalizerOn = true
        store.prefs.audioEffects.gains = EQPreset.rock.gains
        store.prefs.audioEffects.eightDOn = true
        controller.setArtworkForTesting(Self.panelCover())
        for (suffix, height) in [("", CGFloat(700)), ("-folded", CGFloat(1500)), ("-tall", CGFloat(1500))] {
            // The page as people first see it (groups folded, tall enough to show it all), then every option at once.
            SettingsDisclosure.openAll = suffix == "-tall"
            let window = AuxWindow(title: "LyricBar Settings", size: CGSize(width: 840, height: height)) {
                SettingsView(store: store, controller: controller, router: router)
            }
            window.show()
            for tab in SettingsTab.allCases {
                router.tab = tab
                await settle(0.7)
                if let w = window.nsWindow { snapshot(w, name: "settings-\(tab.rawValue)\(suffix)") }
            }
            if suffix.isEmpty {
                router.query = "font"
                await settle(0.6)
                if let w = window.nsWindow { snapshot(w, name: "settings-search") }
                if let item = SettingsIndex.search("reverb").first { router.reveal(item) }
                await settle(0.95)
                if let w = window.nsWindow { snapshot(w, name: "settings-search-found") }
                await settle(1.5)
            }
            window.close()
        }

        // The preview that is dragged to place the lyrics on the lock screen.
        let placer = LockPositionEditor(store: store)
        placer.begin()
        await settle(0.6)
        if let w = placer.window { snapshot(w, name: "lock-position-preview") }
        placer.close()

        // The same preview, set up another way: cover on the left, the line before, left-aligned, a colour.
        let lockLook = (
            store.prefs.lockScreenCoverPlace, store.prefs.lockScreenPrevious, store.prefs.lockScreenAlign, store.prefs.lockScreenColor,
            store.prefs.lockScreenWidth, store.prefs.lockScreenBlockHeight, store.prefs.lockScreenProgress, store.prefs.lockScreenSongBelow
        )
        store.prefs.lockScreenCoverPlace = .left
        store.prefs.lockScreenPrevious = true
        store.prefs.lockScreenAlign = .leading
        store.prefs.lockScreenColor = RGBAColor(hex: 0xFFD166)
        store.prefs.lockScreenWidth = 0.6
        store.prefs.lockScreenBlockHeight = 300
        store.prefs.lockScreenProgress = true
        store.prefs.lockScreenSongBelow = true
        placer.begin()
        await settle(0.6)
        if let w = placer.window { snapshot(w, name: "lock-position-preview-left") }
        placer.close()
        // Arranging the parts: the cover to the right, the song and the progress moved, outlined.
        store.prefs.lockScreenWidth = 0.85
        store.prefs.lockScreenLayout = LockBlockLayout()
            .moved(.cover, dx: 0.36, dy: 0)
            .moved(.lines, dx: -0.12, dy: 0)
            .moved(.song, dx: 0, dy: -0.28)
        placer.begin(arranging: true)
        await settle(0.6)
        if let w = placer.window { snapshot(w, name: "lock-position-arrange") }
        placer.close()
        store.prefs.lockScreenWidth = 0.6
        store.prefs.lockScreenLayout = LockBlockLayout()
        // The Lock screen page with that layout: its own small picture of the lock screen follows the choices.
        let lockPage = AuxWindow(title: "LyricBar Settings", size: CGSize(width: 840, height: 900)) {
            SettingsView(store: store, controller: controller, router: router)
        }
        lockPage.show()
        router.tab = .lockScreen
        await settle(0.8)
        if let w = lockPage.nsWindow { snapshot(w, name: "settings-lockScreen-left") }
        lockPage.close()
        store.prefs.lockScreenCoverPlace = lockLook.0
        store.prefs.lockScreenPrevious = lockLook.1
        store.prefs.lockScreenAlign = lockLook.2
        store.prefs.lockScreenColor = lockLook.3
        store.prefs.lockScreenWidth = lockLook.4
        store.prefs.lockScreenBlockHeight = lockLook.5
        store.prefs.lockScreenProgress = lockLook.6
        store.prefs.lockScreenSongBelow = lockLook.7

        // The option for YouTube and YouTube Music in the browser, switched on, with what it can say.
        store.prefs.youTubeEnabled = true
        let youTubeWindow = AuxWindow(title: "LyricBar Settings", size: CGSize(width: 840, height: 1500)) {
            SettingsView(store: store, controller: controller, router: router)
        }
        youTubeWindow.show()
        router.tab = .general
        for (name, status) in [
            ("following", BrowserVideoStatus.watching(browser: "Google Chrome", title: "Blinding Lights")),
            ("javascript", BrowserVideoStatus.needsJavaScript(browser: "Google Chrome")),
        ] {
            controller.browser.pinStatusForTesting(status)
            await settle(0.7)
            if let w = youTubeWindow.nsWindow { snapshot(w, name: "settings-general-youtube-\(name)") }
        }
        youTubeWindow.close()
        controller.browser.pinStatusForTesting(nil)
        store.prefs.youTubeEnabled = false

        // The Sound section only shows its sliders with Apple Music picked, so render that once.
        let savedMusicApp = store.prefs.musicApp
        store.prefs.musicApp = .appleMusic
        store.prefs.musicEQMode = "custom"
        store.prefs.musicEQBands = [6, 5, 3, 1, -1, 0, 2, 3, 4, 6]
        for language in [UILanguage.english, UILanguage.traditionalChinese] {
            store.prefs.language = language
            await settle(0.4)
            let window = AuxWindow(title: tr("LyricBar Settings"), size: CGSize(width: 840, height: 1700)) {
                SettingsView(store: store, controller: controller, router: router)
            }
            window.show()
            for tab in [SettingsTab.general, SettingsTab.sound] {
                router.tab = tab
                await settle(0.7)
                if let w = window.nsWindow { snapshot(w, name: "\(language.rawValue)-settings-\(tab.rawValue)-tall") }
            }
            window.close()
        }
        store.prefs.language = .english
        store.prefs.musicEQMode = "off"
        store.prefs.audioEffects = AudioEffectSettings()
        store.prefs.musicApp = savedMusicApp

        // The pitch card on a key, and the noise card with a sound picked.
        store.prefs.audioEffects.pitchOn = true
        store.prefs.audioEffects.pitchToKey = true
        store.prefs.audioEffects.pitchKey = 2
        store.prefs.audioEffects.blockNoiseOn = true
        store.prefs.audioEffects.background = .rain
        store.prefs.audioEffects.bassOn = true
        store.prefs.audioEffects.harmonyOn = true
        // Two saved sounds, the one in use changed since.
        store.prefs.soundProfiles.save(SoundLook.cinema.settings, as: "Movies")
        store.prefs.soundProfiles.save(SoundLook.party.settings, as: "Loud music")
        SoundEffects.shared.setSongKey(SongKey(tonic: 9, minor: true))
        for language in [UILanguage.english, UILanguage.traditionalChinese, UILanguage.japanese] {
            store.prefs.language = language
            await settle(0.4)
            let window = AuxWindow(title: tr("LyricBar Settings"), size: CGSize(width: 840, height: 2300)) {
                SettingsView(store: store, controller: controller, router: router)
            }
            window.show()
            router.tab = .sound
            await settle(0.7)
            if let w = window.nsWindow { snapshot(w, name: "\(language.rawValue)-settings-sound-key") }
            window.close()
        }
        SoundEffects.shared.setSongKey(nil)
        store.prefs.language = .english
        store.prefs.audioEffects = AudioEffectSettings()
        // A saved sound in use, for the pictures in the README.
        store.pickSoundProfile(store.prefs.soundProfiles.all[0].id)
        let profiles = AuxWindow(title: tr("LyricBar Settings"), size: CGSize(width: 840, height: 900)) {
            SettingsView(store: store, controller: controller, router: router)
        }
        profiles.show()
        router.tab = .sound
        await settle(0.7)
        if let w = profiles.nsWindow { snapshot(w, name: "settings-sound-profiles") }
        profiles.close()
        store.switchSoundOff()
        store.prefs.soundProfiles = SoundProfiles()

        // The top bar's word-by-word modes, in the live preview (a sample line that fills and restarts).
        for mode in [TopBarWordMode.highlight, TopBarWordMode.reveal] {
            store.prefs.topBarWordMode = mode
            let window = AuxWindow(title: "LyricBar Settings", size: CGSize(width: 840, height: 400)) {
                SettingsView(store: store, controller: controller, router: router)
            }
            window.show()
            router.tab = .topBar
            await settle(1.1)
            if let w = window.nsWindow { snapshot(w, name: "settings-topBar-\(mode.rawValue)") }
            window.close()
        }
        store.prefs.topBarWordMode = .off
        await island(store.prefs)

        // The interface in the other languages: every page in Traditional Chinese, a few in
        // Simplified Chinese, Japanese and Korean (to check that longer text still fits).
        for (language, tabs) in [(UILanguage.traditionalChinese, SettingsTab.allCases),
                                 (UILanguage.simplifiedChinese, [SettingsTab.general, SettingsTab.lyrics]),
                                 (UILanguage.japanese, [SettingsTab.general, SettingsTab.sound, SettingsTab.lyrics, SettingsTab.fullScreen, SettingsTab.topBar, SettingsTab.lockScreen]),
                                 (UILanguage.korean, [SettingsTab.general, SettingsTab.sound, SettingsTab.lyrics, SettingsTab.fullScreen, SettingsTab.topBar, SettingsTab.lockScreen])] {
            store.prefs.language = language
            await settle(0.4)
            let window = AuxWindow(title: tr("LyricBar Settings"), size: CGSize(width: 840, height: 1500)) {
                SettingsView(store: store, controller: controller, router: router)
            }
            window.show()
            for tab in tabs {
                router.tab = tab
                await settle(0.7)
                if let w = window.nsWindow { snapshot(w, name: "\(language.rawValue)-settings-\(tab.rawValue)-tall") }
            }
            window.close()
            if language == .traditionalChinese {
                let welcome = AuxWindow(title: tr("Welcome to LyricBar"), size: CGSize(width: 560, height: 810)) {
                    WelcomeView(store: store, openSettings: {}, close: {})
                }
                welcome.show()
                await settle(0.8)
                if let w = welcome.nsWindow { snapshot(w, name: "\(language.rawValue)-welcome") }
                welcome.close()
            }
        }
        store.prefs.language = .english
        await settle(0.4)

        let accents = AccentPalette.presets

        // The pages the README shows, in windows sized to fit the page instead of cropped.
        let docPages: [(name: String, language: UILanguage, appearance: UIAppearanceChoice, accent: RGBAColor, tab: SettingsTab, height: CGFloat)] = [
            ("doc-general", .english, .dark, AccentPalette.mono, .general, 1150),
            ("doc-general-zh-hant", .traditionalChinese, .dark, AccentPalette.mono, .general, 1150),
            ("doc-app-dark", .english, .dark, accents[2].color, .app, 770),
            ("doc-app-light", .english, .light, accents[1].color, .app, 770),
        ]
        for page in docPages {
            store.prefs.language = page.language
            store.prefs.uiAppearance = page.appearance
            store.prefs.accent = page.accent
            await settle(0.5)
            let window = AuxWindow(title: tr("LyricBar Settings"), size: CGSize(width: 840, height: page.height)) {
                SettingsView(store: store, controller: controller, router: router)
            }
            window.show()
            router.tab = page.tab
            await settle(0.7)
            if let w = window.nsWindow { snapshot(w, name: page.name) }
            window.close()
        }
        store.prefs.language = .english
        store.prefs.uiAppearance = .dark
        store.prefs.accent = AccentPalette.mono
        await settle(0.4)

        // Light mode and other accent colors, to check that both read well.
        let variants: [(name: String, appearance: UIAppearanceChoice, accent: RGBAColor, tabs: [SettingsTab])] = [
            ("light", .light, AccentPalette.mono, SettingsTab.allCases),
            ("light-blue", .light, accents[1].color, [.general, .app]),
            ("dark-violet", .dark, accents[2].color, [.general, .app]),
        ]
        for variant in variants {
            store.prefs.uiAppearance = variant.appearance
            store.prefs.accent = variant.accent
            await settle(0.5)
            let window = AuxWindow(title: "LyricBar Settings", size: CGSize(width: 840, height: 1100)) {
                SettingsView(store: store, controller: controller, router: router)
            }
            window.show()
            for tab in variant.tabs {
                router.tab = tab
                await settle(0.7)
                if let w = window.nsWindow { snapshot(w, name: "\(variant.name)-settings-\(tab.rawValue)") }
            }
            window.close()
            if variant.name == "light" {
                let welcome = AuxWindow(title: "Welcome to LyricBar", size: CGSize(width: 560, height: 810)) {
                    WelcomeView(store: store, openSettings: {}, close: {})
                }
                welcome.show()
                await settle(0.8)
                if let w = welcome.nsWindow { snapshot(w, name: "light-welcome") }
                welcome.close()
                let search = AuxWindow(title: "Find Lyrics", size: CGSize(width: 600, height: 500)) {
                    LyricSearchView(controller: controller, onClose: {})
                }
                search.show()
                await settle(0.7)
                if let w = search.nsWindow { snapshot(w, name: "light-search") }
                search.close()
            }
        }
        store.prefs.uiAppearance = .dark
        store.prefs.accent = AccentPalette.mono
        await settle(0.4)
        store.prefs.showTopBar = false

        // The appearance page with each theme applied.
        let themed = AuxWindow(title: "LyricBar Settings", size: CGSize(width: 840, height: 640)) {
            SettingsView(store: store, controller: controller, router: router)
        }
        themed.show()
        router.tab = .floating
        for theme in LyricTheme.all {
            theme.apply(to: &store.prefs)
            await settle(0.7)
            if let w = themed.nsWindow { snapshot(w, name: "theme-\(theme.id)") }
        }
        themed.close()

        // Edit-layout mode: outline, handles and the palette, solid then transparent.
        for mode in [BackgroundMode.frosted, BackgroundMode.transparent] {
            store.prefs.backgroundMode = mode
            app.layoutEditor.begin()
            await settle(1.0)
            if let w = app.overlay?.window { snapshot(w, name: "edit-overlay-\(mode.rawValue)") }
            if let w = app.overlay?.paletteWindow { snapshot(w, name: "edit-palette-\(mode.rawValue)") }
            app.layoutEditor.end()
            await settle(0.6)
        }
        store.prefs.backgroundMode = .solid

        // The overlay's hint when Spotify isn't running.
        controller.setDemo(false)
        await settle(0.8)
        if let w = app.overlay?.window { snapshot(w, name: "overlay-hint") }

        // Lyric search, empty.
        let search = AuxWindow(title: "Find Lyrics", size: CGSize(width: 600, height: 500)) {
            LyricSearchView(controller: controller, onClose: {})
        }
        search.show()
        await settle(0.7)
        if let w = search.nsWindow { snapshot(w, name: "search") }
        search.close()

        await renderPanel()

        print("screenshots written to \(folder.path)")
        NSApp.terminate(nil)
    }

    func settle(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func snapshot(_ window: NSWindow, name: String) {
        guard let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            print("could not snapshot \(name)")
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        do {
            try data.write(to: folder.appendingPathComponent(name + ".png"))
            print("wrote \(name).png")
        } catch {
            print("failed \(name): \(error.localizedDescription)")
        }
    }

    /// The island on a menu bar with a notch: a line, one changing into the next, a break, and a song without lyrics.
    private func island(_ prefs: Preferences) async {
        final class Step: ObservableObject { @Published var now = 1; @Published var quiet = false }
        struct Stage: View {
            @ObservedObject var step: Step
            let p: Preferences
            var body: some View {
                let texts = ["Salt on the rail, a city behind us", "Every light is a name I remember", "Hold the line, hold the line", "♪", "We are only passing through", "And nobody on the water knows how long the night will be"]
                let title = IslandPiece(id: -1, text: "Night Ferry", isLeft: true, isNow: true, isTitle: true)
                let lines = IslandPiece.around(step.now, texts: texts, isNote: { $0 == 3 }, title: title, takesTurns: true)
                let song = [title, IslandPiece(id: -2, text: "Lantern Hours", isLeft: false, isNow: false, isTitle: true)]
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(white: 0.42), Color(white: 0.3)], startPoint: .top, endPoint: .bottom)
                    IslandBar(p: p, pieces: step.quiet ? song : lines, metrics: TopBarMetrics(leftWidth: 507, gap: 186, hasNotch: true, height: 32), longest: texts[5],
                              progress: TopBarProgress(isPlaying: false, fraction: { 0.5 }),
                              wait: step.now == 3 && !step.quiet ? IslandWait(isPlaying: false, left: { 0.6 }) : nil)
                        .frame(height: 32)
                }
                .ignoresSafeArea()
            }
        }
        var p = prefs
        p.topBarWordMode = .highlight
        p.topBarFontSize = 14
        let step = Step()
        let window = NSWindow(contentRect: NSRect(x: 60, y: 300, width: 1200, height: 90), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = FlatHostingView(rootView: Stage(step: step, p: p))
        window.orderFrontRegardless()
        defer { window.close() }
        await settle(0.8)
        snapshot(window, name: "island-line")
        step.now = 2
        await settle(0.12)
        snapshot(window, name: "island-moving")
        await settle(0.9)
        step.now = 3
        await settle(1)
        snapshot(window, name: "island-break")
        step.now = 4
        await settle(1)
        snapshot(window, name: "island-long")
        step.quiet = true
        await settle(1)
        snapshot(window, name: "island-song")
    }
}
