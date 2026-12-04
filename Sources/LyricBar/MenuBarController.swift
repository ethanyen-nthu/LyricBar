import AppKit
import Combine
import LyricBarCore

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private unowned let app: AppDelegate
    private var cancellables = Set<AnyCancellable>()

    // macOS drops menu bar icons that don't fit, which on a Mac with a camera notch happens
    // early. When that happens to ours, the lyrics get shorter until the icon fits again.
    private var fitTimer: Timer?
    private var autoLimit: Int?
    private var misses = 0
    private var fitSummary = "not checked yet"
    private var lastConfiguredLimit = 0

    init(app: AppDelegate) {
        self.app = app
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = Self.glyph()
            button.imagePosition = .imageLeading
            button.setAccessibilityLabel("LyricBar")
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

        let timer = Timer(timeInterval: 2, target: self, selector: #selector(checkFit), userInfo: nil, repeats: true)
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        fitTimer = timer
    }

    // MARK: Title (current line in the menu bar)

    private func refreshTitle() {
        guard let button = statusItem.button else { return }
        let prefs = app.store.prefs
        let configured = max(10, prefs.menuBarMaxChars)
        if configured != lastConfiguredLimit {
            lastConfiguredLimit = configured
            autoLimit = nil         // a new length is worth trying in full
            misses = 0
        }
        if prefs.showMenuBarLyrics, app.controller.snapshot != nil, let text = app.controller.currentText {
            let limit = min(configured, autoLimit ?? configured)
            let shown = MenuTitle.shorten(text, to: limit)
            let title = " " + shown
            if button.title != title { button.title = title }
        } else if !button.title.isEmpty {
            button.title = ""
        }
    }

    // MARK: Does the icon fit?

    @objc private func checkFit() {
        let p = app.store.prefs
        guard p.showMenuBarLyrics, let button = statusItem.button, !button.title.isEmpty, let window = button.window else {
            misses = 0
            fitSummary = "no lyrics in the menu bar right now"
            app.controller.setMenuBarCrowded(false)
            return
        }
        // In "Always" mode the top bar sits over the menu bar, icon included.
        if app.controller.topBarActive && !p.topBarOnlyWhenMenuBarHidden {
            misses = 0
            fitSummary = "covered by the top bar"
            app.controller.setMenuBarCrowded(false)
            return
        }

        let frame = window.frame
        let screen = window.screen ?? NSScreen.screens.first(where: { $0.frame.intersects(frame) })
        var fits = window.isVisible && screen != nil
        var notch = "no notch"
        if let screen {
            fits = fits && frame.minX >= screen.frame.minX - 1 && frame.maxX <= screen.frame.maxX + 1
            if screen.safeAreaInsets.top > 0, let right = screen.auxiliaryTopRightArea {
                notch = "notch ends at \(Int(right.minX))"
                fits = fits && frame.minX >= right.minX - 1
            }
        }
        fitSummary = "icon \(Int(frame.width)) pt wide at x \(Int(frame.minX)), \(notch), \(fits ? "fits" : "does NOT fit"), length limit \(autoLimit.map(String.init) ?? "as set")"

        if fits {
            misses = 0
            app.controller.setMenuBarCrowded(false)
            return
        }
        // Wait for a second miss before acting, so one odd reading doesn't shorten the lyrics.
        misses += 1
        guard misses >= 2 else { return }
        misses = 0
        let current = min(max(10, p.menuBarMaxChars), autoLimit ?? .max)
        if current > 12 {
            autoLimit = max(12, Int(Double(current) * 0.7))
            refreshTitle()
            app.controller.setMenuBarCrowded(false)
        } else {
            app.controller.setMenuBarCrowded(true)     // even a short line has no room
        }
    }

    func diagnosticLines() -> [String] {
        ["Menu bar icon: \(fitSummary)"]
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let c = app.controller
        let p = app.store.prefs

        if let snap = c.snapshot, !c.demoMode {
            menu.addItem(header(title: snap.title, subtitle: snap.artist.isEmpty ? c.statusText : "\(snap.artist) · \(c.statusText)"))
        } else if !c.spotifyRunning {
            menu.addItem(header(title: tr("Spotify isn't running"), subtitle: tr("Open Spotify to see lyrics")))
        } else if c.spotifyReadFailed {
            menu.addItem(header(title: tr("Can't read Spotify"), subtitle: tr("Copy diagnostics in About")))
        } else {
            menu.addItem(header(title: tr("Nothing playing"), subtitle: tr("Press play in Spotify")))
        }
        if c.accessMissing && c.spotifyRunning {
            menu.addItem(item(tr("Allow Access to Spotify…"), #selector(allowSpotifyAccess), symbol: "lock.open"))
        }
        if let version = Updater.shared.availableVersion {
            menu.addItem(item(String(format: tr("Update to %@…"), version), #selector(promptForUpdate), symbol: "arrow.down.circle"))
        }
        menu.addItem(.separator())

        menu.addItem(item(tr("Floating Lyrics"), #selector(toggleOverlay), checked: p.showOverlay, symbol: "text.alignleft", hotKey: .toggleOverlay))
        menu.addItem(item(tr("Top Bar Lyrics"), #selector(toggleTopBar), checked: p.showTopBar, symbol: "rectangle.topthird.inset.filled", hotKey: .toggleTopBar))
        menu.addItem(item(tr("Lyrics in Menu Bar"), #selector(toggleMenuBarLyrics), checked: p.showMenuBarLyrics, symbol: "menubar.rectangle"))
        menu.addItem(item(tr("Click-Through"), #selector(toggleClickThrough), checked: p.clickThrough, symbol: "cursorarrow.click", hotKey: .toggleClickThrough))
        menu.addItem(item(tr("Lock Position"), #selector(toggleLock), checked: p.lockPosition, symbol: "lock"))
        menu.addItem(item(
            app.layoutEditor.isEditing ? tr("Done Editing Layout") : tr("Edit Layout…"),
            #selector(editLayout),
            symbol: "arrow.up.left.and.arrow.down.right",
            hotKey: .toggleEditLayout
        ))

        let move = NSMenuItem(title: tr("Move To"), action: nil, keyEquivalent: "")
        move.image = Self.symbol("arrow.up.and.down.and.arrow.left.and.right")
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
        let offsetTitle = offset == 0 ? tr("Lyric Timing") : String(format: tr("Lyric Timing (%+.1f s)"), offset)
        let timing = NSMenuItem(title: offsetTitle, action: nil, keyEquivalent: "")
        timing.image = Self.symbol("timer")
        let timingMenu = NSMenu()
        timingMenu.addItem(item(tr("Lyrics Earlier (−0.5 s)"), #selector(nudgeEarlier), hotKey: .offsetEarlier))
        timingMenu.addItem(item(tr("Lyrics Later (+0.5 s)"), #selector(nudgeLater), hotKey: .offsetLater))
        timingMenu.addItem(item(tr("Reset for This Song"), #selector(resetOffset)))
        timing.submenu = timingMenu
        menu.addItem(timing)

        menu.addItem(item(tr("Find Lyrics…"), #selector(findLyrics), symbol: "magnifyingglass"))
        menu.addItem(item(tr("Reload Lyrics"), #selector(reloadLyrics), symbol: "arrow.clockwise", hotKey: .reloadLyrics))
        menu.addItem(.separator())
        menu.addItem(item(tr("Check for Updates…"), #selector(checkForUpdates), symbol: "arrow.triangle.2.circlepath"))
        menu.addItem(item(tr("Copy Diagnostics"), #selector(copyDiagnostics), symbol: "doc.on.clipboard", hotKey: .copyDiagnostics))
        menu.addItem(item(tr("Settings…"), #selector(openSettings), symbol: "gearshape", hotKey: .openSettings))
        menu.addItem(item(tr("Welcome Guide…"), #selector(openWelcome), symbol: "questionmark.circle"))
        menu.addItem(item(tr("Quit LyricBar"), #selector(quit), key: "q"))
    }

    /// Now-playing line: the song in the system font, the details dimmer below.
    private func header(title: String, subtitle: String) -> NSMenuItem {
        let text = NSMutableAttributedString(
            string: title,
            attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor]
        )
        text.append(NSAttributedString(
            string: "\n" + subtitle,
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        ))
        let entry = NSMenuItem()
        entry.attributedTitle = text
        entry.isEnabled = false
        return entry
    }

    /// `hotKey` shows the action's current global shortcut beside the item, while hotkeys are on.
    private func item(_ title: String, _ action: Selector, key: String = "", checked: Bool = false, symbol: String? = nil, hotKey: HotKeyAction? = nil) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        let prefs = app.store.prefs
        if let hotKey, prefs.hotKeysEnabled, let shown = prefs.hotKey(for: hotKey).menuKeyEquivalent {
            entry.keyEquivalent = shown.key
            entry.keyEquivalentModifierMask = shown.mask
        }
        entry.state = checked ? .on : .off
        if let symbol { entry.image = Self.symbol(symbol) }
        return entry
    }

    private static func symbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }

    /// The menu bar mark, the same as the app icon: three lines of lyrics, the middle one
    /// half sung. Drawn as a template so macOS tints it for light, dark and the highlighted
    /// state; the unsung half is the same shape at lower alpha.
    private static func glyph() -> NSImage {
        let size = NSSize(width: 20, height: 14)
        let image = NSImage(size: size, flipped: false) { _ in
            func line(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> NSBezierPath {
                NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: 2.2), xRadius: 1.1, yRadius: 1.1)
            }
            NSColor.black.withAlphaComponent(0.55).setFill()
            line(2, 10.2, 10).fill()
            line(2, 2.6, 7.5).fill()
            let sung = line(2, 6.4, 16)
            NSGraphicsContext.saveGraphicsState()
            NSColor.black.withAlphaComponent(0.55).setFill()
            sung.fill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: 9.5, height: 14)).addClip()
            NSColor.black.setFill()
            sung.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 9.2, y: 5, width: 1.2, height: 5), xRadius: 0.6, yRadius: 0.6).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: Actions

    @objc private func toggleOverlay() { app.store.prefs.showOverlay.toggle() }
    @objc private func toggleTopBar() { app.store.prefs.showTopBar.toggle() }
    @objc private func toggleMenuBarLyrics() { app.store.prefs.showMenuBarLyrics.toggle() }
    @objc private func toggleClickThrough() { app.store.prefs.clickThrough.toggle() }
    @objc private func toggleLock() { app.store.prefs.lockPosition.toggle() }
    @objc private func nudgeEarlier() { app.controller.nudgeOffset(by: -0.5) }
    @objc private func nudgeLater() { app.controller.nudgeOffset(by: 0.5) }
    @objc private func resetOffset() { app.controller.resetTrackOffset() }
    @objc private func findLyrics() { app.showLyricSearch() }
    @objc private func reloadLyrics() { app.controller.reloadLyrics() }
    @objc private func openSettings() { app.showSettings() }
    @objc private func openWelcome() { app.showWelcome() }
    @objc private func editLayout() { app.toggleEditingLayout() }
    @objc private func copyDiagnostics() { app.copyDiagnostics() }
    @objc private func checkForUpdates() { app.checkForUpdatesNow() }
    @objc private func promptForUpdate() { app.promptForUpdate() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func moveTo(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let anchor = ScreenAnchor(rawValue: raw) else { return }
        app.store.prefs.anchor = anchor
    }

    /// Brings up the macOS prompt when it hasn't been shown, otherwise opens the settings pane.
    @objc private func allowSpotifyAccess() {
        let monitor = app.monitor
        switch app.controller.access {
        case .notAsked:
            monitor.requestAccess()
        case .waiting:
            // The prompt is already up; make sure it isn't hidden behind another window.
            if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
            openAutomationSettings()
        default:
            openAutomationSettings()
        }
    }

    @objc private func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
