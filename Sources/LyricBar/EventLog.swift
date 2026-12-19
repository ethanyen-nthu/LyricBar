// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit

/// A short list of what LyricBar noticed lately: Spotify announcing a song, a lyrics lookup
/// starting or failing, the Mac waking up. It is newest last and goes into "Copy diagnostics".
///
/// It exists for the problem that is gone by the time anyone can look, such as "the lyrics
/// didn't appear when I started playing after a long break". A report taken afterwards then
/// still tells the story.
@MainActor
final class EventLog {
    static let shared = EventLog()

    private(set) var lines: [String] = []
    private let limit = 30
    private var lastText = ""
    private var firstStamp = ""
    private var repeats = 1

    func note(_ text: String) {
        let stamp = Date.now.formatted(date: .omitted, time: .standard)
        // The same thing again and again would push everything else out of the list: one line says how often.
        if text == lastText, !lines.isEmpty {
            repeats += 1
            lines[lines.count - 1] = "\(firstStamp) \(text) (\(repeats) times, the last at \(stamp))"
            return
        }
        lastText = text
        firstStamp = stamp
        repeats = 1
        lines.append("\(stamp) \(text)")
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
    }

    func diagnosticLines() -> [String] {
        guard !lines.isEmpty else { return ["Recent events: nothing yet"] }
        return ["Recent events, oldest first:"] + lines.map { "  " + $0 }
    }
}

/// Says when the Mac comes back: from sleep, from a sleeping screen, from the lock screen,
/// or from another user's session. Windows can be lost, the network is often not back yet,
/// and Spotify may need a moment, so the rest of the app looks again at those times.
@MainActor
final class ResumeWatcher {
    /// Called with a short reason in plain words.
    var onResume: (String) -> Void = { _ in }
    private var observing = false

    func start() {
        guard !observing else { return }
        observing = true
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(macWoke), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionBack), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        // There is no public notification for the lock screen going away; this one is what
        // the system itself posts.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(unlocked),
            name: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    @objc private func macWoke() { onResume("the Mac woke up") }
    @objc private func screenWoke() { onResume("the screen woke up") }
    @objc private func sessionBack() { onResume("this user's session became active") }
    @objc private func unlocked() { onResume("the screen was unlocked") }
}
