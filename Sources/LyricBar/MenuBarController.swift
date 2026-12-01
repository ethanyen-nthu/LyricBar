import AppKit
import Combine

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private unowned let app: AppDelegate
    private var cancellables = Set<AnyCancellable>()

    init(app: AppDelegate) {
        self.app = app
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "LyricBar")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        app.controller.objectWillChange
            .merge(with: app.store.objectWillChange)
            .sink { [weak self] _ in
                Task { [weak self] in self?.refreshTitle() }
            }
            .store(in: &cancellables)
        refreshTitle()
    }

    // MARK: Title (current line in the menu bar)

    private func refreshTitle() {
        guard let button = statusItem.button else { return }
        let prefs = app.store.prefs
        if prefs.showMenuBarLyrics, app.controller.snapshot != nil, let text = app.controller.currentText {
            let limit = max(10, prefs.menuBarMaxChars)
            let shown = text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
            let title = " " + shown
            if button.title != title { button.title = title }
        } else if !button.title.isEmpty {
            button.title = ""
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let c = app.controller
        let p = app.store.prefs

        if let snap = c.snapshot, !c.demoMode {
            menu.addItem(label(snap.artist.isEmpty ? snap.title : "\(snap.title) — \(snap.artist)"))
            menu.addItem(label(c.statusText))
        } else if !c.spotifyRunning {
            menu.addItem(label("Spotify isn't running"))
        } else {
            menu.addItem(label("Nothing playing"))
        }
        if c.automationDenied {
            menu.addItem(item("Allow access to Spotify…", #selector(openAutomationSettings)))
        }
        menu.addItem(.separator())

        menu.addItem(item("Floating Lyrics", #selector(toggleOverlay), checked: p.showOverlay))
        menu.addItem(item("Lyrics in Menu Bar", #selector(toggleMenuBarLyrics), checked: p.showMenuBarLyrics))
        menu.addItem(item("Click-Through", #selector(toggleClickThrough), checked: p.clickThrough))
        menu.addItem(item("Lock Position", #selector(toggleLock), checked: p.lockPosition))

        let move = NSMenuItem(title: "Move To", action: nil, keyEquivalent: "")
        let moveMenu = NSMenu()
        for anchor in ScreenAnchor.allCases {
            let entry = item(anchor.title, #selector(moveTo(_:)), checked: p.anchor == anchor)
            entry.representedObject = anchor.rawValue
            moveMenu.addItem(entry)
            if anchor == .bottomRight { moveMenu.addItem(.separator()) }
        }
        move.submenu = moveMenu
        menu.addItem(move)
        menu.addItem(.separator())

        let offset = c.currentTrackOffset
        let offsetTitle = offset == 0 ? "Lyric Timing" : String(format: "Lyric Timing (%+.1f s)", offset)
        let timing = NSMenuItem(title: offsetTitle, action: nil, keyEquivalent: "")
        let timingMenu = NSMenu()
        timingMenu.addItem(item("Lyrics Earlier (−0.5 s)", #selector(nudgeEarlier)))
        timingMenu.addItem(item("Lyrics Later (+0.5 s)", #selector(nudgeLater)))
        timingMenu.addItem(item("Reset for This Song", #selector(resetOffset)))
        timing.submenu = timingMenu
        menu.addItem(timing)

        menu.addItem(item("Find Lyrics…", #selector(findLyrics)))
        menu.addItem(item("Reload Lyrics", #selector(reloadLyrics)))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(item("Quit LyricBar", #selector(quit), key: "q"))
    }

    private func label(_ title: String) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.isEnabled = false
        return entry
    }

    private func item(_ title: String, _ action: Selector, key: String = "", checked: Bool = false) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        entry.state = checked ? .on : .off
        return entry
    }

    // MARK: Actions

    @objc private func toggleOverlay() { app.store.prefs.showOverlay.toggle() }
    @objc private func toggleMenuBarLyrics() { app.store.prefs.showMenuBarLyrics.toggle() }
    @objc private func toggleClickThrough() { app.store.prefs.clickThrough.toggle() }
    @objc private func toggleLock() { app.store.prefs.lockPosition.toggle() }
    @objc private func nudgeEarlier() { app.controller.nudgeOffset(by: -0.5) }
    @objc private func nudgeLater() { app.controller.nudgeOffset(by: 0.5) }
    @objc private func resetOffset() { app.controller.resetTrackOffset() }
    @objc private func findLyrics() { app.showLyricSearch() }
    @objc private func reloadLyrics() { app.controller.reloadLyrics() }
    @objc private func openSettings() { app.showSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func moveTo(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let anchor = ScreenAnchor(rawValue: raw) else { return }
        app.store.prefs.anchor = anchor
    }

    @objc private func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
