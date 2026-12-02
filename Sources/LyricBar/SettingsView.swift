import AppKit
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
    }

    @ViewBuilder
    private var page: some View {
        switch router.tab {
        case .general: GeneralPage(store: store, controller: controller)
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

    var body: some View {
        SettingsPage("General", "Where lyrics appear, and when.") {
            if controller.accessMissing && controller.spotifyRunning {
                AccessBanner(controller: controller)
            }

            SettingsSection("Display") {
                ToggleRow(title: "Floating lyrics", detail: "A window that stays above your other apps.", isOn: $store.prefs.showOverlay)
                ToggleRow(title: "Current line in the menu bar", detail: "Shows the line being sung next to the icon.", isOn: $store.prefs.showMenuBarLyrics)
                if store.prefs.showMenuBarLyrics {
                    StepperRow(title: "Menu bar length", value: $store.prefs.menuBarMaxChars, range: 15...100, step: 5, unit: " characters")
                }
                ToggleRow(title: "Over full-screen apps", detail: "Keep the lyrics visible in full-screen windows.", isOn: $store.prefs.showOverFullscreen)
            }

            SettingsSection("Top bar") {
                ToggleRow(
                    title: "Lyrics in the top bar",
                    detail: "Lyrics across the top of the screen, in the space full-screen apps leave empty.",
                    isOn: $store.prefs.showTopBar
                )
                if store.prefs.showTopBar {
                    ToggleRow(
                        title: "Only when the menu bar is hidden",
                        detail: "Turn off to show it over the menu bar all the time.",
                        isOn: $store.prefs.topBarOnlyWhenMenuBarHidden
                    )
                    ToggleRow(
                        title: "Step aside when I point at the top",
                        detail: "Hides the lyrics so the menu bar can slide down.",
                        isOn: $store.prefs.topBarHideOnHover
                    )
                    ToggleRow(
                        title: "Show the next line",
                        detail: "On a Mac with a notch it goes on the other side of the notch, so the two lines read across it.",
                        isOn: $store.prefs.topBarShowNext
                    )
                    if store.prefs.topBarShowNext {
                        ToggleRow(
                            title: "Keep each line on its side",
                            detail: "Lines stay where they are and only the white highlight swings left and right, so your eyes don't have to find a new line.",
                            isOn: $store.prefs.topBarAlternate
                        )
                    }
                    ToggleRow(
                        title: "Hide the floating lyrics while it shows",
                        detail: "So the same lyrics don't appear twice. They come back when the top bar is hidden.",
                        isOn: $store.prefs.topBarHidesOverlay
                    )
                    ToggleRow(
                        title: "Solid bar across the top",
                        detail: "Pure black by default, so it blends with the notch.",
                        isOn: $store.prefs.topBarShowBackground
                    )
                    if store.prefs.topBarShowBackground {
                        ColorRow(title: "Bar color", selection: store.colorBinding(\.topBarBackgroundColor))
                    }
                    ColorRow(title: "Current line", selection: store.colorBinding(\.topBarTextColor), opacity: false)
                    if store.prefs.topBarShowNext {
                        ColorRow(title: "Next line", selection: store.colorBinding(\.topBarNextColor))
                    }
                    Row("Colors") {
                        Button("Reset to black and white") {
                            store.prefs.topBarBackgroundColor = RGBAColor(hex: 0x000000)
                            store.prefs.topBarTextColor = RGBAColor(hex: 0xFFFFFF)
                            store.prefs.topBarNextColor = RGBAColor(hex: 0xFFFFFF, alpha: 0.45)
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                    StepperRow(title: "Text size", value: $store.prefs.topBarFontSize, range: 11...28, unit: " pt")
                }
            }

            SettingsSection("Visibility") {
                ToggleRow(title: "Hide when paused", isOn: $store.prefs.hideWhenPaused)
                ToggleRow(title: "Hide when a song has no lyrics", isOn: $store.prefs.hideWhenNoLyrics)
            }

            SettingsSection("Try it") {
                ToggleRow(
                    title: "Show demo lyrics",
                    detail: "Test the look and position without playing a song. Drag the window to place it. Turns off when you close Settings.",
                    isOn: Binding(get: { controller.demoMode }, set: { controller.setDemo($0) })
                )
            }

            SettingsSection("Startup") {
                LaunchAtLoginRow()
                ToggleRow(
                    title: "Show LyricBar in the Dock",
                    detail: "Makes it easy to find. Click its Dock icon to open Settings.",
                    isOn: $store.prefs.showInDock
                )
                ToggleRow(
                    title: "Check for updates automatically",
                    detail: "Looks at this project's GitHub releases about once a day. Nothing else is sent.",
                    isOn: $store.prefs.checkForUpdates
                )
            }
        }
    }
}

private struct AccessBanner: View {
    @ObservedObject var controller: LyricsController

    private var copy: (title: String, detail: String, button: String) {
        switch controller.access {
        case .waiting:
            return ("Waiting for your OK",
                    "macOS is asking whether LyricBar may control Spotify. Click OK on that prompt. If you don't see it, open the settings pane below.",
                    "Open Settings")
        case .notAsked:
            return ("LyricBar needs your OK to read Spotify",
                    "macOS will ask once. Click OK on the prompt that appears.",
                    "Allow Access")
        default:
            return ("LyricBar can't read Spotify yet",
                    "Allow it under Privacy & Security, Automation. Without it, timing is less exact and seeking and album art don't work.",
                    "Open Settings")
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
            title: "Open at login",
            detail: error ?? "Start LyricBar in the menu bar when you log in.",
            isOn: Binding(
                get: { enabled },
                set: { newValue in
                    do {
                        try LaunchAtLogin.set(newValue)
                        error = nil
                    } catch {
                        self.error = "Couldn't change this. Move LyricBar to your Applications folder and try again."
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
    private static let fontOptions: [(value: String, title: String)] =
        [(value: "System", title: "System")] + NSFontManager.shared.availableFontFamilies.map { (value: $0, title: $0) }

    var body: some View {
        SettingsPage("Appearance", "How the floating lyrics look.") {
            PreviewStage(store: store)

            SettingsSection("Theme", card: false) {
                HStack(spacing: 10) {
                    ForEach(LyricTheme.all) { theme in
                        ThemeTile(theme: theme, selected: theme.matches(store.prefs)) {
                            theme.apply(to: &store.prefs)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            SettingsSection("Type") {
                Row("Font") {
                    MenuPicker(selection: $store.prefs.fontFamily, options: Self.fontOptions, width: 200)
                }
                if store.prefs.fontFamily == "System" {
                    Row("Style") {
                        SegmentedPicker(
                            selection: $store.prefs.fontDesign,
                            options: FontDesignChoice.allCases.map { (value: $0, title: $0.title) }
                        )
                    }
                }
                Row("Weight") {
                    MenuPicker(
                        selection: $store.prefs.fontWeight,
                        options: FontWeightChoice.allCases.map { (value: $0, title: $0.title) },
                        width: 140
                    )
                }
                SliderRow(title: "Size", value: $store.prefs.fontSize, range: 14...72, suffix: " pt")
                Row("Alignment") {
                    SegmentedPicker(
                        selection: $store.prefs.textAlign,
                        options: TextAlignChoice.allCases.map { (value: $0, title: $0.title) }
                    )
                }
                SliderRow(title: "Other lines", detail: "Size relative to the current line.", value: $store.prefs.inactiveScale, range: 0.5...1.0, step: 0.01, suffix: "%", scaled: true)
                SliderRow(title: "Line spacing", value: $store.prefs.lineSpacing, range: 0...30)
            }

            SettingsSection("Color") {
                ColorRow(title: "Current line", selection: store.colorBinding(\.activeColor))
                ColorRow(title: "Other lines", selection: store.colorBinding(\.inactiveColor))
            }

            SettingsSection(
                "Window",
                footnote: store.prefs.backgroundMode == .transparent
                    ? "Only the text shows. The text shadow keeps it readable on any wallpaper."
                    : nil
            ) {
                Row("Background") {
                    SegmentedPicker(
                        selection: $store.prefs.backgroundMode,
                        options: BackgroundMode.allCases.map { (value: $0, title: $0.title) }
                    )
                }
                if store.prefs.backgroundMode != .transparent {
                    ColorRow(title: "Background color", selection: store.colorBinding(\.backgroundColor), opacity: false)
                    SliderRow(title: "Background opacity", value: $store.prefs.backgroundOpacity, range: 0...1, step: 0.01, suffix: "%", scaled: true)
                    SliderRow(title: "Corner radius", value: $store.prefs.cornerRadius, range: 0...50)
                    ToggleRow(title: "Edge highlight", detail: "A thin light edge around the window.", isOn: $store.prefs.showBorder)
                    if store.prefs.showBorder {
                        ColorRow(title: "Edge color", selection: store.colorBinding(\.borderColor))
                    }
                }
                SliderRow(title: "Padding", value: $store.prefs.padding, range: 0...50)
                SliderRow(title: "Window opacity", value: $store.prefs.overlayOpacity, range: 0.2...1, step: 0.01, suffix: "%", scaled: true)
            }

            SettingsSection("Effects") {
                ToggleRow(title: "Text shadow", isOn: $store.prefs.textShadow)
                ToggleRow(title: "Soft fade at top and bottom", isOn: $store.prefs.edgeFade)
                ToggleRow(title: "Album art", isOn: $store.prefs.showAlbumArt)
                ToggleRow(title: "Song title and artist", isOn: $store.prefs.showTrackHeader)
            }

            HStack {
                Button("Reset appearance") { store.resetAppearance() }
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
        SettingsPage("Position", "Where the floating lyrics sit on your screen.") {
            SettingsSection("Edit on screen", footnote: "Settings closes while you edit. Press Done or Esc to finish.") {
                Row("Drag and resize", detail: "Move the lyrics, pull the edges to resize them, and change the background, all on your screen.") {
                    Button("Edit layout") { editLayout() }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                }
            }

            SettingsSection("Placement", footnote: "You can also drag the lyrics window anywhere while it's unlocked.") {
                HStack(alignment: .center, spacing: 26) {
                    ScreenPicker(store: store)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.prefs.anchor.title)
                            .font(.system(size: 15, weight: .semibold, design: .serif))
                            .foregroundStyle(UI.textPrimary)
                        Text(store.prefs.anchor == .custom
                             ? "You moved the window by hand. Click a spot on the screen to snap it back."
                             : "Click anywhere on the screen to move the lyrics there.")
                            .font(.system(size: 12))
                            .foregroundStyle(UI.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(UI.surface)

                SliderRow(title: "Distance from edge", value: $store.prefs.margin, range: 0...300, step: 5, suffix: " px")
                    .opacity(store.prefs.anchor == .custom ? 0.4 : 1)
                    .disabled(store.prefs.anchor == .custom)
            }

            SettingsSection("Size") {
                SliderRow(title: "Width", value: $store.prefs.overlayWidth, range: 280...1600, step: 10, suffix: " px")
                SliderRow(title: "Height", value: $store.prefs.overlayHeight, range: 60...500, step: 5, suffix: " px")
            }

            SettingsSection("Display") {
                Row("Show on") {
                    MenuPicker(
                        selection: $store.prefs.displayName,
                        options: [(value: "", title: "Main display")] + screenNames.map { (value: $0, title: $0) },
                        width: 200
                    )
                }
            }

            SettingsSection("Interaction", footnote: "Click-through turns dragging off. Use the menu bar icon or its hotkey to turn it back on.") {
                ToggleRow(title: "Lock position", detail: "Stop the window from being dragged.", isOn: $store.prefs.lockPosition)
                ToggleRow(title: "Click-through", detail: "Mouse clicks pass through the lyrics to the app underneath.", isOn: $store.prefs.clickThrough)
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
        SettingsPage("Lyrics", "Timing, language and where lyrics come from.") {
            SettingsSection("Timing", footnote: "Positive shows lyrics later, negative earlier. The hotkeys and menu fine-tune a single song on top of this.") {
                SliderRow(title: "Offset for all songs", value: $store.prefs.globalOffset, range: -5...5, step: 0.1, format: "%+.1f", suffix: " s")
                if controller.currentTrackOffset != 0 {
                    Row("This song") {
                        HStack(spacing: 12) {
                            Text(String(format: "%+.1f s", controller.currentTrackOffset))
                                .font(.system(size: 12.5))
                                .monospacedDigit()
                                .foregroundStyle(UI.textSecondary)
                            Button("Reset") { controller.resetTrackOffset() }
                                .buttonStyle(PillButtonStyle())
                        }
                    }
                }
            }

            SettingsSection("Lines shown") {
                StepperRow(title: "Previous lines", value: $store.prefs.linesBefore, range: 0...4)
                StepperRow(title: "Upcoming lines", value: $store.prefs.linesAfter, range: 0...4)
                ToggleRow(title: "Show ♪ in instrumental breaks", isOn: $store.prefs.showNoteForGaps)
            }

            SettingsSection("Language", footnote: "Transliterates Japanese, Chinese, Korean, Cyrillic and other scripts on your Mac. Translation isn't included yet.") {
                ToggleRow(title: "Romanization", detail: "Show a Latin-alphabet line under non-Latin lyrics.", isOn: $store.prefs.showRomanization)
            }

            SettingsSection("Sources", footnote: "Lyrics come from LRCLIB. Unsynced lyrics are spread evenly across the song, so their timing is only approximate.") {
                ToggleRow(title: "Use unsynced lyrics as a fallback", isOn: $store.prefs.fallbackUnsynced)
                Row("Wrong lyrics?", detail: "Search LRCLIB and pick the right match for this song.") {
                    Button("Find lyrics…", action: openSearch)
                        .buttonStyle(PillButtonStyle())
                        .disabled(controller.snapshot == nil || controller.demoMode)
                }
                Row("Lyrics cache") {
                    Button(cacheCleared ? "Cleared" : "Clear cache") {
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
        SettingsPage("Hotkeys", "Global shortcuts that work in any app.") {
            SettingsSection("Shortcuts", footnote: "Click a shortcut, then press the new combination. It needs at least one modifier key. Esc cancels.") {
                ToggleRow(title: "Enable global hotkeys", isOn: $store.prefs.hotKeysEnabled)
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
                    Keycap(text: recording ? "Press keys…" : store.prefs.hotKey(for: action).display, active: recording)
                }
                .buttonStyle(.plain)

                Button("Reset") {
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
            Text("Version \(version)")
                .font(.system(size: 12.5))
                .foregroundStyle(UI.textTertiary)
                .padding(.top, 2)
            UpdateRow()
                .padding(.top, 14)
            Text("Synced Spotify lyrics, floating on your desktop.")
                .font(.system(size: 13.5))
                .foregroundStyle(UI.textSecondary)
                .padding(.top, 14)

            HStack(spacing: 10) {
                Button("GitHub") { open("https://github.com/ethanyen-nthu/LyricBar") }
                    .buttonStyle(PillButtonStyle())
                Button("Report an issue") { open("https://github.com/ethanyen-nthu/LyricBar/issues") }
                    .buttonStyle(PillButtonStyle())
                Button("LRCLIB") { open("https://lrclib.net") }
                    .buttonStyle(PillButtonStyle())
            }
            .padding(.top, 22)

            Button("Welcome guide") { showWelcome() }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 10)

            Button(copied ? "Copied. Paste it into your message" : "Copy diagnostics") {
                copyDiagnostics()
                copied = true
            }
            .buttonStyle(PillButtonStyle())
            .padding(.top, 10)

            Text("Lyrics come from LRCLIB, a community database, and belong to their rights holders. LyricBar is MIT licensed and isn't affiliated with Spotify.")
                .font(.system(size: 11.5))
                .foregroundStyle(UI.textTertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .padding(.top, 26)
            MadeByLink()
                .padding(.top, 14)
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
                Text("Updates are available in the released app.")
                    .font(.system(size: 12))
                    .foregroundStyle(UI.textTertiary)
            } else {
                switch updater.state {
                case .idle:
                    Button("Check for updates") { Task { await updater.check(userInitiated: true) } }
                        .buttonStyle(PillButtonStyle())
                case .checking:
                    status("Checking…", busy: true)
                case .upToDate:
                    Text("You're up to date")
                        .font(.system(size: 12.5))
                        .foregroundStyle(UI.ok)
                    Button("Check again") { Task { await updater.check(userInitiated: true) } }
                        .buttonStyle(PillButtonStyle())
                case .available(let version):
                    Text("LyricBar \(version) is available")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(UI.textPrimary)
                    Button("Update and restart") { Task { await updater.installUpdate() } }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                case .downloading:
                    status("Downloading…", busy: true)
                case .installing:
                    status("Installing. LyricBar will restart.", busy: true)
                case .failed(let message):
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(UI.warn)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                    HStack(spacing: 10) {
                        Button("Try again") { Task { await updater.check(userInitiated: true) } }
                            .buttonStyle(PillButtonStyle())
                        Button("Open download page") {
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
