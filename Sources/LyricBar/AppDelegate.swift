import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = PreferencesStore.shared
    let monitor = SpotifyMonitor()
    let layoutEditor = LayoutEditor()
    private(set) lazy var controller = LyricsController(monitor: monitor, store: store)

    private(set) var overlay: OverlayWindowController?
    private var menuBar: MenuBarController?
    private var settingsWindow: AuxWindow?
    private var searchWindow: AuxWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        controller.start()
        overlay = OverlayWindowController(controller: controller, store: store, editor: layoutEditor)
        menuBar = MenuBarController(app: self)

        HotKeyCenter.shared.onAction = { [weak self] action in
            self?.perform(action)
        }
        store.$prefs
            .map { HotKeyConfig(enabled: $0.hotKeysEnabled, bindings: $0.hotKeys) }
            .removeDuplicates()
            .sink { config in
                HotKeyCenter.shared.apply(enabled: config.enabled, bindings: config.bindings)
            }
            .store(in: &cancellables)

        // `LyricBar --screenshots <folder>` renders each settings page to PNGs and
        // quits. CI uses it to check the interface without a person at the screen.
        if let folder = Self.screenshotFolder() {
            Task { await ScreenshotRunner(app: self, folder: folder).run() }
            return
        }

        if store.isFirstRun {
            showSettings()
        }
    }

    private static func screenshotFolder() -> URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--screenshots"), args.indices.contains(i + 1) else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: Windows

    func showSettings() {
        if settingsWindow == nil {
            let window = AuxWindow(title: "LyricBar Settings", size: CGSize(width: 840, height: 640)) { [weak self] in
                if let self {
                    SettingsView(store: self.store, controller: self.controller, actions: self.settingsActions)
                }
            }
            window.onClose = { [weak self] in
                // Demo lyrics are for tuning the look; don't leave them up after Settings closes.
                if self?.layoutEditor.isEditing != true { self?.controller.setDemo(false) }
            }
            settingsWindow = window
        }
        settingsWindow?.show()
    }

    private var settingsActions: SettingsActions {
        SettingsActions(
            openSearch: { [weak self] in self?.showLyricSearch() },
            editLayout: { [weak self] in self?.startEditingLayout() },
            copyDiagnostics: { [weak self] in self?.copyDiagnostics() }
        )
    }

    /// Hides Settings and lets the person drag and resize the lyrics on screen.
    func startEditingLayout() {
        settingsWindow?.close()
        layoutEditor.begin()
    }

    func toggleEditingLayout() {
        if layoutEditor.isEditing {
            layoutEditor.end()
        } else {
            startEditingLayout()
        }
    }

    // MARK: Diagnostics

    func copyDiagnostics() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "dev"
        var out = ["LyricBar \(version)", "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"]
        out += controller.diagnosticLines()
        let p = store.prefs
        out.append("Floating lyrics: \(p.showOverlay ? "on" : "off"), hide when no lyrics: \(p.hideWhenNoLyrics ? "yes" : "no")")
        if let frame = overlay?.window.frame {
            out.append("Window: \(Int(frame.width)) x \(Int(frame.height)) at \(Int(frame.origin.x)), \(Int(frame.origin.y)), visible: \(overlay?.window.isVisible == true ? "yes" : "no")")
        }
        out.append("Screens: " + NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: ", "))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out.joined(separator: "\n"), forType: .string)
    }

    func showLyricSearch() {
        // A fresh window each time so the fields prefill from the current song.
        let window = AuxWindow(title: "Find Lyrics", size: CGSize(width: 600, height: 500)) { [weak self] in
            if let self {
                LyricSearchView(controller: self.controller, onClose: { [weak self] in
                    self?.searchWindow?.close()
                })
            }
        }
        searchWindow?.close()
        searchWindow = window
        window.show()
    }

    // MARK: Hotkeys

    private func perform(_ action: HotKeyAction) {
        switch action {
        case .toggleOverlay: store.prefs.showOverlay.toggle()
        case .toggleClickThrough: store.prefs.clickThrough.toggle()
        case .offsetEarlier: controller.nudgeOffset(by: -0.5)
        case .offsetLater: controller.nudgeOffset(by: 0.5)
        case .toggleEditLayout: toggleEditingLayout()
        }
    }
}

private struct HotKeyConfig: Equatable {
    var enabled: Bool
    var bindings: [String: HotKeyBinding]
}
