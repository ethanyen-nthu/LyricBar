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

    /// What the run before this one had noted when it ended, and when it last wrote. Starting LyricBar
    /// again is what people do when something goes wrong, and that wipes the evidence: this keeps it.
    private(set) var before: [String] = []
    private(set) var beforeWritten: Date?
    private let current: URL?
    private let queue = DispatchQueue(label: "lyricbar.event-log", qos: .utility)

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LyricBar", isDirectory: true)
        current = folder?.appendingPathComponent("events.log")
        guard let folder, let current else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kept = folder.appendingPathComponent("events-before.log")
        // A run that noted next to nothing (opened and closed at once) does not replace what the one before it said.
        if let text = try? String(contentsOf: current, encoding: .utf8),
           text.split(separator: "\n").count >= 4 {
            try? FileManager.default.removeItem(at: kept)
            try? FileManager.default.moveItem(at: current, to: kept)
        }
        if let text = try? String(contentsOf: kept, encoding: .utf8) {
            before = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init).suffix(limit).map { $0 }
            beforeWritten = (try? FileManager.default.attributesOfItem(atPath: kept.path))?[.modificationDate] as? Date
        }
    }

    func note(_ text: String) {
        let stamp = Date.now.formatted(date: .omitted, time: .standard)
        // The same thing again and again would push everything else out of the list: one line says how often.
        if text == lastText, !lines.isEmpty {
            repeats += 1
            lines[lines.count - 1] = "\(firstStamp) \(text) (\(repeats) times, the last at \(stamp))"
        } else {
            lastText = text
            firstStamp = stamp
            repeats = 1
            lines.append("\(stamp) \(text)")
            if lines.count > limit { lines.removeFirst(lines.count - limit) }
        }
        save()
    }

    private func save() {
        guard let current else { return }
        let text = lines.joined(separator: "\n") + "\n"
        queue.async { try? text.write(to: current, atomically: true, encoding: .utf8) }
    }

    func diagnosticLines() -> [String] {
        var out = lines.isEmpty ? ["Recent events: nothing yet"] : ["Recent events, oldest first:"] + lines.map { "  " + $0 }
        if !before.isEmpty {
            let when = beforeWritten.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "unknown"
            out.append("Before this launch (last written \(when)), oldest first:")
            out += before.map { "  " + $0 }
        }
        return out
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
