// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// One word (or syllable) of a line and when it starts, from lyrics that carry word timing.
public struct LyricWord: Equatable, Codable, Sendable {
    public let time: TimeInterval
    public let text: String

    public init(time: TimeInterval, text: String) {
        self.time = time
        self.text = text
    }
}

/// One timed line of lyrics. `id` is the line's index in its song.
public struct LyricLine: Equatable, Codable, Sendable, Identifiable {
    public let id: Int
    public let time: TimeInterval
    public let text: String
    /// When the lyrics say when each word starts (an enhanced `.lrc` with `<mm:ss.xx>` tags),
    /// those times; empty for the usual lyrics that are timed by line only.
    public let words: [LyricWord]
    /// Where there are no word times: when each word is probably sung (`WordPace`). Worked out again each time, never saved.
    public var pace: [LyricWord] = []

    private enum CodingKeys: String, CodingKey { case id, time, text, words }

    public init(id: Int, time: TimeInterval, text: String, words: [LyricWord] = []) {
        self.id = id
        self.time = time
        self.text = text
        self.words = words
    }
}

public enum LRC {
    /// Parses LRC text ("[mm:ss.xx] words"). Handles several timestamps on one
    /// line, enhanced `<mm:ss.xx>` word tags (stripped), and ignores metadata
    /// tags like `[ar:...]`. Blank timed lines are kept (they mark instrumental gaps).
    public static func parse(_ text: String) -> [LyricLine] {
        var entries: [(time: TimeInterval, text: String, words: [LyricWord])] = []

        for rawLine in text.split(whereSeparator: { $0.isNewline }) {
            var rest = Substring(String(rawLine).trimmingCharacters(in: .whitespaces))
            var times: [TimeInterval] = []

            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                guard let t = parseTimestamp(tag) else { break }
                times.append(t)
                rest = rest[rest.index(after: close)...]
            }
            guard !times.isEmpty else { continue }

            let split = splitWords(String(rest), lineTime: times[0])
            let body = split.text
            for t in times {
                // Word times are moments in the song, so they only fit the line they were written for.
                entries.append((time: t, text: body, words: times.count == 1 ? split.words : []))
            }
        }

        let sorted = entries.enumerated().sorted { a, b in
            if a.element.time != b.element.time { return a.element.time < b.element.time }
            return a.offset < b.offset
        }.map { $0.element }

        return sorted.enumerated().map {
            LyricLine(id: $0.offset, time: $0.element.time, text: $0.element.text, words: $0.element.words)
        }
    }

    /// Spreads unsynced lyrics evenly over the song so something sensible can
    /// scroll by. Timing is approximate by nature.
    public static func estimate(fromPlain text: String, duration: TimeInterval) -> [LyricLine] {
        let rows = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !rows.isEmpty, duration > 0 else { return [] }

        let start = duration * 0.05
        let span = duration * 0.90
        return rows.enumerated().map { index, row in
            LyricLine(id: index, time: start + span * Double(index) / Double(rows.count), text: row)
        }
    }

    static func parseTimestamp(_ tag: Substring) -> TimeInterval? {
        var parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        // Some files write the fraction after a colon, [mm:ss:xx].
        if parts.count == 3, parts[2].allSatisfy(\.isNumber), !parts[2].isEmpty {
            parts = [parts[0], Substring("\(parts[1]).\(parts[2])")]
        }
        guard parts.count == 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1].replacingOccurrences(of: ",", with: "."))
        else { return nil }
        guard minutes >= 0, seconds >= 0, minutes.isFinite, seconds.isFinite else { return nil }
        return minutes * 60 + seconds
    }

    private static let wordTag = try! NSRegularExpression(pattern: "<(\\d+:\\d+(?:[.:,]\\d+)?)>")

    /// The words of a line with `<mm:ss.xx>` tags before them, and the line's text with the
    /// tags removed. Word timing is kept only when it is usable: at least two words, each
    /// starting no earlier than the one before.
    static func splitWords(_ body: String, lineTime: TimeInterval) -> (text: String, words: [LyricWord]) {
        let ns = body as NSString
        let matches = wordTag.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else {
            return (body.trimmingCharacters(in: .whitespaces), [])
        }

        var parts: [(time: TimeInterval, text: String)] = []
        var plain = ""
        func add(_ text: String, at time: TimeInterval) {
            guard !text.isEmpty else { return }
            plain += text
            if text.allSatisfy({ $0 == " " || $0 == "\t" }) {
                // Spaces between words belong to the word before.
                if !parts.isEmpty { parts[parts.count - 1].text += text }
            } else {
                parts.append((time: time, text: text))
            }
        }

        add(ns.substring(to: matches[0].range.location), at: lineTime)
        var usable = true
        for (i, match) in matches.enumerated() {
            let tag = ns.substring(with: match.range(at: 1))
            guard let time = parseTimestamp(Substring(tag)) else { usable = false; continue }
            let start = match.range.location + match.range.length
            let end = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
            add(ns.substring(with: NSRange(location: start, length: end - start)), at: time)
        }

        let text = plain.trimmingCharacters(in: .whitespaces)
        guard usable, parts.count >= 2 else { return (text, []) }
        if parts.indices.dropFirst().contains(where: { parts[$0].time < parts[$0 - 1].time }) { return (text, []) }
        parts[0].text = String(parts[0].text.drop(while: { $0 == " " || $0 == "\t" }))
        while let last = parts.last?.text, last.last == " " || last.last == "\t" {
            parts[parts.count - 1].text = String(last.dropLast())
        }
        let words = parts.filter { !$0.text.isEmpty }.map { LyricWord(time: $0.time, text: $0.text) }
        return (text, words.count >= 2 ? words : [])
    }
}

public enum LyricSync {
    /// How far the clock the lyrics follow is shifted: positive shows lines later. The lead
    /// pulls every line a little earlier on top of the offsets people set themselves.
    public static func offset(global: Double, track: Double, lead: Double) -> Double {
        global + track - lead
    }

    /// The new per-song shift that lines a lyric line up with the player's time `playerTime`
    /// (less `reaction`, the time a person takes to click it). `trackShift` is the song's shift
    /// now and `totalShift` is everything that is applied now (global, song and lead together).
    /// Rounded to 0.05 s; nil when the song needs no shift at all.
    public static func shiftToLineUp(lineTime: Double, playerTime: Double, reaction: Double, trackShift: Double, totalShift: Double) -> Double? {
        guard lineTime.isFinite, playerTime.isFinite, trackShift.isFinite, totalShift.isFinite else { return trackShift }
        let wanted = playerTime - reaction - lineTime
        let updated = ((trackShift + (wanted - totalShift)) * 20).rounded() / 20
        return abs(updated) < 0.05 ? nil : updated
    }

    /// What two "this line is being sung now" clicks, early and late in a song, say about its timing.
    public struct Fit: Equatable, Sendable {
        /// The song's own shift (what the nudge buttons change), in seconds.
        public var track: Double
        /// Player seconds per lyric second: above 1 when the lyrics run too fast for the song.
        public var stretch: Double
    }

    /// Works out the shift and the stretch that put both lines at the time the player was at when
    /// each was clicked (less `reaction`). A lyric copy timed for another cut of the song is
    /// usually right at one end and a few seconds off at the other; one shift cannot fix that.
    /// - Parameter others: the part of the total shift that does not come from this song (the
    ///   global shift, the lead and the video alignment).
    /// Nil when the clicks are too close together to say anything, or when they ask for more
    /// than 8 % stretch: that is two mis-clicks, not drift.
    public static func fit(
        first: (line: Double, player: Double),
        second: (line: Double, player: Double),
        reaction: Double,
        others: Double
    ) -> Fit? {
        let values = [first.line, first.player, second.line, second.player, reaction, others]
        guard values.allSatisfy(\.isFinite) else { return nil }
        let lineSpan = second.line - first.line
        let playerSpan = second.player - first.player
        guard abs(lineSpan) >= 10, abs(playerSpan) >= 10, lineSpan * playerSpan > 0 else { return nil }
        var stretch = playerSpan / lineSpan
        guard stretch >= 0.92, stretch <= 1.08 else { return nil }
        if abs(stretch - 1) < 0.0005 { stretch = 1 }
        stretch = (stretch * 10_000).rounded() / 10_000
        // The total shift that puts the first line on its click, minus what is not this song's.
        let total = (first.player - reaction) - first.line * stretch
        let track = ((total - others) * 20).rounded() / 20
        return Fit(track: track, stretch: stretch)
    }

    /// The lines with every time (and every word's time) scaled by `stretch`. A stretch of 1, or
    /// one that makes no sense, returns the lines as they are.
    public static func stretched(_ lines: [LyricLine], by stretch: Double) -> [LyricLine] {
        guard stretch.isFinite, stretch > 0.5, stretch < 2, abs(stretch - 1) >= 0.0005 else { return lines }
        return lines.map { line in
            LyricLine(
                id: line.id,
                time: line.time * stretch,
                text: line.text,
                words: line.words.map { LyricWord(time: $0.time * stretch, text: $0.text) }
            )
        }
    }

    /// A music video often starts with an intro or a skit the song does not have, and lyrics timed
    /// against the song then come early by that much. Nothing here hears the video, so this only
    /// notices the sign: the lyrics end a long time before the video does. Returns the shift, in
    /// whole seconds, that would put them right if the extra time is at the start, or nil when the
    /// lyrics fit the video (or the video is too far off to be the same song).
    /// - A closing empty line is the end of the singing; otherwise the last line is given a few
    ///   seconds to be sung.
    public static func introGuess(lines: [LyricLine], duration: Double, minimum: Double = 18, maximum: Double = 120) -> Int? {
        guard duration.isFinite, duration > 0, let last = lines.last, last.time.isFinite else { return nil }
        let end = last.time + (last.text.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : 4)
        let gap = duration - end
        guard gap >= minimum, gap <= maximum else { return nil }
        // A few tenths of a second of silence belong to the end of any song.
        return Int((gap - 0.7).rounded())
    }

    /// How long line `index` should stay up before it counts as stuck: its own length by the
    /// lyrics' timing plus some slack. Nil for the last line, which has no end to go by.
    public static func stuckAfter(index: Int, in lines: [LyricLine], slack: TimeInterval = 10) -> TimeInterval? {
        guard lines.indices.contains(index), lines.indices.contains(index + 1) else { return nil }
        return max(0, lines[index + 1].time - lines[index].time) + slack
    }

    /// Index of the last line whose time is <= `position`, or nil before the first line.
    public static func currentIndex(in lines: [LyricLine], at position: TimeInterval) -> Int? {
        guard let first = lines.first, position >= first.time else { return nil }
        var low = 0
        var high = lines.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lines[mid].time <= position {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }
}
