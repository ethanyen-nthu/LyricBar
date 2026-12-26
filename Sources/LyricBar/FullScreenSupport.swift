// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore
import SwiftUI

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

    /// Of these windows, the ones the system is not drawing right now. One look at the window
    /// list serves them all. When the list can't be read, none are reported: a guess that a
    /// window is missing would only make the guard fiddle with windows that are fine.
    static func notDrawn(_ windows: [NSWindow]) -> [NSWindow] {
        guard !windows.isEmpty,
              let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let drawn = Set(infos.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
        return windows.filter { $0.windowNumber <= 0 || !drawn.contains(UInt32($0.windowNumber)) }
    }
}

/// Whether a window is up. SwiftUI goes on drawing in a window that is ordered out, word by word, for nobody.
@MainActor
final class WindowShown: ObservableObject {
    @Published var isShown = false
}

/// Draws its content only while the window is up.
struct WhileShown<Content: View>: View {
    @ObservedObject var window: WindowShown
    let content: Content

    var body: some View {
        if window.isShown { content } else { Color.clear }
    }
}

/// Keeps the lyric windows on screen when the Space changes, and writes down what happened.
///
/// A full-screen app gets a Space of its own, and a window only follows into it if macOS
/// agrees to draw it there. When the Space changes this looks again a few times while the
/// Space slides in, asks the Window Server whether each lyric window is really drawn, and
/// orders in the ones that aren't. It also covers a Dock icon: a Mac app with a Dock icon
/// is a "regular" app, and macOS keeps regular apps' windows out of other apps' full-screen
/// Spaces on some versions. So when the Dock icon is on and a lyric window isn't drawn, the
/// icon steps out of the Dock for as long as that Space is showing and comes back after.
@MainActor
final class SpaceGuard {
    typealias Watched = (name: String, window: NSWindow)

    private let lyricWindows: () -> [Watched]
    private let wantsDockIcon: () -> Bool
    /// Extra state worth writing down with each check, such as what the top bar decided.
    var context: () -> String = { "" }
    private var pendingChecks: [Task<Void, Never>] = []
    private var observing = false

    /// True while the Dock icon has stepped aside.
    private(set) var dockIconSuspended = false
    /// What the last check found, for the diagnostics report.
    private(set) var lastCheck = "no Space change seen yet"
    /// The last few Space changes and wake-ups, and what the lyric windows did, oldest first.
    private(set) var history: [String] = []
    /// True while the Mac is locked or its display is asleep, when nothing is drawn anyway.
    var isPaused: () -> Bool = { false }
    /// How many checks in a row found a lyric window ordered in but not drawn.
    private var misses = 0
    /// How many times the watch has had to put a window right, since LyricBar started.
    private(set) var recoveries = 0
    private var watchTimer: Timer?
    /// Looks in a row at which the same windows were all drawn, and looks left out since.
    private var steady = 0, skipped = 0
    private var watchedLast: [ObjectIdentifier] = []

    init(lyricWindows: @escaping () -> [Watched], wantsDockIcon: @escaping () -> Bool) {
        self.lyricWindows = lyricWindows
        self.wantsDockIcon = wantsDockIcon
    }

    func start() {
        guard !observing else { return }
        observing = true
        // Not only after a Space change: a window can be ordered in later, such as when the
        // music starts while a full-screen app is in front, and nothing would look at it then.
        let timer = Timer(timeInterval: 0.5, target: self, selector: #selector(watchTick), userInfo: nil, repeats: true)
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        watchTimer = timer
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
    }

    /// The Mac locked or unlocked. A Dock icon makes LyricBar a regular app, and macOS keeps a regular
    /// app's windows out of other apps' full-screen Spaces on some versions and may do the same with
    /// the lock screen, so while the Mac is locked and lyrics are meant to show there, the icon steps
    /// aside; it comes back on unlock.
    func lockChanged(locked: Bool, stepAside: Bool) {
        if locked {
            guard stepAside, wantsDockIcon(), NSApp.activationPolicy() == .regular else { return }
            NSApp.setActivationPolicy(.accessory)
            dockIconSuspended = true
            note("locked: the Dock icon stepped aside so lyrics can be drawn over the lock screen")
        } else if dockIconSuspended {
            if wantsDockIcon() { NSApp.setActivationPolicy(.regular) }
            dockIconSuspended = false
            note("unlocked: the Dock icon is back")
        }
    }

    /// The Dock setting changed (or something else worth looking again at).
    func settingsChanged() {
        if !wantsDockIcon() {
            dockIconSuspended = false
            cancelPending()
            return
        }
        scheduleChecks([0.6], label: "Dock icon setting")
    }

    func diagnosticLines() -> [String] {
        let watch = "Window watch: every 0.5 s while a lyric window is up, every 2 s once all is well; \(recoveries) repair\(recoveries == 1 ? "" : "s") so far, \(misses == 0 ? "windows drawn right now" : "a window is NOT drawn right now (\(misses) checks)")"
        guard !history.isEmpty else { return [watch, "Full-screen log: nothing yet, no Space change since LyricBar started"] }
        return [watch, "Full-screen log, oldest first:"] + history.map { "  " + $0 }
    }

    /// Looks at the lyric windows that are up and puts right any the system isn't drawing.
    @objc private func watchTick() {
        guard !isPaused(), CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { misses = 0; return }
        let up = lyricWindows().filter { $0.window.isVisible && $0.window.alphaValue > 0.01 }
        guard !up.isEmpty else { misses = 0; watchedLast = []; return }
        // The list of all windows is a lot to ask for. Once the same ones have been fine for five seconds, every other second does.
        let which = up.map { ObjectIdentifier($0.window) }
        if which != watchedLast { watchedLast = which; steady = 0 }
        if steady >= 10, skipped < 3 { skipped += 1; return }
        skipped = 0
        let missing = WindowProbe.notDrawn(up.map { $0.window })
        steady = missing.isEmpty ? steady + 1 : 0
        guard !missing.isEmpty else {
            if misses > 0 { note("watch: drawn again after \(misses) check\(misses == 1 ? "" : "s")") }
            misses = 0
            return
        }
        misses += 1
        let names = up.filter { item in missing.contains { $0 === item.window } }.map { $0.name }.joined(separator: ", ")
        // In LyricBar's own window (Settings) the app is active, so this isn't another app's full-screen Space.
        // A window in the system layer doesn't depend on the Dock icon, so stepping it aside would only lose the icon.
        let onlySystemLayer = missing.allSatisfy { LockScreenSpace.shared.contains($0) }
        let canStep = wantsDockIcon() && NSApp.activationPolicy() == .regular && !NSApp.isActive && !onlySystemLayer
        let action = DrawRecovery.action(failures: misses, canStepDockAside: canStep)
        recover(missing, shown: up.map { $0.window }, action: action)
        recoveries += 1
        let what: String
        switch action {
        case .nothing: what = "nothing"
        case .orderAgain: what = "ordered in again"
        case .dockIconAside: what = "ordered in again, and the Dock icon stepped aside"
        case .registerAgain: what = "registered with the Space again and ordered in"
        }
        lastCheck = "\(names) not drawn; \(what)"
        if DrawRecovery.worthLogging(failures: misses) {
            note("watch: NOT drawn: \(names) (check \(misses)); \(what). \(context())")
        }
    }

    /// Orders a lyric window in. A window that lives in the system layer is put back into it first,
    /// in case macOS dropped it from there.
    private func bringForward(_ window: NSWindow) {
        LockScreenSpace.shared.restore(window)
        window.orderFrontRegardless()
    }

    private func recover(_ missing: [NSWindow], shown: [NSWindow], action: DrawRecovery.Action) {
        switch action {
        case .nothing:
            return
        case .orderAgain:
            for window in missing { bringForward(window) }
        case .dockIconAside:
            NSApp.setActivationPolicy(.accessory)
            dockIconSuspended = true
            for window in shown { bringForward(window) }
        case .registerAgain:
            for window in missing {
                let behavior = window.collectionBehavior
                window.collectionBehavior = []
                window.collectionBehavior = behavior
                window.orderOut(nil)
                bringForward(window)
            }
        }
    }

    /// The Mac woke up, the screen unlocked or the session came back. Windows can be lost
    /// around then, so bring them forward and check that they are really drawn.
    func systemResumed(_ reason: String) {
        note("System back: \(reason)")
        for item in lyricWindows() where item.window.isVisible { bringForward(item.window) }
        scheduleChecks([0.5, 2.0, 5.0], label: "after \(reason)")
    }

    @objc private func spaceChanged() {
        steady = 0
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown"
        note("Space changed (front app: \(front))")
        // Bring the lyric windows to the front of the Space that just appeared.
        for item in lyricWindows() where item.window.isVisible { bringForward(item.window) }
        // Try as a regular app again first; the check below undoes it if that hides the lyrics.
        if wantsDockIcon(), dockIconSuspended {
            NSApp.setActivationPolicy(.regular)
            dockIconSuspended = false
        }
        // The Space is still sliding in when this fires, so look again a few times.
        scheduleChecks([0.4, 1.2, 3.0], label: "after the Space change")
    }

    private func scheduleChecks(_ delays: [TimeInterval], label: String) {
        cancelPending()
        for delay in delays {
            let task = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.check("\(label) +\(String(format: "%.1f", delay)) s")
            }
            pendingChecks.append(task)
        }
    }

    private func cancelPending() {
        for task in pendingChecks { task.cancel() }
        pendingChecks.removeAll()
    }

    private func check(_ label: String) {
        let shown = lyricWindows().filter { $0.window.isVisible }
        let state = context()
        guard !shown.isEmpty else {
            lastCheck = "no lyric window is showing"
            note("\(label): no lyric window is showing. \(state)")
            return
        }
        let missing = shown.filter { !WindowProbe.isOnScreen($0.window) }
        if missing.isEmpty {
            lastCheck = "lyric windows are on screen"
            note("\(label): drawn: \(shown.map { $0.name }.joined(separator: ", ")). \(state)")
            return
        }

        let names = missing.map { $0.name }.joined(separator: ", ")
        // Ordering them in again is often enough.
        for item in missing {
            item.window.orderOut(nil)
            bringForward(item.window)
        }
        var action = "ordered in again"
        if wantsDockIcon(), NSApp.activationPolicy() == .regular, !missing.allSatisfy({ LockScreenSpace.shared.contains($0.window) }) {
            NSApp.setActivationPolicy(.accessory)
            dockIconSuspended = true
            action += ", and the Dock icon stepped aside"
            for item in shown { bringForward(item.window) }
        }
        lastCheck = "\(names) not drawn in this Space; \(action)"
        note("\(label): NOT drawn: \(names); \(action). \(state)")
    }

    private func note(_ text: String) {
        history.append("\(Date.now.formatted(date: .omitted, time: .standard)) \(text)")
        if history.count > 20 { history.removeFirst(history.count - 20) }
    }
}
