// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import LyricBarCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = PreferencesStore.shared
    let monitor = PlayerMonitor()
    let layoutEditor = LayoutEditor()
    private(set) lazy var controller = LyricsController(
        monitor: monitor, store: store,
        songTimings: Self.screenshotFolder() == nil && Self.selfTestReport() == nil ? nil : SongTimingStore(file: nil)
    )

    private(set) var overlay: OverlayWindowController?
    private var topBar: TopBarController?
    private(set) var fullScreen: FullScreenController?
    private(set) var lockLyrics: LockLyricsController?
    private(set) var lockPositionEditor: LockPositionEditor?
    private var menuBar: MenuBarController?
    private var spaceGuard: SpaceGuard?
    private var resumeWatcher: ResumeWatcher?
    private var settingsWindow: AuxWindow?
    private var welcomeWindow: AuxWindow?
    private var searchWindow: AuxWindow?
    private var syncWindow: AuxWindow?
    private var cancellables = Set<AnyCancellable>()
    /// The last app other than LyricBar that was in front, for the hide list.
    private var lastFrontBundleID: String?
    private var idleTimer: Timer?
    /// Idle full-screen: whether the view on screen was opened by the idle rule, and whether it
    /// may open again (not until the Mac has been used since).
    private var idleOpened = false
    /// While a full screen that idle opened is up: a quick look for the first key or movement, and
    /// the app that was in front before it opened, to hand the screen back to.
    private var awayTimer: Timer?
    private var awayPreviousApp: NSRunningApplication?
    private var idleArmed = true
    /// Lyrics over the lock screen: whether the Mac is locked, whether the view on screen was
    /// opened by the lock, and whether the person has touched the Mac since it locked.
    private var screenLocked = false
    private var lockOpened = false
    private var lockTouched = false
    /// When and how the lock state last changed, and how often the look at the session disagreed in a row.
    private var lockSeenBy = "no lock or unlock seen since LyricBar started"
    private var lockedSince: Date?
    private var lockPollDisagreements = 0
    private var equalizerTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // The Dock shows whichever icon macOS cached for the app, which after an update can be the
        // old one. Set the one in the app, so it is always the current icon. Not when the app has the
        // macOS 26 icon (Assets.car): the system draws that one itself, and this flat copy would
        // make the Dock's icon differ from Finder's.
        let hasSystemIcon = Bundle.main.url(forResource: "Assets", withExtension: "car") != nil
        if !hasSystemIcon, Self.screenshotFolder() == nil, Self.selfTestReport() == nil, let icon = NSImage(named: "AppIcon") {
            NSApp.applicationIconImage = icon
        }

        // Opened from Downloads or a disk image? Offer to replace the copy in Applications.
        if Self.screenshotFolder() == nil, Self.selfTestReport() == nil, MoveToApplications.offerIfNeeded() { return }

        installMainMenu()
        monitor.followPlayingApp = store.prefs.followPlayingApp
        monitor.onFollowSuggestion = { [weak self] other in
            guard let self else { return }
            // Through the setting, so the picker follows and the choice is kept.
            self.store.prefs.musicApp = other
            self.controller.announce(String(format: tr("Now following %@, it's the one playing"), other.displayName))
        }
        if Self.screenshotFolder() == nil, Self.selfTestReport() == nil {
            // Older versions fetched it unasked. Where it is already, it stays in use, and the setting says so.
            if SpeechModelStore.isLeftFromBefore() { store.prefs.getSpeechModel = true }
            SpeechModelStore.shared.follow(store.$prefs.map(\.getSpeechModel).eraseToAnyPublisher())
        }
        store.$prefs
            .map(\.followPlayingApp)
            .removeDuplicates()
            .sink { [weak self] on in self?.monitor.followPlayingApp = on }
            .store(in: &cancellables)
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
        topBar?.fullScreenShowing = { [weak self] in self?.fullScreen?.isShowing == true }
        fullScreen = FullScreenController(controller: controller, store: store)
        lockLyrics = LockLyricsController(controller: controller, store: store)
        lockPositionEditor = LockPositionEditor(store: store)
        menuBar = MenuBarController(app: self)
        // Test runs show the settings with effects switched on; they must not touch the machine's sound.
        if Self.screenshotFolder() == nil, Self.selfTestReport() == nil {
            SoundEffects.shared.attach(store: store, controller: controller)
        } else {
            SoundEffects.shared.followSongs(store: store, controller: controller)
        }

        // Lyrics over other apps' full-screen windows, even with the Dock icon on.
        let guardian = SpaceGuard(
            lyricWindows: { [weak self] in
                var windows: [SpaceGuard.Watched] = []
                // The floating window is only expected in a full-screen Space when it is set to go there.
                if let window = self?.overlay?.window, self?.store.prefs.showOverFullscreen == true {
                    windows.append((name: "floating window", window: window))
                }
                if let window = self?.topBar?.window { windows.append((name: "top bar", window: window)) }
                return windows
            },
            wantsDockIcon: { [weak self] in self?.store.prefs.showInDock == true }
        )
        guardian.context = { [weak self] in self?.topBar?.statusSummary ?? "" }
        guardian.isPaused = { [weak self] in self?.screenLocked == true }
        guardian.start()
        spaceGuard = guardian

        // After a sleep or a lock screen: look at the windows, Spotify and the lyrics again.
        let resume = ResumeWatcher()
        resume.onResume = { [weak self] reason in
            self?.spaceGuard?.systemResumed(reason)
            self?.controller.systemResumed(reason)
            self?.lockLyrics?.reassert()
        }
        resume.start()
        resumeWatcher = resume

        HotKeyCenter.shared.onAction = { [weak self] action in
            self?.perform(action)
        }
        // Switching LyricBar off closes whatever it has on screen.
        store.$prefs
            .map(\.appEnabled)
            .removeDuplicates()
            .sink { [weak self] on in
                guard !on else { return }
                self?.fullScreen?.hide()
                self?.lockOpened = false
                self?.idleOpened = false
            }
            .store(in: &cancellables)
        store.$prefs
            .map { HotKeyConfig(enabled: $0.hotKeysEnabled && $0.appEnabled, bindings: $0.hotKeys, onlyWithApp: $0.hotKeysOnlyWithSpotify ? $0.musicApp.bundleID : nil) }
            .removeDuplicates()
            .sink { config in
                HotKeyCenter.shared.apply(enabled: config.enabled, bindings: config.bindings, onlyWithApp: config.onlyWithApp)
            }
            .store(in: &cancellables)

        // The Dock icon is on by default (a regular app, easy to find, in ⌘Tab) and can be switched
        // off in Settings, which makes LyricBar a menu bar app only.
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

        // `LyricBar --self-test <report.md>` runs the app through its features and writes a
        // pass/fail report (see SelfTest.swift). CI uses it.
        if let report = Self.selfTestReport() {
            Task { await SelfTestRunner(app: self, reportURL: report).run() }
            return
        }

        startFrontAppWatcher()
        startIdleWatcher()
        startLockWatcher()
        startEqualizerSync()

        if store.isFirstRun {
            showWelcome()
        }
        if Self.screenshotFolder() == nil, Self.selfTestReport() == nil { switchOnAutomaticUpdatesOnce() }
        scheduleUpdateChecks()
        // An update that could not replace the app says so now, instead of the app coming back unchanged.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if UpdateOutcome.takeFailure() { UpdateOutcome.explainFailure() }
            // One that did says so too.
            if let from = UserDefaults.standard.string(forKey: Updater.updatedFromKey) {
                UserDefaults.standard.removeObject(forKey: Updater.updatedFromKey)
                if from != Updater.shared.currentVersion {
                    self.controller.announce(String(format: tr("LyricBar updated to %@"), Updater.shared.currentVersion))
                }
            }
        }
    }

    /// A run that checks the app or takes its pictures, and keeps nothing.
    static var isForTesting: Bool { screenshotFolder() != nil || selfTestReport() != nil }

    private static func selfTestReport() -> URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--self-test"), args.indices.contains(i + 1) else { return nil }
        return URL(fileURLWithPath: args[i + 1])
    }

    /// The windows and menu the self-test looks at.
    var testingWindows: (settings: NSWindow?, welcome: NSWindow?, search: NSWindow?, sync: NSWindow?, topBar: NSWindow?) {
        (settingsWindow?.nsWindow, welcomeWindow?.nsWindow, searchWindow?.nsWindow, syncWindow?.nsWindow, topBar?.window)
    }

    func testingPanel() -> PlayerPanelView? { menuBar?.testingPanelView() }
    func testingClickStyle() -> (hasMenu: Bool, hasAction: Bool)? { menuBar?.testingClickStyle() }

    func testingMenu() -> NSMenu? {
        guard let menuBar else { return nil }
        let menu = NSMenu()
        menuBar.menuNeedsUpdate(menu)
        return menu
    }

    private static func screenshotFolder() -> URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--screenshots"), args.indices.contains(i + 1) else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The apps' own sound comes back at once, not when macOS notices LyricBar has gone.
        SoundEffects.shared.stop()
        controller.songTimings.saveNow()
        // A YouTube tab LyricBar slowed down or sped up goes back to normal speed.
        controller.browser.restoreSpeed(wait: 2.5)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Opening LyricBar again (from Finder, Spotlight, Launchpad or its Dock icon) while it
    /// is running brings up Settings, so there is always a way in without knowing a shortcut.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menuBar?.showIconAgain()
        showSettings()
        return true
    }

    /// `lyricbar://` links from Shortcuts, Stream Deck, Raycast and the like.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let command = LyricBarURL.parse(url) else {
                EventLog.shared.note("ignored a link LyricBar doesn't know: \(url.absoluteString.prefix(80))")
                continue
            }
            run(command)
        }
    }

    private func run(_ command: LyricBarURL.Command) {
        func resolved(_ value: LyricBarURL.Switch, current: Bool) -> Bool {
            switch value {
            case .on: return true
            case .off: return false
            case .toggle: return !current
            }
        }
        switch command {
        case .fullScreen(let value):
            let showing = fullScreen?.isShowing == true
            if resolved(value, current: showing) != showing { toggleFullScreen() }
        case .floatingLyrics(let value):
            store.prefs.showOverlay = resolved(value, current: store.prefs.showOverlay)
        case .topBar(let value):
            store.prefs.showTopBar = resolved(value, current: store.prefs.showTopBar)
        case .power(let value):
            store.prefs.appEnabled = resolved(value, current: store.prefs.appEnabled)
        case .reload:
            controller.reloadLyrics()
        case .offset(let seconds):
            controller.nudgeOffset(by: seconds)
        case .settings:
            showSettings()
        }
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
        SettingsRouter.shared.tab = .app
        showSettings()
    }

    @objc private func openSettingsFromMenu() { showSettings() }
    @objc private func openWelcomeFromMenu() { showWelcome() }
    @objc private func reloadLyricsFromMenu() { controller.reloadLyrics() }

    // MARK: Windows

    func showSettings(_ tab: SettingsTab? = nil) {
        if let tab { SettingsRouter.shared.tab = tab }
        if settingsWindow == nil {
            let window = AuxWindow(title: tr("LyricBar Settings"), size: CGSize(width: 840, height: 700)) { [weak self] in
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
            let window = AuxWindow(title: tr("Welcome to LyricBar"), size: CGSize(width: 560, height: 810)) { [weak self] in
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
            openFullScreen: { [weak self] in self?.fullScreen?.show() },
            arrangeFullScreen: { [weak self] in self?.fullScreen?.show(arranging: true) },
            syncLyrics: { [weak self] in self?.showSyncEditor() },
            exportSettings: { [weak self] in self?.exportSettings() },
            importSettings: { [weak self] in self?.importSettings() },
            placeLockLyrics: { [weak self] in self?.lockPositionEditor?.begin() }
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

    // MARK: Hiding in chosen apps

    /// Keeps the lyrics out of the apps on the hide list (a video call, a presentation) for as
    /// long as one of them is in front. LyricBar's own windows don't count, so Settings can be
    /// used to change the list.
    private func startFrontAppWatcher() {
        lastFrontBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let id = app?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return }
                self?.lastFrontBundleID = id
                self?.updateFrontAppHiding()
            }
            .store(in: &cancellables)
        store.$prefs
            .map(\.hideInApps)
            .removeDuplicates()
            .sink { [weak self] _ in
                // Run after the new list is in place.
                DispatchQueue.main.async { self?.updateFrontAppHiding() }
            }
            .store(in: &cancellables)
    }

    private func updateFrontAppHiding() {
        controller.setFrontAppHidden(FrontAppRule.hides(
            frontBundleID: lastFrontBundleID,
            chosen: store.prefs.hideInApps,
            ownBundleID: Bundle.main.bundleIdentifier
        ))
    }

    // MARK: Full-screen after a quiet spell

    /// Looks every few seconds at how long it has been since the Mac was last used. With the
    /// setting on, music playing and the Mac left alone long enough, full-screen lyrics open;
    /// the first key, click or movement closes them again.
    private func startIdleWatcher() {
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkIdle() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    /// Seconds since the Mac was last used. With `anyKind`, any movement, key or click counts; otherwise
    /// only a key press, a click or a scroll does, so a bumped desk or a drifting cursor does not.
    private static func secondsSinceInput(anyKind: Bool) -> TimeInterval {
        if anyKind, let any = CGEventType(rawValue: ~0) {
            return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
        }
        let deliberate: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        return deliberate.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }

    /// The full-screen view idle opened is up: look ten times a second, not every two, for the first
    /// sign the person is back, so it goes away at once.
    private func startAwayWatch() {
        fullScreen?.swallowsKeys = true
        awayTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkAwayTouch() }
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        awayTimer = timer
    }

    private func checkAwayTouch() {
        guard idleOpened, fullScreen?.isShowing == true else {
            awayTimer?.invalidate()
            awayTimer = nil
            fullScreen?.swallowsKeys = false
            return
        }
        guard Self.secondsSinceInput(anyKind: store.prefs.fullScreenIdleExitOnMove) < 0.35 else { return }
        EventLog.shared.note("the Mac was touched: closing the full-screen lyrics idle opened, at once")
        closeAwayFullScreen()
    }

    /// Takes the away view down and gives the screen back to the app that was in front.
    private func closeAwayFullScreen() {
        awayTimer?.invalidate()
        awayTimer = nil
        fullScreen?.hide()
        fullScreen?.swallowsKeys = false
        idleOpened = false
        idleArmed = true
        if let previous = awayPreviousApp, !previous.isTerminated {
            previous.activate(options: [])
        }
        awayPreviousApp = nil
    }

    // MARK: Full-screen over the lock screen

    /// macOS posts these when the screen locks and unlocks. They are not documented, but every
    /// app that reacts to the lock screen listens for them.
    private func startLockWatcher() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.screenLockChanged(locked: true, source: "the macOS notification") }
        }
        center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.screenLockChanged(locked: false, source: "the macOS notification") }
        }
    }

    /// True while the session says the screen is locked. This is a second way to know, for the case
    /// that the notification does not arrive.
    private static func sessionIsLocked() -> Bool {
        guard let info = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (info["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true
    }

    private func screenLockChanged(locked: Bool, source: String) {
        guard locked != screenLocked else { return }
        screenLocked = locked
        lockTouched = false
        let when = Date.now.formatted(date: .omitted, time: .standard)
        lockSeenBy = "\(locked ? "locked" : "unlocked") at \(when), seen by \(source)"
        let displayAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        var stayed = ""
        if locked {
            lockedSince = Date()
        } else if let since = lockedSince {
            stayed = String(format: ", locked for %.0f s", Date().timeIntervalSince(since))
            lockedSince = nil
        }
        EventLog.shared.note("the screen \(locked ? "locked" : "unlocked") (seen by \(source); display \(displayAsleep ? "asleep" : "awake")\(stayed))")
        let wantsWindows = store.prefs.fullScreenOnLockScreen || store.prefs.lockScreenMiddle
        spaceGuard?.lockChanged(locked: locked, stepAside: wantsWindows)
        lockLyrics?.setLocked(locked)
        topBar?.setScreenLocked(locked)
        if !locked, lockOpened {
            fullScreen?.hide()
            lockOpened = false
        }
    }

    /// For the self-test: run the lock-screen check as if the Mac had been left alone for `idle` seconds,
    /// and say whether the full-screen view opened.
    func lockIdleCheckForTesting(idle: TimeInterval) -> Bool {
        checkLock(idle: idle)
        return fullScreen?.isShowing == true
    }

    /// For the self-test: pretend the Mac locked or unlocked.
    func simulateLockForTesting(_ locked: Bool) {
        screenLockChanged(locked: locked, source: "the self-test")
    }

    private func checkLock(idle: TimeInterval) {
        guard screenLocked || lockOpened else { return }
        let showing = fullScreen?.isShowing == true
        let action = LockScreenLyrics.action(
            // One or the other: with lyrics in the middle, the screen never switches to the full-screen view.
            enabled: store.prefs.fullScreenOnLockScreen && !store.prefs.lockScreenMiddle,
            locked: screenLocked,
            playing: controller.snapshot?.isPlaying == true && !controller.demoMode,
            showing: showing,
            shownByLock: lockOpened,
            touchedSinceLock: lockTouched,
            idle: idle
        )
        switch action {
        case .open:
            EventLog.shared.note("locked and idle for \(Int(idle)) s with music playing: showing the lyrics over the lock screen")
            fullScreen?.show(overLockScreen: true)
            lockOpened = true
            lockLyrics?.covered = true
            // Write down whether the system really draws it, a moment after and a while after.
            Task { @MainActor [weak self] in
                for delay in [1.0, 4.0] {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    guard let self, self.lockOpened else { return }
                    EventLog.shared.note("lock screen, \(Int(delay)) s after opening: \(self.fullScreen?.drawnReport() ?? "no full-screen controller")")
                }
            }
        case .close:
            EventLog.shared.note("the Mac was touched or unlocked: taking the lyrics off the lock screen")
            fullScreen?.hide()
            lockOpened = false
            lockLyrics?.covered = false
            if screenLocked { lockTouched = true }
        case .nothing:
            break
        }
    }

    private func checkIdle() {
        let p = store.prefs
        guard let anyInput = CGEventType(rawValue: ~0) else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        // Look at the session too: when it disagrees with what the notifications said twice in a row, believe it.
        let sessionLocked = Self.sessionIsLocked()
        if sessionLocked != screenLocked {
            lockPollDisagreements += 1
            if lockPollDisagreements >= 2 {
                lockPollDisagreements = 0
                screenLockChanged(locked: sessionLocked, source: "looking at the session (no notification came)")
            }
        } else {
            lockPollDisagreements = 0
        }
        checkLock(idle: idle)
        let showing = fullScreen?.isShowing == true
        let action = IdleFullScreen.action(
            enabled: p.fullScreenWhenIdle,
            idle: idle,
            threshold: Double(p.fullScreenIdleMinutes) * 60,
            playing: controller.snapshot?.isPlaying == true && !controller.demoMode,
            fullScreenShowing: showing,
            openedByIdle: idleOpened,
            armed: idleArmed,
            touchIdle: Self.secondsSinceInput(anyKind: p.fullScreenIdleExitOnMove)
        )
        switch action {
        case .open:
            EventLog.shared.note("idle for \(Int(idle)) s with music playing: opening full-screen lyrics")
            let front = NSWorkspace.shared.frontmostApplication
            awayPreviousApp = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front
            fullScreen?.show()
            idleOpened = true
            idleArmed = false
            startAwayWatch()
        case .close:
            EventLog.shared.note("the Mac is in use again: closing the full-screen lyrics idle opened")
            closeAwayFullScreen()
        case .nothing:
            if idle < 2 {
                idleArmed = true
                if !showing { idleOpened = false }
            }
        }
    }

    // MARK: Apple Music equalizer

    /// Sends the chosen sound to Music's equalizer whenever the setting changes (after a short
    /// pause, so dragging a slider doesn't send every step). Nothing is sent at launch: Music
    /// keeps the equalizer as it was left.
    private func startEqualizerSync() {
        store.$prefs
            .map { EqualizerChoice(mode: $0.musicEQMode, bands: $0.musicEQBands) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] choice in self?.scheduleEqualizer(choice) }
            .store(in: &cancellables)
    }

    private func scheduleEqualizer(_ choice: EqualizerChoice) {
        equalizerTask?.cancel()
        equalizerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self else { return }
            // Telling Music to do something would open it, so a closed Music is left alone.
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: MusicApp.appleMusic.bundleID).isEmpty else {
                self.controller.announce(tr("Open Apple Music to change its equalizer"))
                return
            }
            let outcome: MusicControl.Outcome
            if choice.mode == "off" {
                outcome = await MusicControl.disableEqualizer()
            } else {
                outcome = await MusicControl.applyEqualizer(bands: choice.bands)
            }
            switch outcome {
            case .done:
                EventLog.shared.note("Music equalizer: \(choice.mode)")
            case .denied:
                EventLog.shared.note("Music equalizer: LyricBar isn't allowed to control Music")
                self.controller.announce(tr("Allow LyricBar to control Music: System Settings, Privacy & Security, Automation"))
            case .failed(let message):
                EventLog.shared.note("Music equalizer failed: \(message)")
                self.controller.announce(tr("Couldn't change Music's equalizer"))
            }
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
            // When a new version was first found while a song was playing, and when an automatic
            // install last failed (so a failure is not retried every few minutes).
            var pendingSince: Date?
            var retryAfter = Date.distantPast
            while !Task.isCancelled {
                guard let self else { return }
                var waitingForQuiet = false
                if self.store.prefs.checkForUpdates {
                    // Checks only if a few hours have passed since the last look.
                    await Updater.shared.checkIfDue()
                    if self.store.prefs.autoInstallUpdates {
                        if let version = Updater.shared.availableVersion, Date() >= retryAfter {
                            let since = pendingSince ?? Date()
                            pendingSince = since
                            // Not in the middle of a song, unless it has been waiting half an hour
                            // because something is always playing: the restart takes a couple of
                            // seconds and the music itself carries on.
                            let waitedLong = Date().timeIntervalSince(since) > 30 * 60 && !self.layoutEditor.isEditing
                            if self.isQuietEnoughToRestart || waitedLong {
                                EventLog.shared.note("update: installing \(version) automatically")
                                await Updater.shared.installUpdate()
                                // Still here: it did not install.
                                pendingSince = nil
                                retryAfter = Date().addingTimeInterval(24 * 3600)
                            } else {
                                waitingForQuiet = true
                            }
                        } else if Updater.shared.availableVersion == nil {
                            pendingSince = nil
                        }
                    } else if Updater.shared.shouldPromptForAvailableVersion() {
                        self.promptForUpdate()
                    }
                }
                try? await Task.sleep(nanoseconds: (waitingForQuiet ? 120 : 600) * 1_000_000_000)
            }
        }
    }

    /// Automatic installs used to be off unless switched on, so most copies never updated by
    /// themselves. Once, a copy that checks for updates but had it off is switched to on, and says so.
    private func switchOnAutomaticUpdatesOnce() {
        let key = "LyricBar.automaticUpdatesDefaultedOn"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard !store.isFirstRun, store.prefs.checkForUpdates, !store.prefs.autoInstallUpdates else { return }
        store.prefs.autoInstallUpdates = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.controller.announce(tr("LyricBar now installs updates by itself, after checking them. You can turn that off in General."))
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
        out.append(menuBar?.iconReport() ?? "Menu bar icon: not set up")
        out.append("App type: \(policy); Dock icon setting: \(p.showInDock ? "on" : "off")\(p.dockDefaultApplied ? "" : " (new default not yet applied)"); Dock icon stepped aside for a full-screen Space: \(spaceGuard?.dockIconSuspended == true ? "yes" : "no")")
        out.append("Lock screen lyrics in the middle: \(lockLyrics?.report() ?? "not set up")")
        out.append("Lock screen: full-screen lyrics \(p.fullScreenOnLockScreen ? "on" : "off"), lyrics in the middle \(p.lockScreenMiddle ? "on" : "off"); window layer above the lock screen: \(LockScreenSpace.shared.status); locked now: \(screenLocked ? "yes" : "no"), session says: \(Self.sessionIsLocked() ? "locked" : "unlocked"); last change: \(lockSeenBy)")
        out.append("Full-screen check: \(spaceGuard?.lastCheck ?? "not running")")
        out += spaceGuard?.diagnosticLines() ?? []
        out.append("Frontmost app: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown")")
        out.append("Floating lyrics: \(p.showOverlay ? "on" : "off"), hide when no lyrics: \(p.hideWhenNoLyrics ? "yes" : "no"), step aside for the top bar: \(p.hideFloatingBehindTopBar ? "yes" : "no")")
        if let overlay { out += overlay.diagnosticLines() }
        let blocked = HotKeyCenter.shared.unavailable.map(\.rawValue).sorted()
        out.append("Shortcuts: \(p.hotKeysEnabled ? "on" : "off")\(p.hotKeysOnlyWithSpotify ? " (only with \(p.musicApp.displayName) in front)" : ""); taken by another app: \(blocked.isEmpty ? "none" : blocked.joined(separator: ", "))")
        if let topBar { out += topBar.diagnosticLines() }
        out.append(AudioOutputReport.line())
        out.append(SoundEffects.shared.restartSummary())
        let effects = SoundEffects.shared.status
        out.append("Sound effects: equalizer \(p.audioEffects.equalizerOn ? "on" : "off"), bass boost \(p.audioEffects.bassOn ? "\(Int(p.audioEffects.bassAmount * 100))%" : "off"), harmony \(p.audioEffects.harmonyOn ? "\(p.audioEffects.harmony.rawValue) \(Int(p.audioEffects.harmonyAmount * 100))%" : "off"), 8D \(p.audioEffects.eightDOn ? "on" : "off"), reverb \(p.audioEffects.reverbOn ? "on" : "off"), lo-fi \(p.audioEffects.lofiOn ? "on" : "off"), muffled \(p.audioEffects.muffleOn ? "on" : "off"), vocal remover \(p.audioEffects.vocalCutOn ? "on" : "off"), wider \(p.audioEffects.wideOn ? "on" : "off"), pitch \(p.audioEffects.pitchOn ? MusicalKey.signed(SoundEffects.shared.semitones) + (p.audioEffects.pitchToKey ? " to reach " + MusicalKey.name(p.audioEffects.pitchKey) + " major" : "") : "off"), block noise \(p.audioEffects.blockNoiseOn ? "lift \(Int(p.audioEffects.quietLift * 100))%, \(p.audioEffects.background.rawValue)" : "off"), video speed \(p.browserSpeedOn ? String(format: "%.2fx", p.browserSpeed) : "off"), status \(effects); sound bars: \(p.soundBars.rawValue), \(SoundBars.shared.status)")
        if p.audioEffects.isOn, p.audioEffects.paused { out.append("Sound effects: all off for now with the one switch") }
        if p.audioEffects.isOn {
            if let level = SoundEffects.shared.level {
                out.append(String(format: "Sound level: music %.1f dB, with effects %.1f dB (%+.1f dB); loudest peaks %.1f to %.1f dB; keep volume steady %@, giving back %.1f dB",
                                  level.inputDB, level.outputDB, level.change, level.inputPeakDB, level.outputPeakDB,
                                  p.audioEffects.keepVolume ? "on" : "off", SoundEffects.shared.givingBack))
            } else {
                out.append("Sound level: not measured (nothing was playing in the last few seconds); keep volume steady \(p.audioEffects.keepVolume ? "on" : "off")")
            }
        }
        let updateLog = UpdateOutcome.logTail(lines: 6)
        out.append(updateLog.isEmpty ? "Last update log: none" : "Last update log:\n" + updateLog.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n"))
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

    /// The window where the person times a song's lyrics by tapping along.
    func showSyncEditor() {
        guard controller.snapshot != nil, !controller.demoMode else {
            controller.announce(String(format: tr("Play a song in %@ first"), controller.playerName))
            return
        }
        // A fresh window each time, so it starts from the song playing now.
        let window = AuxWindow(title: tr("Time the lyrics yourself"), size: CGSize(width: 600, height: 560)) { [weak self] in
            if let self {
                SyncEditorView(controller: self.controller, onClose: { [weak self] in
                    self?.syncWindow?.close()
                })
            }
        }
        syncWindow?.close()
        syncWindow = window
        window.show()
    }

    // MARK: Settings file

    /// Saves the look, hotkeys and per-song timings to a file the person chooses.
    func exportSettings() {
        guard let data = try? JSONEncoder().encode(store.prefs),
              let file = SettingsBackup.wrap(
                preferencesJSON: data,
                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
              ) else {
            controller.announce(tr("Couldn't save the settings"))
            return
        }
        let panel = NSSavePanel()
        panel.title = tr("Export Settings")
        panel.nameFieldStringValue = "LyricBar settings.json"
        panel.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try file.write(to: url, options: .atomic)
            EventLog.shared.note("settings: exported")
            controller.announce(tr("Settings exported"))
        } catch {
            controller.announce(tr("Couldn't save the settings"))
        }
    }

    /// Replaces the settings with those in a file made by Export Settings, after asking.
    func importSettings() {
        let panel = NSOpenPanel()
        panel.title = tr("Import Settings")
        panel.message = tr("Choose a settings file made by LyricBar's Export Settings.")
        panel.prompt = tr("Import")
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= SettingsBackup.maxBytes,
              let data = try? Data(contentsOf: url),
              let inner = SettingsBackup.unwrap(data),
              let imported = try? JSONDecoder().decode(Preferences.self, from: inner) else {
            let alert = NSAlert()
            alert.messageText = tr("That isn't a LyricBar settings file")
            alert.informativeText = tr("Nothing was changed.")
            alert.runModal()
            return
        }
        let alert = NSAlert()
        alert.messageText = tr("Replace your settings?")
        alert.informativeText = tr("Your look, hotkeys and per-song timings will be replaced by the ones in this file. This can't be undone.")
        alert.addButton(withTitle: tr("Replace"))
        alert.addButton(withTitle: tr("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.prefs = imported
        EventLog.shared.note("settings: imported from a file")
        controller.announce(tr("Settings imported"))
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

    /// All sound effects off, or back on as they were.
    func toggleSound() {
        guard store.prefs.audioEffects.isOn else {
            controller.announce(tr("No sound effect is switched on"))
            return
        }
        store.prefs.audioEffects.paused.toggle()
        controller.announce(store.prefs.audioEffects.paused ? tr("Sound effects off") : tr("Sound effects on"))
    }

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
        case .toggleSound: toggleSound()
        case .reloadLyrics: controller.reloadLyrics()
        case .copyDiagnostics:
            // Works with a full-screen app in front, where the menu bar icon is out of reach.
            copyDiagnostics()
            NSSound(named: NSSound.Name("Pop"))?.play()
            controller.announce(tr("Diagnostics copied"))
        }
    }
}

private struct EqualizerChoice: Equatable {
    var mode: String
    var bands: [Double]
}

private struct HotKeyConfig: Equatable {
    var enabled: Bool
    var bindings: [String: HotKeyBinding]
    var onlyWithApp: String?
}
