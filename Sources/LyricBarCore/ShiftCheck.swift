// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Whether a shift of the lyrics that listening came up with can be true at all, and whether what was heard really
/// speaks for it.
///
/// Songs repeat themselves: words heard in the second verse can look like the first one sung 17 seconds late. So a
/// shift has to leave every line inside the song, and has to explain everything that was heard clearly better than
/// leaving the lyrics where they are does.
public enum ShiftCheck {
    /// The part of `range` that leaves the first line after the song's beginning and the last one before its end.
    /// Lyrics that already run to the end (or past it) can hardly be late.
    public static func allowed(_ range: ClosedRange<Double>, lines: [(time: Double, text: String)], duration: Double) -> ClosedRange<Double> {
        let sung = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard duration > 30, let first = sung.first?.time, let last = sung.last?.time else { return range }
        let lower = max(range.lowerBound, min(0, -first))
        let upper = min(range.upperBound, max(1.5, duration - last))
        return lower <= upper ? lower...upper : 0...0
    }

    /// How much of what was heard comes when the lyrics say it does, with them moved by `shift`: a word at its moment
    /// counts in full, one two seconds off not at all. A word in many lines counts for less, because it is heard near
    /// one of them whatever the shift is.
    static func support(_ shift: Double, places: [String: [Double]], heard: [(time: Double, token: String)]) -> Double {
        heard.reduce(0) { total, word in
            guard let times = places[word.token], let off = times.map({ abs(word.time - shift - $0) }).min() else { return total }
            return total + max(0, 1 - off / 2) / Double(times.count).squareRoot()
        }
    }

    /// True when the words heard fit the lyrics clearly better moved by `shift` than left alone.
    public static func believable(_ shift: Double, lines: [(time: Double, text: String)], heard: [CaptionWord]) -> Bool {
        guard abs(shift) > 1.5 else { return true }
        // When each word should be sung: its line's start, then an even pace.
        var places: [String: [Double]] = [:]
        for (i, line) in lines.enumerated() {
            let words = LyricAlignment.tokens(line.text)
            let length = min(8, max(2, (i + 1 < lines.count ? lines[i + 1].time : line.time + 6) - line.time))
            let step = min(0.8, max(0.15, length * 0.7 / Double(max(words.count, 1))))
            for (j, word) in words.enumerated() where !LyricAlignment.stop.contains(word) {
                places[word, default: []].append(line.time + Double(j) * step)
            }
        }
        var words: [(time: Double, token: String)] = []
        for word in heard { for token in LyricAlignment.tokens(word.text) { words.append((word.time, token)) } }
        let moved = support(shift, places: places, heard: words), left = support(0, places: places, heard: words)
        return moved >= left * 1.4 + 0.6
    }
}
