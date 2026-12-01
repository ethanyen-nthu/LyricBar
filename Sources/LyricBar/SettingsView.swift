import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    var openSearch: () -> Void

    var body: some View {
        TabView {
            GeneralTab(store: store, controller: controller)
                .tabItem { Label("General", systemImage: "gearshape") }
            AppearanceTab(store: store)
                .tabItem { Label("Appearance", systemImage: "paintbrush") }
            PositionTab(store: store)
                .tabItem { Label("Position", systemImage: "rectangle.dashed") }
            LyricsTab(store: store, controller: controller, openSearch: openSearch)
                .tabItem { Label("Lyrics", systemImage: "text.quote") }
            HotKeysTab(store: store)
                .tabItem { Label("Hotkeys", systemImage: "command") }
            AboutTab()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 600, height: 620)
    }
}

// MARK: - Reusable rows

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var format: String = "%.0f"
    var suffix: String = ""

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range, step: step)
                    .frame(width: 210)
                Text(String(format: format, value) + suffix)
                    .monospacedDigit()
                    .frame(width: 64, alignment: .trailing)
            }
        }
    }
}

// MARK: - General

private struct GeneralTab: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?

    var body: some View {
        Form {
            Section("Where lyrics appear") {
                Toggle("Floating lyrics window", isOn: $store.prefs.showOverlay)
                Toggle("Current line in the menu bar", isOn: $store.prefs.showMenuBarLyrics)
                if store.prefs.showMenuBarLyrics {
                    Stepper("Max length: \(store.prefs.menuBarMaxChars) characters",
                            value: $store.prefs.menuBarMaxChars, in: 15...100, step: 5)
                }
                Toggle("Show over full-screen apps", isOn: $store.prefs.showOverFullscreen)
            }

            Section("Visibility") {
                Toggle("Hide when playback is paused", isOn: $store.prefs.hideWhenPaused)
                Toggle("Hide when a song has no lyrics", isOn: $store.prefs.hideWhenNoLyrics)
                Toggle("Preview with demo lyrics (while this window is open)", isOn: Binding(
                    get: { controller.demoMode },
                    set: { controller.setDemo($0) }
                ))
            }

            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { newValue in
                        do {
                            try LaunchAtLogin.set(newValue)
                            launchError = nil
                        } catch {
                            launchError = "Couldn't change this: \(error.localizedDescription). Try moving LyricBar to your Applications folder first."
                        }
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                ))
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Status") {
                LabeledContent("Spotify") {
                    Text(controller.spotifyRunning ? "Running" : "Not running")
                }
                if let snap = controller.snapshot, !controller.demoMode {
                    LabeledContent("Now playing") {
                        Text(snap.artist.isEmpty ? snap.title : "\(snap.title) — \(snap.artist)")
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                LabeledContent("Lyrics") { Text(controller.statusText) }
                if controller.automationDenied {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("LyricBar can't talk to Spotify yet. Allow it under Automation to get accurate timing, seeking and album art.")
                            .font(.callout)
                        Button("Open Automation Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Appearance

private struct AppearanceTab: View {
    @ObservedObject var store: PreferencesStore
    private static let families: [String] = NSFontManager.shared.availableFontFamilies

    var body: some View {
        Form {
            Section("Text") {
                Picker("Font", selection: $store.prefs.fontFamily) {
                    Text("System").tag("System")
                    ForEach(Self.families, id: \.self) { family in
                        Text(family).tag(family)
                    }
                }
                Picker("Weight", selection: $store.prefs.fontWeight) {
                    ForEach(FontWeightChoice.allCases) { Text($0.title).tag($0) }
                }
                SliderRow(title: "Size", value: $store.prefs.fontSize, range: 12...80, suffix: " pt")
                Picker("Alignment", selection: $store.prefs.textAlign) {
                    ForEach(TextAlignChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                SliderRow(title: "Other lines size", value: $store.prefs.inactiveScale, range: 0.5...1.0, step: 0.01, format: "%.2f", suffix: "×")
                SliderRow(title: "Line spacing", value: $store.prefs.lineSpacing, range: 0...30)
                Toggle("Text shadow", isOn: $store.prefs.textShadow)
            }

            Section("Colors") {
                ColorPicker("Current line", selection: store.colorBinding(\.activeColor), supportsOpacity: true)
                ColorPicker("Other lines", selection: store.colorBinding(\.inactiveColor), supportsOpacity: true)
            }

            Section("Window") {
                Toggle("Background", isOn: $store.prefs.showBackground)
                if store.prefs.showBackground {
                    Toggle("Blur what's behind", isOn: $store.prefs.blurBackground)
                    ColorPicker("Background color", selection: store.colorBinding(\.backgroundColor), supportsOpacity: false)
                    SliderRow(title: "Background opacity", value: $store.prefs.backgroundOpacity, range: 0...1, step: 0.01, format: "%.2f")
                    SliderRow(title: "Corner radius", value: $store.prefs.cornerRadius, range: 0...50)
                }
                SliderRow(title: "Width", value: $store.prefs.overlayWidth, range: 280...1600, step: 10, suffix: " px")
                SliderRow(title: "Height", value: $store.prefs.overlayHeight, range: 60...500, step: 5, suffix: " px")
                SliderRow(title: "Padding", value: $store.prefs.padding, range: 0...50)
                SliderRow(title: "Window opacity", value: $store.prefs.overlayOpacity, range: 0.2...1, step: 0.01, format: "%.2f")
            }

            Section("Extras") {
                Toggle("Show album art", isOn: $store.prefs.showAlbumArt)
                Toggle("Show song title and artist", isOn: $store.prefs.showTrackHeader)
            }

            Section {
                Button("Reset Appearance to Defaults") { store.resetAppearance() }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Position

private struct PositionTab: View {
    @ObservedObject var store: PreferencesStore

    private var screenNames: [String] { NSScreen.screens.map(\.localizedName) }

    var body: some View {
        Form {
            Section("Display") {
                Picker("Show on", selection: $store.prefs.displayName) {
                    Text("Main display").tag("")
                    ForEach(screenNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
            }

            Section("Placement") {
                LabeledContent("Snap to") {
                    VStack(spacing: 4) {
                        ForEach(0..<3, id: \.self) { row in
                            HStack(spacing: 4) {
                                ForEach(ScreenAnchor.grid[row]) { anchor in
                                    Button {
                                        store.prefs.anchor = anchor
                                    } label: {
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(store.prefs.anchor == anchor ? Color.accentColor : Color.secondary.opacity(0.25))
                                            .frame(width: 34, height: 22)
                                    }
                                    .buttonStyle(.plain)
                                    .help(anchor.title)
                                }
                            }
                        }
                    }
                }
                if store.prefs.anchor == .custom {
                    Text("Custom position — you dragged the window. Pick a square above to snap it back.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    SliderRow(title: "Distance from edge", value: $store.prefs.margin, range: 0...300, step: 5, suffix: " px")
                }
            }

            Section("Behavior") {
                Toggle("Lock position (can't be dragged)", isOn: $store.prefs.lockPosition)
                Toggle("Click-through (mouse clicks pass through the lyrics)", isOn: $store.prefs.clickThrough)
                Text("With the window unlocked, drag it anywhere. Click-through turns dragging off, so use the menu bar icon or its hotkey to turn it back on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Lyrics

private struct LyricsTab: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    var openSearch: () -> Void
    @State private var cacheCleared = false

    var body: some View {
        Form {
            Section("Timing") {
                SliderRow(title: "Global offset", value: $store.prefs.globalOffset, range: -5...5, step: 0.1, format: "%+.1f", suffix: " s")
                Text("Positive shows lyrics later, negative earlier. Hotkeys and the menu adjust a single song on top of this.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if controller.currentTrackOffset != 0 {
                    LabeledContent("This song") {
                        HStack {
                            Text(String(format: "%+.1f s", controller.currentTrackOffset)).monospacedDigit()
                            Button("Reset") { controller.resetTrackOffset() }
                        }
                    }
                }
            }

            Section("Lines shown") {
                Stepper("Previous lines: \(store.prefs.linesBefore)", value: $store.prefs.linesBefore, in: 0...4)
                Stepper("Upcoming lines: \(store.prefs.linesAfter)", value: $store.prefs.linesAfter, in: 0...4)
                Toggle("Show ♪ during instrumental breaks", isOn: $store.prefs.showNoteForGaps)
            }

            Section("Language") {
                Toggle("Show romanization under non-Latin lyrics", isOn: $store.prefs.showRomanization)
                Text("Transliterates Japanese, Chinese, Korean, Cyrillic and other scripts on your Mac. Translation isn't included yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Sources") {
                Toggle("Use unsynced lyrics when nothing synced exists", isOn: $store.prefs.fallbackUnsynced)
                Text("Unsynced lyrics are spread evenly across the song, so timing is only approximate.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Find Lyrics for This Song…", action: openSearch)
                    .disabled(controller.snapshot == nil || controller.demoMode)
                Button(cacheCleared ? "Cache cleared" : "Clear Lyrics Cache") {
                    controller.clearCache()
                    cacheCleared = true
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Hotkeys

private struct HotKeysTab: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        Form {
            Section {
                Toggle("Enable global hotkeys", isOn: $store.prefs.hotKeysEnabled)
            }
            Section("Shortcuts") {
                ForEach(HotKeyAction.allCases) { action in
                    HotKeyRow(action: action, store: store)
                }
                Text("Click a shortcut, then press the new key combination. Include at least one modifier (⌃ ⌥ ⇧ ⌘). Esc cancels.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!store.prefs.hotKeysEnabled)
        }
        .formStyle(.grouped)
    }
}

private struct HotKeyRow: View {
    let action: HotKeyAction
    @ObservedObject var store: PreferencesStore
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        LabeledContent(action.title) {
            HStack {
                Button(recording ? "Press keys…" : store.prefs.hotKey(for: action).display) {
                    recording ? stopRecording() : startRecording()
                }
                .frame(minWidth: 110)
                Button("Reset") {
                    store.prefs.hotKeys.removeValue(forKey: action.rawValue)
                }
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

private struct AboutTab: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
            Text("LyricBar").font(.title.bold())
            Text("Version \(version)").foregroundStyle(.secondary)
            Text("Synced Spotify lyrics, floating on your desktop.")
            Link("github.com/ethanyen-nthu/LyricBar", destination: URL(string: "https://github.com/ethanyen-nthu/LyricBar")!)
            Text("Lyrics come from LRCLIB, a community database, and belong to their rights holders. LyricBar is MIT licensed and is not affiliated with Spotify.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}
