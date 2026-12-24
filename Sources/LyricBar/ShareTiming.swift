// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore

/// Sharing a song's corrected timing back to LRCLIB, so a fix helps everyone who plays it.
/// Always started by the person and confirmed in a dialog that says what will be sent.
extension LyricsController {
    /// What this song could share right now, or nil when there is nothing worth sharing:
    /// the lyrics must be LRCLIB's own, with timing, and the person must have moved them
    /// by a real amount.
    var timingFix: (payload: LRCLIBPublish.Payload, shift: Double, key: String)? {
        guard !demoMode, status == .synced, let record = currentRecord, let trackID = snapshot?.trackID else { return nil }
        // Lines this app put somewhere else for one cut of the song are not for everybody.
        guard !linesAreRepaired else { return nil }
        let shift = (store.prefs.trackOffsets[trackID] ?? 0) == 0 ? 0 : wholeShift(for: trackID)
        guard let payload = LRCLIBPublish.payload(record: record, lines: lines, shift: shift) else { return nil }
        let key = "\(record.id)|\(shift)|\(store.prefs.trackScales[trackID] ?? 1)"
        if Self.sharedTimings().contains(key) { return nil }
        return (payload, shift, key)
    }

    func shareTimingFix() {
        guard let fix = timingFix else {
            announce(tr("Nothing to share yet. Correct this song's timing first."))
            return
        }
        let alert = NSAlert()
        alert.messageText = tr("Share this timing with LRCLIB?")
        alert.informativeText = String(
            format: tr("LyricBar will send “%@” by %@ to lrclib.net, the public database the lyrics came from, with every line moved %+.1f s to match what you set for this song. That is the song's title, artist, album, length and lyrics. It can't be undone, and anyone can use it. Only share it if the lyrics now line up with the song."),
            fix.payload.trackName, fix.payload.artistName, fix.shift
        )
        alert.alertStyle = .informational
        alert.addButton(withTitle: tr("Share"))
        alert.addButton(withTitle: tr("Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        announce(tr("Sharing…"))
        EventLog.shared.note("lrclib: sharing a timing fix (\(fix.shift) s)")
        Task { [weak self] in
            do {
                let result = try await LRCLIBClient().publish(fix.payload)
                switch result {
                case .created:
                    Self.rememberSharedTiming(fix.key)
                    EventLog.shared.note("lrclib: timing fix accepted")
                    self?.announce(tr("Shared with LRCLIB. Thank you!"))
                case .tooManyRequests:
                    EventLog.shared.note("lrclib: timing fix refused, too many requests")
                    self?.announce(tr("LRCLIB is busy. Try again later."))
                case .rejected(let status):
                    EventLog.shared.note("lrclib: timing fix refused, HTTP \(status)")
                    self?.announce(tr("LRCLIB didn't accept it."))
                }
            } catch {
                EventLog.shared.note("lrclib: timing fix failed: \(error.localizedDescription)")
                self?.announce(tr("Couldn't reach LRCLIB."))
            }
        }
    }

    // MARK: What was already shared

    private static let sharedKey = "LyricBar.sharedTimings"

    private static func sharedTimings() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: sharedKey) ?? [])
    }

    private static func rememberSharedTiming(_ key: String) {
        var all = sharedTimings()
        all.insert(key)
        UserDefaults.standard.set(Array(all.suffix(500)), forKey: sharedKey)
    }
}
