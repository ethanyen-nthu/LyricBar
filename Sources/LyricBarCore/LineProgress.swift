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
        LineClock(index: index, in: lines)?.fraction(at: position) ?? 0
    }

    /// For each word, 0 to 1: how far into its own turn the line has got. Words before the
    /// current one are 1, the one being sung is partway, the ones after it are 0. Lets a word
    /// fade in smoothly instead of switching on.
    public static func tokenProgress(tokens: [String], fraction: Double) -> [Double] {
        LineMeter(tokens: tokens).progress(fraction)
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
        LineMeter(tokens: tokens).lit(fraction)
    }
}

/// A line of lyrics cut into words and weighed once, to be asked about for every frame that is drawn.
public final class LineMeter: Sendable {
    public let tokens: [String]
    /// Where each word begins, as a share of the line, and last where the line ends (1).
    private let edges: [Double]

    public init(tokens: [String]) {
        self.tokens = tokens
        let weights = tokens.map(LineProgress.weight)
        let total = weights.reduce(0, +)
        var before = 0.0
        var edges = [0.0]
        for weight in weights {
            before += weight
            edges.append(total > 0 ? before / total : 0)
        }
        self.edges = edges
    }

    /// How many words are lit: a word lights up when its turn begins.
    public func lit(_ fraction: Double) -> Int {
        if tokens.isEmpty || fraction <= 0 { return 0 }
        if fraction >= 1 { return tokens.count }
        var count = 0
        while count < tokens.count, edges[count] < fraction { count += 1 }
        return count
    }

    /// For each word, 0 to 1: how far into its own turn the line has got.
    public func progress(_ fraction: Double) -> [Double] {
        tokens.indices.map { i in
            if fraction <= 0 { return 0 }
            if fraction >= 1 { return 1 }
            let room = edges[i + 1] - edges[i]
            return room > 0 ? min(max((fraction - edges[i]) / room, 0), 1) : (fraction >= edges[i] ? 1 : 0)
        }
    }

    /// The meter of a line, kept for as long as the few lines on the screen are the same.
    public static func of(_ text: String) -> LineMeter { cache.meter(for: text) }

    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String: LineMeter] = [:]

        func meter(for text: String) -> LineMeter {
            lock.lock()
            defer { lock.unlock() }
            if let meter = kept[text] { return meter }
            if kept.count >= 32 { kept.removeAll(keepingCapacity: true) }
            let meter = LineMeter(tokens: LineProgress.tokens(text))
            kept[text] = meter
            return meter
        }
    }
}

/// How far one line has been sung, worked out from a table made once instead of from the text for every frame.
public struct LineClock: Sendable {
    private let start: TimeInterval
    /// Seconds the line is lit for when nothing says when its words are sung.
    private let seconds: TimeInterval
    private let times: [TimeInterval]
    private let shares: [Double]

    public init?(index: Int, in lines: [LyricLine]) {
        guard lines.indices.contains(index) else { return nil }
        let line = lines[index]
        let timed = line.words.count >= 2 ? line.words : line.pace
        let words = timed.count >= 2 ? timed : []
        let slot = lines.indices.contains(index + 1) ? max(0.3, lines[index + 1].time - line.time) : 6
        start = line.time
        seconds = LineProgress.singingSeconds(for: line.text, slot: slot)
        times = words.map(\.time)
        let weights = words.map { LineProgress.weight($0.text) }
        let total = weights.reduce(0, +)
        shares = weights.map { total > 0 ? $0 / total : 0 }
    }

    /// 0 to 1. With word times it enters a word exactly when the word's time comes, moves through it until the next one
    /// starts (at most a second and a half, for a word that is followed by a rest), and stays just short of the next
    /// until then, so each word lights on time.
    public func fraction(at position: TimeInterval) -> Double {
        guard let first = times.first else { return min(max((position - start) / seconds, 0), 1) }
        guard position >= first, shares.contains(where: { $0 > 0 }) else { return 0 }
        var before = 0.0
        for i in times.indices {
            let last = i + 1 == times.count
            if !last, times[i + 1] <= position {
                before += shares[i]
                continue
            }
            let room = last ? 0.6 : times[i + 1] - times[i]
            let share = (position - times[i]) / min(max(room, 0.05), 1.5)
            if last, share >= 1 { return 1 }
            return before + shares[i] * min(max(share, 0.01), 0.999)
        }
        return 1
    }
}
