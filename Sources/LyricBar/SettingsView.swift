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
            SettingsSidebar(router: router, controller: controller)
            Rectangle().fill(UI.line).frame(width: 1)
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UI.window)
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
        // Everything reads its text through tr(), so a new language needs a fresh view tree.
        .id(store.prefs.language)
    }

    @ViewBuilder
    private var page: some View {
        switch router.tab {
        case .general: GeneralPage(store: store, controller: controller, topBarOptionsOpen: router.topBarOptionsOpen)
        case .appearance: AppearancePage(store: store)
        case .position: PositionPage(store: store, editLayout: actions.editLayout)
        case .lyrics: LyricsPage(store: store, controller: controller, openSearch: actions.openSearch)
        case .hotkeys: HotKeysPage(store: store)
        case .about: AboutPage(copyDiagnostics: actions.copyDiagnostics, showWelcome: actions.showWelcome)
        }
    }
}

// MARK: - General

private struct GeneralPage: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    @State private var topBarOptionsOpen: Bool

    init(store: PreferencesStore, controller: LyricsController, topBarOptionsOpen: Bool = false) {
        self.store = store
        self.controller = controller
        _topBarOptionsOpen = State(initialValue: topBarOptionsOpen)
    }

    // What each way of showing lyrics is doing right now, in words.

    private var floatingStatus: (ModeState, String) {
        let p = store.prefs
        guard p.showOverlay else { return (.off, tr("Off")) }
        if p.showTopBar && p.topBarHidesOverlay && controller.topBarActive {
            return (.waiting, tr("Hidden while the top bar is showing"))
        }
        if controller.shouldShowOverlay(prefs: p) { return (.showing, tr("Showing now")) }
        guard let snapshot = controller.snapshot else { return (.waiting, tr("Waiting for a song in Spotify")) }
        if p.hideWhenPaused && !snapshot.isPlaying { return (.waiting, tr("Hidden while paused")) }
        return (.waiting, tr("Hidden: no lyrics for this song"))
    }

    private var menuBarStatus: (ModeState, String) {
        guard store.prefs.showMenuBarLyrics else { return (.off, tr("Off")) }
        return controller.currentText != nil ? (.showing, tr("Showing now")) : (.waiting, tr("Waiting for lyrics"))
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
        let menuBar = menuBarStatus
        let topBar = topBarStatus

        SettingsPage(tr("General"), tr("Where lyrics appear, and when.")) {
            if controller.accessMissing && controller.spotifyRunning {
                AccessBanner(controller: controller)
            }

            SettingsSection(tr("Where do you want lyrics?"), footnote: tr("Turn on as many as you like."), card: false) {
                VStack(spacing: 10) {
                    ModeCard(
                        kind: .floating,
                        title: tr("Floating window"),
                        detail: tr("A window that stays above your other apps. Drag it anywhere."),
                        state: floating.0, status: floating.1,
                        isOn: $store.prefs.showOverlay
                    )
                    ModeCard(
                        kind: .menuBar,
                        title: tr("Menu bar"),
                        detail: tr("The line being sung, next to the LyricBar icon."),
                        state: menuBar.0, status: menuBar.1,
                        isOn: $store.prefs.showMenuBarLyrics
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
                SettingsSection(tr("When both are on"), footnote: tr("So the same lyrics don't show twice. The window comes back when the top bar goes away.")) {
                    Row(tr("Floating window while the top bar shows")) {
                        SegmentedPicker(
                            selection: $store.prefs.topBarHidesOverlay,
                            options: [(value: true, title: tr("Hide")), (value: false, title: tr("Stay"))]
                        )
                    }
                }
            }

            if store.prefs.showOverlay {
                SettingsSection(tr("Floating window")) {
                    ToggleRow(
                        title: tr("Over full-screen apps"),
                        detail: tr("Keep the window visible when an app is full screen."),
                        isOn: $store.prefs.showOverFullscreen
                    )
                }
            }

            if store.prefs.showMenuBarLyrics {
                SettingsSection(tr("Menu bar")) {
                    StepperRow(title: tr("Length"), value: $store.prefs.menuBarMaxChars, range: 15...100, step: 5, unit: tr(" characters"))
                }
            }

            if store.prefs.showTopBar {
                SettingsSection(tr("Top bar")) {
                    DisclosureRow(
                        title: tr("Top bar options"),
                        detail: tr("When it shows, the next line, colors and text size."),
                        isOpen: $topBarOptionsOpen
                    )
                    if topBarOptionsOpen {
                        Row(tr("Show the top bar"), detail: tr("The menu bar hides in full-screen apps.")) {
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
                        ToggleRow(
                            title: tr("Show the next line"),
                            detail: tr("On a Mac with a notch it goes on the other side of the notch, so the two lines read across it."),
                            isOn: $store.prefs.topBarShowNext
                        )
                        if store.prefs.topBarShowNext {
                            ToggleRow(
                                title: tr("Keep each line on its side"),
                                detail: tr("Lines stay where they are and only the white highlight swings left and right, so your eyes don't have to find a new line."),
                                isOn: $store.prefs.topBarAlternate
                            )
                        }
                        ToggleRow(
                            title: tr("Solid bar across the top"),
                            detail: tr("Pure black by default, so it blends with the notch."),
                            isOn: $store.prefs.topBarShowBackground
                        )
                        if store.prefs.topBarShowBackground {
                            ColorRow(title: tr("Bar color"), selection: store.colorBinding(\.topBarBackgroundColor))
                        }
                        ColorRow(title: tr("Current line"), selection: store.colorBinding(\.topBarTextColor), opacity: false)
                        if store.prefs.topBarShowNext {
                            ColorRow(title: tr("Next line"), selection: store.colorBinding(\.topBarNextColor))
                        }
                        Row(tr("Colors")) {
                            Button(tr("Reset to black and white")) {
                                store.prefs.topBarBackgroundColor = RGBAColor(hex: 0x000000)
                                store.prefs.topBarTextColor = RGBAColor(hex: 0xFFFFFF)
                                store.prefs.topBarNextColor = RGBAColor(hex: 0xFFFFFF, alpha: 0.45)
                            }
                            .buttonStyle(PillButtonStyle())
                        }
                        StepperRow(title: tr("Text size"), value: $store.prefs.topBarFontSize, range: 11...28, unit: tr(" pt"))
                    }
                }
            }

            SettingsSection(tr("Visibility")) {
                ToggleRow(title: tr("Hide when paused"), isOn: $store.prefs.hideWhenPaused)
                ToggleRow(title: tr("Hide when a song has no lyrics"), isOn: $store.prefs.hideWhenNoLyrics)
            }

            SettingsSection(tr("Try it")) {
                ToggleRow(
                    title: tr("Show demo lyrics"),
                    detail: tr("Test the look and position without playing a song. Drag the window to place it. Turns off when you close Settings."),
                    isOn: Binding(get: { controller.demoMode }, set: { controller.setDemo($0) })
                )
            }

            SettingsSection(tr("Startup")) {
                LaunchAtLoginRow()
                ToggleRow(
                    title: tr("Show LyricBar in the Dock"),
                    detail: tr("Makes it easy to find. Click its Dock icon to open Settings."),
                    isOn: $store.prefs.showInDock
                )
                ToggleRow(
                    title: tr("Check for updates automatically"),
                    detail: tr("Looks at this project's GitHub releases about once a day. Nothing else is sent."),
                    isOn: $store.prefs.checkForUpdates
                )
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

private struct AccessBanner: View {
    @ObservedObject var controller: LyricsController

    private var copy: (title: String, detail: String, button: String) {
        switch controller.access {
        case .waiting:
            return (tr("Waiting for your OK"),
                    tr("macOS is asking whether LyricBar may control Spotify. Click OK on that prompt. If you don't see it, open the settings pane below."),
                    tr("Open Settings"))
        case .notAsked:
            return (tr("LyricBar needs your OK to read Spotify"),
                    tr("macOS will ask once. Click OK on the prompt that appears."),
                    tr("Allow Access"))
        default:
            return (tr("LyricBar can't read Spotify yet"),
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
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(UI.warn.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(UI.warn.opacity(0.35), lineWidth: 1))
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

// MARK: - Appearance

private struct AppearancePage: View {
    @ObservedObject var store: PreferencesStore
    private static let fontFamilies = NSFontManager.shared.availableFontFamilies
    private static var fontOptions: [(value: String, title: String)] {
        [(value: "System", title: tr("System"))] + fontFamilies.map { (value: $0, title: $0) }
    }

    var body: some View {
        SettingsPage(tr("Appearance"), tr("How the floating lyrics look.")) {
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

            SettingsSection(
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
                SliderRow(title: tr("Padding"), value: $store.prefs.padding, range: 0...50)
                SliderRow(title: tr("Window opacity"), value: $store.prefs.overlayOpacity, range: 0.2...1, step: 0.01, suffix: "%", scaled: true)
            }

            SettingsSection(tr("Effects")) {
                ToggleRow(title: tr("Text shadow"), isOn: $store.prefs.textShadow)
                ToggleRow(title: tr("Soft fade at top and bottom"), isOn: $store.prefs.edgeFade)
                ToggleRow(title: tr("Album art"), isOn: $store.prefs.showAlbumArt)
                ToggleRow(title: tr("Song title and artist"), isOn: $store.prefs.showTrackHeader)
            }

            HStack {
                Button(tr("Reset appearance")) { store.resetAppearance() }
                    .buttonStyle(PillButtonStyle())
                Spacer()
            }
        }
    }
}

// MARK: - Position

private struct PositionPage: View {
    @ObservedObject var store: PreferencesStore
    var editLayout: () -> Void

    private var screenNames: [String] { NSScreen.screens.map(\.localizedName) }

    var body: some View {
        SettingsPage(tr("Position"), tr("Where the floating lyrics sit on your screen.")) {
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
                            .font(.system(size: 15, weight: .semibold, design: .serif))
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
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(UI.surface)

                SliderRow(title: tr("Distance from edge"), value: $store.prefs.margin, range: 0...300, step: 5, suffix: " px")
                    .opacity(store.prefs.anchor == .custom ? 0.4 : 1)
                    .disabled(store.prefs.anchor == .custom)
            }

            SettingsSection(tr("Size")) {
                SliderRow(title: tr("Width"), value: $store.prefs.overlayWidth, range: 280...1600, step: 10, suffix: " px")
                SliderRow(title: tr("Height"), value: $store.prefs.overlayHeight, range: 60...500, step: 5, suffix: " px")
            }

            SettingsSection(tr("Display")) {
                Row(tr("Show on")) {
                    MenuPicker(
                        selection: $store.prefs.displayName,
                        options: [(value: "", title: tr("Main display"))] + screenNames.map { (value: $0, title: $0) },
                        width: 200
                    )
                }
            }

            SettingsSection(tr("Interaction"), footnote: tr("Click-through turns dragging off. Use the menu bar icon or its hotkey to turn it back on.")) {
                ToggleRow(title: tr("Lock position"), detail: tr("Stop the window from being dragged."), isOn: $store.prefs.lockPosition)
                ToggleRow(title: tr("Click-through"), detail: tr("Mouse clicks pass through the lyrics to the app underneath."), isOn: $store.prefs.clickThrough)
            }
        }
    }
}

// MARK: - Lyrics

private struct LyricsPage: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    var openSearch: () -> Void
    @State private var cacheCleared = false

    var body: some View {
        SettingsPage(tr("Lyrics"), tr("Timing, language and where lyrics come from.")) {
            SettingsSection(tr("Timing"), footnote: tr("Positive shows lyrics later, negative earlier. The hotkeys and menu fine-tune a single song on top of this.")) {
                SliderRow(title: tr("Offset for all songs"), value: $store.prefs.globalOffset, range: -5...5, step: 0.1, format: "%+.1f", suffix: " s")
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

            SettingsSection(tr("Lines shown")) {
                StepperRow(title: tr("Previous lines"), value: $store.prefs.linesBefore, range: 0...4)
                StepperRow(title: tr("Upcoming lines"), value: $store.prefs.linesAfter, range: 0...4)
                ToggleRow(title: tr("Show ♪ in instrumental breaks"), isOn: $store.prefs.showNoteForGaps)
            }

            SettingsSection(tr("Non-Latin lyrics"), footnote: tr("Transliterates Japanese, Chinese, Korean, Cyrillic and other scripts on your Mac. Translation isn't included yet.")) {
                ToggleRow(title: tr("Romanization"), detail: tr("Show a Latin-alphabet line under non-Latin lyrics."), isOn: $store.prefs.showRomanization)
            }

            SettingsSection(tr("Sources"), footnote: tr("Lyrics come from LRCLIB. Unsynced lyrics are spread evenly across the song, so their timing is only approximate.")) {
                ToggleRow(title: tr("Use unsynced lyrics as a fallback"), isOn: $store.prefs.fallbackUnsynced)
                Row(tr("Wrong lyrics?"), detail: tr("Search LRCLIB and pick the right match for this song.")) {
                    Button(tr("Find lyrics…"), action: openSearch)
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

// MARK: - Hotkeys

private struct HotKeysPage: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        SettingsPage(tr("Hotkeys"), tr("Global shortcuts that work in any app.")) {
            SettingsSection(tr("Shortcuts"), footnote: tr("Click a shortcut, then press the new combination. It needs at least one modifier key. Esc cancels.")) {
                ToggleRow(title: tr("Enable global hotkeys"), isOn: $store.prefs.hotKeysEnabled)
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
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Row(action.title) {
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
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {   // Esc
                stopRecording()
                return nil
            }
            let modifiers = HotKeyBinding.carbonModifiers(from: event.modifierFlags)
            if modifiers == 0 {
                NSSound.beep()
                return nil
            }
            store.prefs.hotKeys[action.rawValue] = HotKeyBinding(
                keyCode: UInt32(event.keyCode),
                modifiers: modifiers,
                label: HotKeyBinding.label(for: event)
            )
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

// MARK: - About

private struct AboutPage: View {
    var copyDiagnostics: () -> Void
    var showWelcome: () -> Void
    @State private var copied = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
            Text("LyricBar")
                .font(.system(size: 30, weight: .semibold, design: .serif))
                .foregroundStyle(UI.textPrimary)
                .padding(.top, 18)
            Text(String(format: tr("Version %@"), version))
                .font(.system(size: 12.5))
                .foregroundStyle(UI.textTertiary)
                .padding(.top, 2)
            UpdateRow()
                .padding(.top, 14)
            Text(tr("Synced Spotify lyrics, floating on your desktop."))
                .font(.system(size: 13.5))
                .foregroundStyle(UI.textSecondary)
                .padding(.top, 14)

            HStack(spacing: 10) {
                Button("GitHub") { open("https://github.com/ethanyen-nthu/LyricBar") }
                    .buttonStyle(PillButtonStyle())
                Button(tr("Report an issue")) { open("https://github.com/ethanyen-nthu/LyricBar/issues") }
                    .buttonStyle(PillButtonStyle())
                Button("LRCLIB") { open("https://lrclib.net") }
                    .buttonStyle(PillButtonStyle())
            }
            .padding(.top, 22)

            Button(tr("Welcome guide")) { showWelcome() }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 10)

            Button(copied ? tr("Copied. Paste it into your message") : tr("Copy diagnostics")) {
                copyDiagnostics()
                copied = true
            }
            .buttonStyle(PillButtonStyle())
            .padding(.top, 10)

            Text(tr("Lyrics come from LRCLIB, a community database, and belong to their rights holders. LyricBar is MIT licensed and isn't affiliated with Spotify."))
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
