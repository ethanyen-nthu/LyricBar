// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Apple Music's own equalizer, driven from LyricBar. Music exposes ten bands (32 Hz to
/// 16 kHz, plus or minus 12 dB) and a preamp to AppleScript; LyricBar keeps one preset of its own
/// in Music, named "LyricBar", fills it with the chosen sound and switches Music's equalizer to it.
/// Spotify has no such thing for other apps to use.
public enum MusicEQ {
    public static let presetName = "LyricBar"
    public static let bandCount = 10
    public static let maxGain = 12.0
    /// The centre of each band, as Music's own equalizer labels them.
    public static let bandLabels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]

    /// A starting point to tune by ear. These are LyricBar's own curves, not Apple's presets.
    public struct Mode: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let detail: String
        public let bands: [Double]
    }

    public static let modes: [Mode] = [
        Mode(id: "flat", title: "Flat", detail: "No change to the sound.",
             bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Mode(id: "bass", title: "Bass boost", detail: "More weight in the low end.",
             bands: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        Mode(id: "treble", title: "Treble boost", detail: "Brighter, more air.",
             bands: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        Mode(id: "vocal", title: "Vocal", detail: "Voices forward, less rumble.",
             bands: [-2, -3, -3, 1, 3, 3, 3, 2, 0, 0]),
        Mode(id: "opera", title: "Opera", detail: "Warm body, clear voices and a little air.",
             bands: [-1, 0, 1, 2, 1, 0, 2, 3, 2, 1]),
        Mode(id: "rock", title: "Rock", detail: "Punchy lows and bright highs.",
             bands: [4, 3, 2, 0, -1, -1, 1, 3, 4, 4]),
        Mode(id: "electronic", title: "Electronic", detail: "Deep bass and sparkle.",
             bands: [5, 4, 1, 0, -2, 1, 0, 1, 4, 5]),
    ]

    public static func mode(id: String) -> Mode? { modes.first { $0.id == id } }

    /// Gains held to what Music accepts, always ten of them.
    public static func clamped(_ bands: [Double]) -> [Double] {
        (0..<bandCount).map { index in
            let value = index < bands.count ? bands[index] : 0
            guard value.isFinite else { return 0 }
            return (min(max(value, -maxGain), maxGain) * 2).rounded() / 2
        }
    }

    /// Lowers the whole sound by half of the biggest boost (up to 6 dB), so boosting a band
    /// doesn't push the music into clipping.
    public static func autoPreamp(for bands: [Double]) -> Double {
        let peak = clamped(bands).max() ?? 0
        return -min(max(peak, 0) * 0.5, 6)
    }

    private static func number(_ value: Double) -> String {
        let text = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
        return text == "-0.0" ? "0.0" : text
    }

    /// The script that fills LyricBar's preset in Music with these gains and switches the
    /// equalizer on, using it. The variable names start with "lb" on purpose, as in the player
    /// script: inside `tell application "Music"` a short name can be read as Music's own term.
    public static func applyScript(bands: [Double], preamp: Double? = nil) -> String {
        let gains = clamped(bands)
        let pre = min(max(preamp ?? autoPreamp(for: gains), -maxGain), maxGain)
        var lines: [String] = [
            "tell application \"Music\"",
            "    with timeout of 10 seconds",
            "        set lbPreset to missing value",
            "        try",
            "            set lbPreset to EQ preset \"\(presetName)\"",
            "        end try",
            "        if lbPreset is missing value then",
            "            set lbPreset to make new EQ preset",
            "            set name of lbPreset to \"\(presetName)\"",
            "        end if",
        ]
        for (index, gain) in gains.enumerated() {
            lines.append("        set band \(index + 1) of lbPreset to \(number(gain))")
        }
        lines += [
            "        set preamp of lbPreset to \(number(pre))",
            "        set EQ enabled to true",
            "        set current EQ preset to lbPreset",
            "    end timeout",
            "end tell",
        ]
        return lines.joined(separator: "\n")
    }

    /// The script that turns Music's equalizer off.
    public static let disableScript = """
    tell application "Music"
        with timeout of 10 seconds
            set EQ enabled to false
        end timeout
    end tell
    """
}
