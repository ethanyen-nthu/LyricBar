// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// How far through a line of lyrics playback is, for lighting up its words one by one.
///
/// Lyrics that carry the time of every word use it. For the rest, timed per line, it is an
/// estimate (`WordPace`), meant to look right and not to claim a word was sung at an exact moment.
public enum LineProgress {
    /// Characters that are one syllable each and carry no spaces: kana, Han and Hangul.
    public static func isWide(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF66...0xFF9F:
            return true
        default:
            return false
        }
    }

    /// The line as words, each keeping the space that followed it. Wide characters are words
    /// of their own, so a Chinese or Japanese line lights up character by character.
    public static func tokens(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            if character == " " {
                if !current.isEmpty {
                    current.append(character)
                    result.append(current)
                    current = ""
                } else if !result.isEmpty, !(result[result.count - 1].hasSuffix(" ")) {
                    result[result.count - 1].append(character)
                }
                continue
            }
            if character.unicodeScalars.contains(where: isWide) {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
                result.append(String(character))
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// How long a piece of text takes to sing, in arbitrary units: letters and digits one,
    /// wide characters two and a half, spaces and punctuation a little.
    static func weight(_ text: String) -> Double {
        var total = 0.0
        for scalar in text.unicodeScalars {
            if isWide(scalar) {
                total += 2.5
            } else if CharacterSet.alphanumerics.contains(scalar) {
                total += 1
            } else {
                total += 0.3
            }
        }
        return total
    }

    /// Seconds the line is lit for, at most 92% of the time until the next line.
    static func singingSeconds(for text: String, slot: TimeInterval) -> TimeInterval {
        max(0.8, min(weight(text) * 0.12, slot * 0.92, 8))
    }

    /// 0 to 1: how much of line `index` has been sung at `position`.
    public static func fraction(index: Int, in lines: [LyricLine], at position: TimeInterval) -> Double {
        guard lines.indices.contains(index) else { return 0 }
        if lines[index].words.count >= 2 { return wordFraction(lines[index].words, at: position) }
        if lines[index].pace.count >= 2 { return wordFraction(lines[index].pace, at: position) }
        let start = lines[index].time
        let slot = lines.indices.contains(index + 1) ? max(0.3, lines[index + 1].time - start) : 6
        let sung = singingSeconds(for: lines[index].text, slot: slot)
        return min(max((position - start) / sung, 0), 1)
    }

    /// For a line with word timing: the share of the line's text sung so far. It enters a word exactly when the
    /// word's time comes, moves through it until the next one starts (at most a second and a half, for a word that is
    /// followed by a rest), and stays just short of the next until then, so `litCount` lights each word on time.
    static func wordFraction(_ words: [LyricWord], at position: TimeInterval) -> Double {
        let total = words.reduce(0.0) { $0 + weight($1.text) }
        guard total > 0, let first = words.first, position >= first.time else { return 0 }
        var before = 0.0
        for (i, word) in words.enumerated() {
            let own = weight(word.text)
            if i + 1 < words.count, words[i + 1].time <= position {
                before += own
                continue
            }
            let room = i + 1 < words.count ? words[i + 1].time - word.time : 0.6
            let share = (position - word.time) / min(max(room, 0.05), 1.5)
            if i + 1 == words.count, share >= 1 { return 1 }
            return (before + own * min(max(share, 0.01), 0.999)) / total
        }
        return 1
    }

    /// For each word, 0 to 1: how far into its own turn the line has got. Words before the
    /// current one are 1, the one being sung is partway, the ones after it are 0. Lets a word
    /// fade in smoothly instead of switching on.
    public static func tokenProgress(tokens: [String], fraction: Double) -> [Double] {
        guard !tokens.isEmpty else { return [] }
        if fraction >= 1 { return tokens.map { _ in 1 } }
        if fraction <= 0 { return tokens.map { _ in 0 } }
        let weights = tokens.map { weight($0) }
        let total = weights.reduce(0, +)
        guard total > 0 else { return tokens.map { _ in 1 } }
        let position = fraction * total
        var before = 0.0
        var result: [Double] = []
        for w in weights {
            if w <= 0 {
                result.append(position >= before ? 1 : 0)
            } else {
                result.append(min(max((position - before) / w, 0), 1))
            }
            before += w
        }
        return result
    }

    /// A stretch of the song with nothing being sung, long enough to be worth showing.
    public struct Break: Equatable, Sendable {
        public var start: TimeInterval
        public var end: TimeInterval
        public var length: TimeInterval { end - start }
    }

    /// Shorter gaps between lines are just a breath.
    public static let minimumBreak: TimeInterval = 5

    /// The stretch of music after line `index` (or before the first line when `index` is nil)
    /// with nothing sung in it, if it is at least `minimum` seconds long. The line is taken as
    /// sung at an even pace, or by its word timing when the lyrics have it, and the stretch runs
    /// to the next line. After the last line it runs to the end of the song when that is known.
    /// A blank timed line already stands for a break, so it has none of its own.
    public static func breakAfter(index: Int?, in lines: [LyricLine], duration: TimeInterval? = nil, minimum: TimeInterval = minimumBreak) -> Break? {
        let start: TimeInterval
        let end: TimeInterval
        if let index {
            guard lines.indices.contains(index) else { return nil }
            let line = lines[index]
            guard !line.text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            if lines.indices.contains(index + 1) {
                end = lines[index + 1].time
            } else if let duration, duration > line.time {
                end = duration
            } else {
                return nil
            }
            if let last = line.words.last, line.words.count >= 2 {
                start = max(last.time + 0.6, line.time)
            } else {
                start = line.time + singingSeconds(for: line.text, slot: max(0.3, end - line.time))
            }
        } else {
            guard let first = lines.first else { return nil }
            start = 0
            end = first.time
        }
        guard end - start >= minimum else { return nil }
        return Break(start: start, end: end)
    }

    /// The break `position` falls in, or nil. `index` is the line being sung, nil before the
    /// first one. A break starts when the line has been sung and ends when the next begins.
    public static func currentBreak(index: Int?, in lines: [LyricLine], at position: TimeInterval, duration: TimeInterval? = nil) -> Break? {
        guard let found = breakAfter(index: index, in: lines, duration: duration), position >= found.start, position < found.end else { return nil }
        return found
    }

    /// How many of the line's words are lit at this point: a word lights up when its turn begins.
    public static func litCount(tokens: [String], fraction: Double) -> Int {
        guard !tokens.isEmpty else { return 0 }
        if fraction >= 1 { return tokens.count }
        if fraction <= 0 { return 0 }
        let weights = tokens.map { weight($0) }
        let total = weights.reduce(0, +)
        guard total > 0 else { return tokens.count }
        var before = 0.0
        var count = 0
        for w in weights {
            guard before < fraction * total else { break }
            count += 1
            before += w
        }
        return count
    }
}
