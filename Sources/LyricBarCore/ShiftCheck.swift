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

    /// How much of what was heard falls on a line that has the word, with the lyrics moved by `shift`. A word in many
    /// lines counts for less: it is heard on one of them whatever the shift is.
    static func support(_ shift: Double, lines: [(time: Double, words: Set<String>)], heard: [(time: Double, token: String)], common: [String: Int]) -> Double {
        var total = 0.0
        for word in heard {
            guard let count = common[word.token] else { continue }
            let at = word.time - shift
            for (i, line) in lines.enumerated() {
                if line.time - 1.2 > at { break }
                let end = i + 1 < lines.count ? min(lines[i + 1].time, line.time + 12) : line.time + 8
                if at <= end + 1.2, line.words.contains(word.token) {
                    total += 1 / Double(count).squareRoot()
                    break
                }
            }
        }
        return total
    }

    /// True when the words heard fit the lyrics clearly better moved by `shift` than left alone.
    public static func believable(_ shift: Double, lines: [(time: Double, text: String)], heard: [CaptionWord]) -> Bool {
        guard abs(shift) > 1.5 else { return true }
        let rows = lines.map { (time: $0.time, words: Set(LyricAlignment.tokens($0.text)).subtracting(LyricAlignment.stop)) }
        var common: [String: Int] = [:]
        for row in rows { for word in row.words { common[word, default: 0] += 1 } }
        var words: [(time: Double, token: String)] = []
        for word in heard { for token in LyricAlignment.tokens(word.text) { words.append((word.time, token)) } }
        let moved = support(shift, lines: rows, heard: words, common: common)
        let left = support(0, lines: rows, heard: words, common: common)
        return moved >= left * 1.4 + 0.8
    }
}
