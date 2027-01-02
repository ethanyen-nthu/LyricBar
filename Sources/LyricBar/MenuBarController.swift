// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import LyricBarCore
import SwiftUI

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private unowned let app: AppDelegate
    private var cancellables = Set<AnyCancellable>()
    private let menu = NSMenu()
    private let popover = NSPopover()
    private var panelClosedAt = Date.distantPast

    init(app: AppDelegate) {
        self.app = app
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            button.image = Self.glyph()
            button.setAccessibilityLabel("LyricBar")
        }
        menu.delegate = self
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = PlayerPanelView.size
        applyClickStyle()
        // macOS keeps an icon that was once dragged out of the menu bar (Command-drag) hidden for good, and
        // starts the app that way: the icon is asked to show on every launch.
        statusItem.isVisible = app.store.prefs.showMenuBarIcon
        app.store.$prefs
            .map { $0.showMenuBarIcon }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] on in
                Task { @MainActor [weak self] in self?.statusItem.isVisible = on }
            }
            .store(in: &cancellables)
        // Switching between the panel and the plain menu takes effect at once.
        app.store.$prefs
            .map { $0.menuBarPanel }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.applyClickStyle() }
            }
            .store(in: &cancellables)

        // The current line beside the icon, when that is switched on. Both objects announce a
        // change just before it happens, so look again on the next turn.
        app.controller.objectWillChange
            .merge(with: app.store.objectWillChange)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshTitle() }
            }
            .store(in: &cancellables)
        refreshTitle()
    }

    // MARK: Lyric in the menu bar

    private var shownLine = ""

    /// Shows the line being sung beside the icon (cut to a short length), or just the icon.
    private func refreshTitle() {
        guard let button = statusItem.button else { return }
        button.appearsDisabled = !app.store.prefs.appEnabled
        let c = app.controller
        var line = ""
        if app.store.prefs.menuBarLyric, !c.demoMode, c.snapshot?.isPlaying == true, !c.frontAppHidden, c.hasLyrics,
           let current = c.currentText {
            line = MenuBarLyric.shorten(current)
        }
        guard line != shownLine else { return }
        shownLine = line
        if line.isEmpty {
            statusItem.length = NSStatusItem.squareLength
            button.title = ""
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel("LyricBar")
        } else {
            statusItem.length = NSStatusItem.variableLength
            button.title = " " + line
            button.imagePosition = .imageLeft
            button.setAccessibilityLabel("LyricBar: " + line)
        }
    }

    // MARK: Panel

    /// A click on the icon opens the panel; a right-click or control-click opens the menu. With
    /// the panel switched off the status item shows the menu itself, for either click.
    private func applyClickStyle() {
        guard let button = statusItem.button else { return }
        if app.store.prefs.menuBarPanel {
            statusItem.menu = nil
            button.target = self
            button.action = #selector(iconClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        } else {
            closePanel()
            button.target = nil
            button.action = nil
            statusItem.menu = menu
        }
    }

    @objc private func iconClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        // With LyricBar off the menu is all there is: it holds the way back on.
        if wantsMenu || !app.store.prefs.appEnabled {
            popUpMenu()
        } else if popover.isShown {
            closePanel()
        } else if Date().timeIntervalSince(panelClosedAt) > 0.4 {
            // A click on the icon while the panel is open first closes it, as a click outside, and then
            // arrives here: that click closes the panel and does not open it again.
            showPanel()
        }
    }

    /// The menu, from the icon, while the panel is the click's answer: the status item takes
    /// the menu for as long as it is open.
    private func popUpMenu() {
        guard let button = statusItem.button else { return }
        closePanel()
        statusItem.menu = menu
        button.performClick(nil)
        if app.store.prefs.menuBarPanel { statusItem.menu = nil }
    }

    private func showPanel() {
        guard let button = statusItem.button else { return }
        let controller = app.controller
        controller.setPanelWantsArtwork(true)
        let view = PlayerPanelView(controller: controller, store: app.store, actions: panelActions())
        // Made fresh each time, so it starts from what is playing now and nothing keeps running while it is closed.
        popover.contentViewController = NSHostingController(rootView: view)
        popover.appearance = app.store.prefs.uiAppearance.nsAppearance
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func closePanel() {
        if popover.isShown { popover.performClose(nil) }
    }

    func popoverWillClose(_ notification: Notification) {
        panelClosedAt = Date()
    }

    func popoverDidClose(_ notification: Notification) {
        app.controller.setPanelWantsArtwork(false)
        popover.contentViewController = nil
    }

    /// Each of these closes the panel first, so what it opens is not behind it.
    private func panelActions() -> PlayerPanelActions {
        func closing(_ work: @escaping @MainActor (AppDelegate) -> Void) -> () -> Void {
            return { [weak self] in
                guard let self else { return }
                self.closePanel()
                work(self.app)
            }
        }
        return PlayerPanelActions(
            showMenu: { [weak self] in self?.popUpMenu() },
            openSettings: closing { $0.showSettings() },
            openSound: closing { $0.showSettings(.sound) },
            toggleFullScreen: closing { $0.toggleFullScreen() },
            timeLyrics: closing { $0.showSyncEditor() },
            findLyrics: closing { $0.showLyricSearch() },
            anotherVersion: closing { app in Task { await app.controller.tryAnotherVersion() } },
            importLyrics: closing { $0.importLyricsFile() },
            reloadLyrics: closing { $0.controller.reloadLyrics() },
            allowAccess: { [weak self] in
                self?.closePanel()
                self?.allowPlayerAccess()
            },
            installUpdate: closing { $0.promptForUpdate() }
        )
    }

    /// Asks for the icon again, for when the Dock icon is clicked and the menu bar icon is missing.
    func showIconAgain() {
        if app.store.prefs.showMenuBarIcon { statusItem.isVisible = true }
    }

    /// For the diagnostics: whether the icon was asked to show, and where macOS put it.
    func iconReport() -> String {
        guard let window = statusItem.button?.window else { return "Menu bar icon: asked to show: \(statusItem.isVisible ? "yes" : "no"); no window, so macOS is not drawing it" }
        let f = window.frame
        let onScreen = NSScreen.screens.contains { $0.frame.intersects(f) }
        let screens = NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: ", ")
        return "Menu bar icon: asked to show: \(statusItem.isVisible ? "yes" : "no"), setting \(app.store.prefs.showMenuBarIcon ? "on" : "off"); window \(Int(f.width))x\(Int(f.height)) at \(Int(f.minX)), \(Int(f.minY)); on a screen: \(onScreen ? "yes" : "no") (screens \(screens)); window visible: \(window.isVisible ? "yes" : "no"). If it is not in the menu bar, macOS may be hiding it: System Settings, Menu Bar, allow LyricBar; or the bar is full."
    }

    /// For the self-test: whether a click on the icon goes to the menu itself or to the panel's own action.
    func testingClickStyle() -> (hasMenu: Bool, hasAction: Bool)? {
        guard let button = statusItem.button else { return nil }
        return (statusItem.menu != nil, button.action != nil)
    }

    /// For the self-test: the panel as a view, without a status item to hang it on.
    func testingPanelView() -> PlayerPanelView {
        PlayerPanelView(controller: app.controller, store: app.store, actions: panelActions())
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let c = app.controller
        let p = app.store.prefs

        // The master switch is off: only the way back on, Settings and Quit.
        if !p.appEnabled {
            menu.addItem(item(tr("LyricBar On"), #selector(toggleMaster), checked: false, symbol: "power"))
            menu.addItem(note(tr("LyricBar is off: nothing is read, looked up or shown.")))
            menu.addItem(.separator())
            menu.addItem(item(tr("Settings…"), #selector(openSettings), symbol: "gearshape"))
            menu.addItem(item(tr("Quit LyricBar"), #selector(quit), key: "q"))
            return
        }

        let name = c.playerName
        if let snap = c.snapshot, !c.demoMode {
            menu.addItem(header(title: snap.title, subtitle: snap.artist.isEmpty ? c.statusText : "\(snap.artist) · \(c.statusText)"))
        } else if !c.playerRunning {
            menu.addItem(header(title: String(format: tr("%@ isn't running"), name), subtitle: String(format: tr("Open %@ to see lyrics"), name)))
        } else if c.playerReadFailed {
            menu.addItem(header(title: String(format: tr("Can't read %@"), name), subtitle: tr("Copy diagnostics in About")))
        } else {
            menu.addItem(header(title: tr("Nothing playing"), subtitle: String(format: tr("Press play in %@"), name)))
        }
        if let reason = c.hiddenReason(prefs: p) {
            menu.addItem(note(reason))
            if c.waitsForFullScreen(prefs: p) { menu.addItem(item(tr("Always show it"), #selector(alwaysShowTopBar), symbol: "eye")) }
        }
        if let other = c.otherPlayingApp, c.snapshot?.isPlaying != true {
            let follow = item(String(format: tr("Follow %@, it's playing"), other.displayName), #selector(followOtherApp(_:)), symbol: "music.note")
            follow.representedObject = other.rawValue
            menu.addItem(follow)
        }
        if c.accessMissing && c.playerRunning {
            menu.addItem(item(String(format: tr("Allow Access to %@…"), name), #selector(allowPlayerAccess), symbol: "lock.open"))
        }
        if let version = Updater.shared.availableVersion {
            menu.addItem(item(String(format: tr("Update to %@…"), version), #selector(promptForUpdate), symbol: "arrow.down.circle"))
        }
        menu.addItem(.separator())

        menu.addItem(item(tr("LyricBar On"), #selector(toggleMaster), checked: true, symbol: "power"))
        menu.addItem(.separator())
        menu.addItem(item(tr("Floating Lyrics"), #selector(toggleOverlay), checked: p.showOverlay, symbol: "text.alignleft", hotKey: .toggleOverlay))
        menu.addItem(item(tr("Top Bar Lyrics"), #selector(toggleTopBar), checked: p.showTopBar, symbol: "rectangle.topthird.inset.filled", hotKey: .toggleTopBar))
        menu.addItem(item(tr("Full-Screen Lyrics"), #selector(toggleFullScreen), checked: app.fullScreen?.isShowing == true, symbol: "display", hotKey: .toggleFullScreen))
        let sound = item(tr("Sound Effects"), #selector(toggleSound), checked: p.audioEffects.isHeard, symbol: "waveform", hotKey: .toggleSound)
        sound.isEnabled = p.audioEffects.isOn
        menu.addItem(sound)
        menu.addItem(soundChoices(p))
        menu.addItem(.separator())

        // Everything that corrects the lyrics for the song playing, in one place.
        let offset = c.currentTrackOffset
        let fixTitle = offset == 0 ? tr("Fix the Lyrics") : String(format: tr("Fix the Lyrics (%+.1f s)"), offset)
        let fix = NSMenuItem(title: fixTitle, action: nil, keyEquivalent: "")
        fix.image = Self.symbol("slider.horizontal.3")
        let fixMenu = NSMenu()
        fixMenu.addItem(item(tr("Lyrics Earlier (−0.5 s)"), #selector(nudgeEarlier), hotKey: .offsetEarlier))
        fixMenu.addItem(item(tr("Lyrics Later (+0.5 s)"), #selector(nudgeLater), hotKey: .offsetLater))
        // For a song that is a few seconds out, such as a live version of it, half-second steps take too long.
        fixMenu.addItem(item(tr("Lyrics Earlier (−5 s)"), #selector(nudgeEarlierMore)))
        fixMenu.addItem(item(tr("Lyrics Later (+5 s)"), #selector(nudgeLaterMore)))
        fixMenu.addItem(item(tr("Reset for This Song"), #selector(resetOffset)))
        if c.canMarkSongStart {
            // A video split into songs by a guess: say where a song really starts.
            fixMenu.addItem(.separator())
            fixMenu.addItem(item(tr("A Song Starts Here Now"), #selector(markSongStart), symbol: "scissors"))
        }
        fixMenu.addItem(.separator())
        fixMenu.addItem(item(tr("Time the Lyrics Yourself…"), #selector(syncLyrics), symbol: "hand.tap"))
        fixMenu.addItem(item(tr("Share Timing Fix…"), #selector(shareTimingFix), symbol: "arrow.up.circle"))
        fixMenu.addItem(.separator())
        fixMenu.addItem(item(tr("Try Another Version"), #selector(anotherVersion), symbol: "arrow.left.arrow.right"))
        fixMenu.addItem(item(tr("Find Lyrics…"), #selector(findLyrics), symbol: "magnifyingglass"))
        fixMenu.addItem(item(tr("Import Lyrics File…"), #selector(importLyrics), symbol: "square.and.arrow.down"))
        fixMenu.addItem(item(tr("Reload Lyrics"), #selector(reloadLyrics), symbol: "arrow.clockwise", hotKey: .reloadLyrics))
        fix.submenu = fixMenu
        menu.addItem(fix)
        let card = item(tr("Copy This Line as a Picture"), #selector(copyLinePicture), symbol: "photo")
        card.isEnabled = c.canCopyLineAsPicture
        menu.addItem(card)

        // The floating window's own controls.
        let window = NSMenuItem(title: tr("Floating Window"), action: nil, keyEquivalent: "")
        window.image = Self.symbol("macwindow")
        let windowMenu = NSMenu()
        windowMenu.addItem(item(tr("Click-Through"), #selector(toggleClickThrough), checked: p.clickThrough, symbol: "cursorarrow.click", hotKey: .toggleClickThrough))
        windowMenu.addItem(item(tr("Lock Position"), #selector(toggleLock), checked: p.lockPosition, symbol: "lock"))
        windowMenu.addItem(item(
            app.layoutEditor.isEditing ? tr("Done Editing Layout") : tr("Edit Layout…"),
            #selector(editLayout),
            symbol: "arrow.up.left.and.arrow.down.right",
            hotKey: .toggleEditLayout
        ))
        windowMenu.addItem(.separator())
        for anchor in ScreenAnchor.allCases {
            let entry = item(anchor.title, #selector(moveTo(_:)), checked: p.anchor == anchor)
            entry.representedObject = anchor.rawValue
            windowMenu.addItem(entry)
            if anchor == .bottomRight { windowMenu.addItem(.separator()) }
        }
        window.submenu = windowMenu
        menu.addItem(window)
        menu.addItem(.separator())

        menu.addItem(item(tr("Settings…"), #selector(openSettings), symbol: "gearshape", hotKey: .openSettings))
        let help = NSMenuItem(title: tr("Help"), action: nil, keyEquivalent: "")
        help.image = Self.symbol("questionmark.circle")
        let helpMenu = NSMenu()
        helpMenu.addItem(item(tr("Welcome Guide…"), #selector(openWelcome), symbol: "questionmark.circle"))
        helpMenu.addItem(item(tr("Check for Updates…"), #selector(checkForUpdates), symbol: "arrow.triangle.2.circlepath"))
        helpMenu.addItem(item(tr("Report a Problem…"), #selector(reportProblem), symbol: "exclamationmark.bubble"))
        helpMenu.addItem(item(tr("Copy Diagnostics"), #selector(copyDiagnostics), symbol: "doc.on.clipboard", hotKey: .copyDiagnostics))
        help.submenu = helpMenu
        menu.addItem(help)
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

    /// A dim, unclickable line of explanation.
    private func note(_ text: String) -> NSMenuItem {
        let entry = NSMenuItem()
        entry.attributedTitle = NSAttributedString(
            string: text,
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        )
        entry.isEnabled = false
        return entry
    }

    @objc private func toggleMaster() {
        app.store.prefs.appEnabled.toggle()
    }

    @objc private func followOtherApp(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let chosen = MusicApp(rawValue: raw) else { return }
        app.store.prefs.musicApp = chosen
    }

    /// `hotKey` shows the action's current global shortcut beside the item, while hotkeys are on.
    /// Every saved sound and quick look, to switch from one to another without opening Settings.
    private func soundChoices(_ p: Preferences) -> NSMenuItem {
        let parent = NSMenuItem(title: p.soundName.map { String(format: tr("Sound: %@"), $0) } ?? tr("Choose a Sound"), action: nil, keyEquivalent: "")
        parent.image = Self.symbol("dial.medium")
        let list = NSMenu()
        let inUse = p.soundProfileInUse
        func heading(_ text: String) {
            if !list.items.isEmpty { list.addItem(.separator()) }
            list.addItem(note(text))
        }
        if !p.soundProfiles.all.isEmpty {
            heading(tr("Your profiles"))
            for one in p.soundProfiles.all {
                let entry = item(one.name, #selector(pickSoundProfile(_:)), checked: inUse?.id == one.id)
                entry.representedObject = one.id
                list.addItem(entry)
            }
        }
        let active = inUse == nil ? SoundLook.matching(p.audioEffects) : nil
        for (title, looks) in [(tr("For films, shows and games"), SoundLook.forWatching), (tr("For music"), SoundLook.forMusic)] {
            heading(title)
            for look in looks {
                let entry = item(look.title, #selector(pickSoundLook(_:)), checked: active == look)
                entry.representedObject = look.rawValue
                list.addItem(entry)
            }
        }
        list.addItem(.separator())
        list.addItem(item(tr("Sound Settings…"), #selector(openSoundSettings)))
        parent.submenu = list
        return parent
    }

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

    /// The menu bar mark: the app icon's "L", drawn as a template so macOS tints it for light, dark and the
    /// highlighted state.
    private static func glyph() -> NSImage {
        let size = NSSize(width: 15, height: 15)
        let image = NSImage(size: size, flipped: false) { _ in
            let thickness: CGFloat = 2.6
            let path = NSBezierPath()
            path.lineWidth = thickness
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: NSPoint(x: 3.7, y: 12.85))
            path.line(to: NSPoint(x: 3.7, y: 2.15))
            path.line(to: NSPoint(x: 11.3, y: 2.15))
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: Actions

    @objc private func toggleOverlay() { app.store.prefs.showOverlay.toggle() }
    @objc private func toggleTopBar() { app.store.prefs.showTopBar.toggle() }
    @objc private func alwaysShowTopBar() { app.store.prefs.topBarOnlyWhenMenuBarHidden = false }
    @objc private func toggleClickThrough() { app.store.prefs.clickThrough.toggle() }
    @objc private func toggleFullScreen() { app.toggleFullScreen() }
    @objc private func toggleSound() { app.toggleSound() }
    @objc private func openSoundSettings() { app.showSettings(.sound) }

    /// The one that is checked is taken off, as on the Sound page.
    @objc private func pickSoundProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        sender.state == .on && app.store.prefs.audioEffects.isHeard ? app.store.switchSoundOff() : app.store.pickSoundProfile(id)
    }

    @objc private func pickSoundLook(_ sender: NSMenuItem) {
        guard let look = (sender.representedObject as? String).flatMap(SoundLook.init(rawValue:)) else { return }
        sender.state == .on && app.store.prefs.audioEffects.isHeard ? app.store.switchSoundOff() : app.store.pick(look)
    }
    @objc private func toggleLock() { app.store.prefs.lockPosition.toggle() }
    @objc private func nudgeEarlier() { app.controller.nudgeOffset(by: -0.5) }
    @objc private func nudgeLater() { app.controller.nudgeOffset(by: 0.5) }
    @objc private func nudgeEarlierMore() { app.controller.nudgeOffset(by: -5) }
    @objc private func nudgeLaterMore() { app.controller.nudgeOffset(by: 5) }
    @objc private func resetOffset() { app.controller.resetTrackOffset() }
    @objc private func markSongStart() { app.controller.markSongStartHere() }
    @objc private func copyLinePicture() { app.controller.copyLineAsPicture() }
    @objc private func shareTimingFix() { app.controller.shareTimingFix() }
    @objc private func syncLyrics() { app.showSyncEditor() }

    /// "Share Timing Fix…" is only on when this song has a correction worth sharing.
    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(shareTimingFix) { return app.controller.timingFix != nil }
        if menuItem.action == #selector(anotherVersion) { return app.controller.currentRecord != nil && !app.controller.demoMode }
        if menuItem.action == #selector(toggleSound) { return app.store.prefs.audioEffects.isOn }
        if menuItem.action == #selector(syncLyrics) { return app.controller.snapshot != nil && !app.controller.demoMode }
        return true
    }
    @objc private func findLyrics() { app.showLyricSearch() }
    @objc private func anotherVersion() { Task { await app.controller.tryAnotherVersion() } }
    @objc private func importLyrics() { app.importLyricsFile() }
    @objc private func reportProblem() { app.reportProblem() }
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
    @objc private func allowPlayerAccess() {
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
