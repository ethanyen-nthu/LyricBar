// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore

/// Other things LyricBar asks the Music app for besides "what is playing": the lyrics saved in a
/// song's own tags, and Music's equalizer. Every request runs on the one AppleScript queue.
enum MusicControl {
    enum Outcome: Equatable, Sendable {
        case done
        /// macOS has not let LyricBar control Music (Settings, Privacy & Security, Automation).
        case denied
        case failed(String)
    }

    /// The lyrics stored in the tags of the song with this persistent ID in Music, or nil when
    /// there are none, the song has changed, or Music didn't answer.
    static func lyrics(persistentID: String) async -> String? {
        // The ID comes from Music itself, but it is put into a script, so only letters and
        // digits are allowed through.
        let id = persistentID.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        guard !id.isEmpty else { return nil }
        let source = """
        tell application "Music"
            with timeout of 5 seconds
                try
                    set lbTrack to current track
                    if (persistent ID of lbTrack) is not "\(id)" then return ""
                    return (lyrics of lbTrack)
                end try
            end timeout
        end tell
        return ""
        """
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            scriptQueue.async {
                guard let script = NSAppleScript(source: source) else {
                    continuation.resume(returning: nil)
                    return
                }
                var error: NSDictionary?
                let result = script.executeAndReturnError(&error)
                guard error == nil, let text = result.stringValue else {
                    continuation.resume(returning: nil)
                    return
                }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: trimmed.isEmpty || trimmed.count > 200_000 ? nil : trimmed)
            }
        }
    }

    /// Fills LyricBar's equalizer preset in Music with these ten gains and switches to it.
    static func applyEqualizer(bands: [Double]) async -> Outcome {
        await run(MusicEQ.applyScript(bands: bands))
    }

    /// Turns Music's equalizer off.
    static func disableEqualizer() async -> Outcome {
        await run(MusicEQ.disableScript)
    }

    private static func run(_ source: String) async -> Outcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            scriptQueue.async {
                guard let script = NSAppleScript(source: source) else {
                    continuation.resume(returning: .failed("The script could not be created"))
                    return
                }
                var error: NSDictionary?
                script.executeAndReturnError(&error)
                if let error {
                    let code = (error["NSAppleScriptErrorNumber"] as? Int) ?? 0
                    if code == -1743 {
                        continuation.resume(returning: .denied)
                    } else {
                        let message = (error["NSAppleScriptErrorMessage"] as? String) ?? "unknown error"
                        continuation.resume(returning: .failed("AppleScript error \(code): \(message)"))
                    }
                    return
                }
                continuation.resume(returning: .done)
            }
        }
    }
}
