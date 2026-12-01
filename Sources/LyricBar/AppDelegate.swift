import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = PreferencesStore.shared
    let monitor = SpotifyMonitor()
    private(set) lazy var controller = LyricsController(monitor: monitor, store: store)

    private(set) var overlay: OverlayWindowController?
    private var menuBar: MenuBarController?
    private var settingsWindow: AuxWindow?
    private var searchWindow: AuxWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        controller.start()
        overlay = OverlayWindowController(controller: controller, store: store)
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
                    SettingsView(store: self.store, controller: self.controller, openSearch: { [weak self] in
                        self?.showLyricSearch()
                    })
                }
            }
            window.onClose = { [weak self] in
                self?.controller.setDemo(false)
            }
            settingsWindow = window
        }
        settingsWindow?.show()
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
        }
    }
}

private struct HotKeyConfig: Equatable {
    var enabled: Bool
    var bindings: [String: HotKeyBinding]
}
