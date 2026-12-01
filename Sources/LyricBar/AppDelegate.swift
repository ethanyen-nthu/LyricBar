import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = PreferencesStore.shared
    let monitor = SpotifyMonitor()
    private(set) lazy var controller = LyricsController(monitor: monitor, store: store)

    private var overlay: OverlayWindowController?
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

        if store.isFirstRun {
            showSettings()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: Windows

    func showSettings() {
        if settingsWindow == nil {
            let window = AuxWindow(title: "LyricBar Settings") { [weak self] in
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
        let window = AuxWindow(title: "Find Lyrics") { [weak self] in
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
