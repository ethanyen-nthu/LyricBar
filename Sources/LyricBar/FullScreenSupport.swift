import AppKit

// Everything that decides whether a lyric window can be seen over another app's
// full-screen window lives here, so the floating window, the top bar and the layout
// palette can't drift apart.

extension NSWindow.CollectionBehavior {
    /// On every desktop and, when asked, over other apps' full-screen windows.
    ///
    /// A full-screen app gets a Space of its own. `canJoinAllSpaces` and `fullScreenAuxiliary`
    /// are not enough on their own: since macOS 13 a window also has to say it may join other
    /// applications' Spaces, which is `canJoinAllApplications`.
    static func lyricPanel(overFullscreen: Bool) -> NSWindow.CollectionBehavior {
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if overFullscreen {
            behavior.insert(.fullScreenAuxiliary)
            if #available(macOS 13.0, *) { behavior.insert(.canJoinAllApplications) }
        }
        return behavior
    }
}

extension NSWindow.Level {
    /// Windows at the status-bar or floating level sit below a full-screen app's content.
    /// Apple's own advice for overlays is the screen saver level.
    static let lyricsOverFullscreen = NSWindow.Level.screenSaver
}

/// Asks the Window Server, which knows what is really on screen, instead of AppKit.
enum WindowProbe {
    /// True when the window is drawn on a Space that is showing right now.
    static func isOnScreen(_ window: NSWindow) -> Bool {
        guard window.windowNumber > 0,
              let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let number = UInt32(window.windowNumber)
        return infos.contains { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number }
    }
}

/// A Mac app with a Dock icon is a "regular" app, and macOS keeps regular apps' windows out
/// of other apps' full-screen Spaces on some versions. Apps without a Dock icon aren't held
/// back. So when the person has the Dock icon on and a lyric window doesn't show up in a
/// full-screen Space, the icon steps out of the Dock for as long as that Space is showing
/// and comes back when they leave it.
@MainActor
final class SpaceGuard {
    private let lyricWindows: () -> [NSWindow]
    private let wantsDockIcon: () -> Bool
    private var pendingCheck: Task<Void, Never>?
    private var observing = false

    /// True while the Dock icon has stepped aside.
    private(set) var dockIconSuspended = false
    /// What the last check found, for the diagnostics report.
    private(set) var lastCheck = "no Space change seen yet"

    init(lyricWindows: @escaping () -> [NSWindow], wantsDockIcon: @escaping () -> Bool) {
        self.lyricWindows = lyricWindows
        self.wantsDockIcon = wantsDockIcon
    }

    func start() {
        guard !observing else { return }
        observing = true
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
    }

    /// The Dock setting changed (or something else worth looking again at).
    func settingsChanged() {
        if !wantsDockIcon() {
            dockIconSuspended = false
            cancelPending()
            return
        }
        scheduleCheck(after: 0.6)
    }

    @objc private func spaceChanged() {
        // Bring the lyric windows to the front of the Space that just appeared.
        for window in lyricWindows() where window.isVisible { window.orderFrontRegardless() }
        guard wantsDockIcon() else {
            lastCheck = "Space changed, Dock icon is off"
            return
        }
        // Try as a regular app again first; the check below undoes it if that hides the lyrics.
        if dockIconSuspended {
            NSApp.setActivationPolicy(.regular)
            dockIconSuspended = false
        }
        scheduleCheck(after: 0.6)
    }

    private func scheduleCheck(after delay: TimeInterval) {
        cancelPending()
        pendingCheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    private func cancelPending() {
        pendingCheck?.cancel()
        pendingCheck = nil
    }

    private func check() {
        pendingCheck = nil
        guard wantsDockIcon() else { return }
        let shown = lyricWindows().filter(\.isVisible)
        guard !shown.isEmpty else {
            lastCheck = "no lyric window is showing"
            return
        }
        let missing = shown.filter { !WindowProbe.isOnScreen($0) }
        if missing.isEmpty {
            lastCheck = "lyric windows are on screen"
            return
        }
        guard NSApp.activationPolicy() == .regular else {
            lastCheck = "\(missing.count) lyric window(s) not on screen even without a Dock icon"
            return
        }
        NSApp.setActivationPolicy(.accessory)
        dockIconSuspended = true
        lastCheck = "\(missing.count) lyric window(s) were hidden in this Space, so the Dock icon stepped aside"
        for window in shown { window.orderFrontRegardless() }
    }
}
