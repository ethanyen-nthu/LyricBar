import AppKit
import Combine
import LyricBarCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = PreferencesStore.shared
    let monitor = PlayerMonitor()
    let layoutEditor = LayoutEditor()
    private(set) lazy var controller = LyricsController(monitor: monitor, store: store)

    private(set) var overlay: OverlayWindowController?
    private var topBar: TopBarController?
    private(set) var fullScreen: FullScreenController?
    private var menuBar: MenuBarController?
    private var spaceGuard: SpaceGuard?
    private var resumeWatcher: ResumeWatcher?
    private var settingsWindow: AuxWindow?
    private var welcomeWindow: AuxWindow?
    private var searchWindow: AuxWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Opened from Downloads or a disk image? Offer to replace the copy in Applications.
        if Self.screenshotFolder() == nil, MoveToApplications.offerIfNeeded() { return }

        installMainMenu()
        monitor.select(store.prefs.musicApp)
        store.$prefs
            .map(\.musicApp)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] app in self?.monitor.select(app) }
            .store(in: &cancellables)
        controller.start()
        overlay = OverlayWindowController(controller: controller, store: store, editor: layoutEditor)
        topBar = TopBarController(controller: controller, store: store)
        fullScreen = FullScreenController(controller: controller, store: store)
        menuBar = MenuBarController(app: self)

        // Lyrics over other apps' full-screen windows, even with the Dock icon on.
        let guardian = SpaceGuard(
            lyricWindows: { [weak self] in
                var windows: [SpaceGuard.Watched] = []
                if let window = self?.overlay?.window { windows.append((name: "floating window", window: window)) }
                if let window = self?.topBar?.window { windows.append((name: "top bar", window: window)) }
                return windows
            },
            wantsDockIcon: { [weak self] in self?.store.prefs.showInDock == true }
        )
        guardian.context = { [weak self] in self?.topBar?.statusSummary ?? "" }
        guardian.start()
        spaceGuard = guardian

        // After a sleep or a lock screen: look at the windows, Spotify and the lyrics again.
        let resume = ResumeWatcher()
        resume.onResume = { [weak self] reason in
            self?.spaceGuard?.systemResumed(reason)
            self?.controller.systemResumed(reason)
        }
        resume.start()
        resumeWatcher = resume

        HotKeyCenter.shared.onAction = { [weak self] action in
            self?.perform(action)
        }
        store.$prefs
            .map { HotKeyConfig(enabled: $0.hotKeysEnabled, bindings: $0.hotKeys, onlyWithApp: $0.hotKeysOnlyWithSpotify ? $0.musicApp.bundleID : nil) }
            .removeDuplicates()
            .sink { config in
                HotKeyCenter.shared.apply(enabled: config.enabled, bindings: config.bindings, onlyWithApp: config.onlyWithApp)
            }
            .store(in: &cancellables)

        // The Dock icon is optional: LyricBar starts as a menu bar app and only becomes a
        // regular app, with a Dock icon, if the person asks.
        store.$prefs
            .map(\.showInDock)
            .removeDuplicates()
            .sink { [weak self] show in
                let policy: NSApplication.ActivationPolicy = show ? .regular : .accessory
                if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
                self?.spaceGuard?.settingsChanged()
            }
            .store(in: &cancellables)

        // A new language: rebuild the main menu and retitle the windows that are open.
        store.$prefs
            .map(\.language)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                // Wait for the new language to be in place before reading any text.
                DispatchQueue.main.async {
                    self?.installMainMenu()
                    self?.settingsWindow?.nsWindow?.title = tr("LyricBar Settings")
                    self?.welcomeWindow?.nsWindow?.title = tr("Welcome to LyricBar")
                    self?.searchWindow?.nsWindow?.title = tr("Find Lyrics")
                }
            }
            .store(in: &cancellables)

        // `LyricBar --screenshots <folder>` renders each settings page to PNGs and
        // quits. CI uses it to check the interface without a person at the screen.
        if let folder = Self.screenshotFolder() {
            Task { await ScreenshotRunner(app: self, folder: folder).run() }
            return
        }

        if store.isFirstRun {
            showWelcome()
        }
        scheduleUpdateChecks()
    }

    private static func screenshotFolder() -> URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--screenshots"), args.indices.contains(i + 1) else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Opening LyricBar again (from Finder, Spotlight, Launchpad or its Dock icon) while it
    /// is running brings up Settings, so there is always a way in without knowing a shortcut.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    // MARK: Main menu

    /// LyricBar has no menu bar of its own, but a main menu still gives windows the usual
    /// shortcuts: ⌘V in the lyric search box, ⌘, for Settings, ⌘W, ⌘Q.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu(title: "LyricBar")
        appMenu.addItem(withTitle: tr("About LyricBar"), action: #selector(openAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Settings…"), action: #selector(openSettingsFromMenu), keyEquivalent: ",").target = self
        // The same ⌘R is also a global hotkey (Settings → Hotkeys); this one covers the case
        // where hotkeys are turned off.
        appMenu.addItem(withTitle: tr("Reload Lyrics"), action: #selector(reloadLyricsFromMenu), keyEquivalent: "r").target = self
        appMenu.addItem(withTitle: tr("Welcome Guide…"), action: #selector(openWelcomeFromMenu), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Hide LyricBar"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Quit LyricBar"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: tr("Edit"))
        edit.addItem(withTitle: tr("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: tr("Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: tr("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let window = NSMenu(title: tr("Window"))
        window.addItem(withTitle: tr("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: tr("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = window
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }

    @objc private func openAbout() {
        SettingsRouter.shared.tab = .about
        showSettings()
    }

    @objc private func openSettingsFromMenu() { showSettings() }
    @objc private func openWelcomeFromMenu() { showWelcome() }
    @objc private func reloadLyricsFromMenu() { controller.reloadLyrics() }

    // MARK: Windows

    func showSettings() {
        if settingsWindow == nil {
            let window = AuxWindow(title: tr("LyricBar Settings"), size: CGSize(width: 840, height: 640)) { [weak self] in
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

    /// The first-run guide: where LyricBar lives and what to do next.
    func showWelcome() {
        if welcomeWindow == nil {
            let window = AuxWindow(title: tr("Welcome to LyricBar"), size: CGSize(width: 560, height: 770)) { [weak self] in
                if let self {
                    WelcomeView(
                        store: self.store,
                        openSettings: { [weak self] in self?.showSettings() },
                        close: { [weak self] in self?.welcomeWindow?.close() }
                    )
                }
            }
            welcomeWindow = window
        }
        welcomeWindow?.show()
    }

    private var settingsActions: SettingsActions {
        SettingsActions(
            openSearch: { [weak self] in self?.showLyricSearch() },
            editLayout: { [weak self] in self?.startEditingLayout() },
            copyDiagnostics: { [weak self] in self?.copyDiagnostics() },
            showWelcome: { [weak self] in self?.showWelcome() },
            importLyrics: { [weak self] in self?.importLyricsFile() },
            reportProblem: { [weak self] in self?.reportProblem() },
            openFullScreen: { [weak self] in self?.fullScreen?.show() }
        )
    }

    func toggleFullScreen() {
        fullScreen?.toggle()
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

    // MARK: Updates

    /// Looks for a new version shortly after launch and every few hours after that.
    /// It only talks to this project's GitHub releases, and only if the setting is on.
    /// With "Install updates automatically" on, a new version is installed instead of asking,
    /// as soon as nothing is playing (checked every couple of minutes until then).
    private func scheduleUpdateChecks() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            while !Task.isCancelled {
                guard let self else { return }
                var waitingForQuiet = false
                if self.store.prefs.checkForUpdates {
                    await Updater.shared.checkIfDue()
                    if self.store.prefs.autoInstallUpdates {
                        if let version = Updater.shared.availableVersion {
                            if self.isQuietEnoughToRestart {
                                EventLog.shared.note("update: installing \(version) automatically")
                                await Updater.shared.installUpdate()
                            } else {
                                waitingForQuiet = true
                            }
                        }
                    } else if Updater.shared.shouldPromptForAvailableVersion() {
                        self.promptForUpdate()
                    }
                }
                try? await Task.sleep(nanoseconds: (waitingForQuiet ? 120 : 6 * 3600) * 1_000_000_000)
            }
        }
    }

    /// Restarting is fine when no song is playing and the layout isn't being edited.
    private var isQuietEnoughToRestart: Bool {
        controller.snapshot?.isPlaying != true && !layoutEditor.isEditing
    }

    func promptForUpdate() {
        guard let version = Updater.shared.availableVersion else { return }
        let alert = NSAlert()
        alert.messageText = String(format: tr("LyricBar %@ is available"), version)
        alert.informativeText = String(format: tr("You have %@. LyricBar will download the new version, replace this one and restart."), Updater.shared.currentVersion)
        alert.addButton(withTitle: tr("Update and Restart"))
        alert.addButton(withTitle: tr("Later"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            Task { await Updater.shared.installUpdate() }
        }
    }

    /// "Check for Updates…" from the menu: always answers, even when there's nothing new.
    func checkForUpdatesNow() {
        Task {
            await Updater.shared.check(userInitiated: true)
            switch Updater.shared.state {
            case .available:
                promptForUpdate()
            case .upToDate:
                let alert = NSAlert()
                alert.messageText = tr("LyricBar is up to date")
                alert.informativeText = String(format: tr("You have version %@, the latest one."), Updater.shared.currentVersion)
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            case .failed(let message):
                let alert = NSAlert()
                alert.messageText = tr("Couldn't check for updates")
                alert.informativeText = message
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            default:
                break
            }
        }
    }

    // MARK: Diagnostics

    func copyDiagnostics() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "dev"
        var out = ["LyricBar \(version)", "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"]
        out += controller.diagnosticLines()
        let p = store.prefs
        let policy = NSApp.activationPolicy() == .regular ? "regular (Dock icon)" : "accessory (no Dock icon)"
        out.append("App type: \(policy); Dock icon setting: \(p.showInDock ? "on" : "off"); Dock icon stepped aside for a full-screen Space: \(spaceGuard?.dockIconSuspended == true ? "yes" : "no")")
        out.append("Full-screen check: \(spaceGuard?.lastCheck ?? "not running")")
        out += spaceGuard?.diagnosticLines() ?? []
        out.append("Frontmost app: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown")")
        out.append("Floating lyrics: \(p.showOverlay ? "on" : "off"), hide when no lyrics: \(p.hideWhenNoLyrics ? "yes" : "no"), step aside for the top bar: \(p.hideFloatingBehindTopBar ? "yes" : "no")")
        if let overlay { out += overlay.diagnosticLines() }
        let blocked = HotKeyCenter.shared.unavailable.map(\.rawValue).sorted()
        out.append("Shortcuts: \(p.hotKeysEnabled ? "on" : "off")\(p.hotKeysOnlyWithSpotify ? " (only with \(p.musicApp.displayName) in front)" : ""); taken by another app: \(blocked.isEmpty ? "none" : blocked.joined(separator: ", "))")
        if let topBar { out += topBar.diagnosticLines() }
        out.append("Timing: lead \(String(format: "%.2f", p.lyricLead)) s, offset for all songs \(String(format: "%+.1f", p.globalOffset)) s")
        out.append("Screens: " + NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: ", "))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out.joined(separator: "\n"), forType: .string)
    }

    /// Lets the person pick a `.lrc` or `.txt` file and uses it for the song playing.
    func importLyricsFile() {
        guard controller.snapshot != nil, !controller.demoMode else {
            controller.announce(String(format: tr("Play a song in %@ first"), controller.playerName))
            return
        }
        let panel = NSOpenPanel()
        panel.title = tr("Import Lyrics File")
        panel.message = tr("Choose a .lrc file (timed lyrics) or a .txt file (words only) for the song playing.")
        panel.prompt = tr("Import")
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc"), .plainText].compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= LyricsImport.maxBytes else {
            controller.announce(tr("That file is too big to be lyrics"))
            return
        }
        var text = try? String(contentsOf: url, encoding: .utf8)
        if text == nil {
            var used = String.Encoding.utf8
            text = try? String(contentsOf: url, usedEncoding: &used)
        }
        guard let text, controller.importLyrics(fileText: text) else {
            controller.announce(tr("No lyrics found in that file"))
            return
        }
        EventLog.shared.note("lyrics: imported from a file (\(url.lastPathComponent))")
    }

    /// Opens a pre-filled GitHub issue, with the diagnostics already on the clipboard.
    func reportProblem() {
        copyDiagnostics()
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let body = """
        **What happened?**


        **What did you expect?**


        **Diagnostics** (LyricBar copied these to your clipboard; paste them between the lines below)

        ```

        ```

        LyricBar \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        """
        var parts = URLComponents(string: "https://github.com/ethanyen-nthu/LyricBar/issues/new")
        parts?.queryItems = [URLQueryItem(name: "body", value: body)]
        if let url = parts?.url { NSWorkspace.shared.open(url) }
        controller.announce(tr("Diagnostics copied. Paste them into the report."))
    }

    func showLyricSearch() {
        // A fresh window each time so the fields prefill from the current song.
        let window = AuxWindow(title: tr("Find Lyrics"), size: CGSize(width: 600, height: 500)) { [weak self] in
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
        case .openSettings: showSettings()
        case .toggleTopBar: store.prefs.showTopBar.toggle()
        case .toggleFullScreen: toggleFullScreen()
        case .reloadLyrics: controller.reloadLyrics()
        case .copyDiagnostics:
            // Works with a full-screen app in front, where the menu bar icon is out of reach.
            copyDiagnostics()
            NSSound(named: NSSound.Name("Pop"))?.play()
            controller.announce(tr("Diagnostics copied"))
        }
    }
}

private struct HotKeyConfig: Equatable {
    var enabled: Bool
    var bindings: [String: HotKeyBinding]
    var onlyWithApp: String?
}
