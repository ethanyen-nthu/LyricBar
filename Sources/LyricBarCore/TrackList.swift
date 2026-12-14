// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The songs inside one long video, read from the timestamps its uploader put in the
/// description: "0:00 Artist - Song", "2. 3:41 Song", "[12:05] Song (Artist)", "Song - 15:20".
/// A mix, a compilation or a "playlist" video is one video to YouTube, so the video's own title
/// names none of its songs. The list is what tells where each song starts.
public enum TrackList {
    public struct Entry: Equatable, Sendable {
        /// Where the song starts and ends in the video, in seconds.
        public var start: Double
        public var end: Double
        /// What the uploader wrote next to the time, "Artist - Song" or just the song.
        public var text: String
        /// True when the start was worked out from the songs' lengths and not written in the description.
        public var estimated: Bool

        public init(start: Double, end: Double, text: String, estimated: Bool = false) {
            self.start = start
            self.end = end
            self.text = text
            self.estimated = estimated
        }

        public var length: Double { end - start }
    }

    /// Only a long video is read this way. A single song with "0:00 Intro, 0:40 Verse" in its
    /// description is still one song.
    public static let shortestVideo: Double = 600

    /// The songs of a video, or nil when the description holds no usable list.
    public static func parse(description: String, duration: Double) -> [Entry]? {
        guard duration >= shortestVideo else { return nil }
        var run = longestRun(of: candidates(in: description), duration: duration)
        // Text copied off a page can come without its line breaks: break it before each time.
        if (run?.count ?? 0) < 3 { run = longestRun(of: candidates(in: breakBeforeTimes(description)), duration: duration) }
        guard let run, run.count >= 3 else { return nil }

        var entries: [Entry] = []
        for (index, item) in run.enumerated() {
            // The first one starts the video, whatever the uploader's first time says.
            let start = index == 0 ? 0 : item.seconds
            let end = index + 1 < run.count ? run[index + 1].seconds : duration
            entries.append(Entry(start: start, end: max(end, start + 1), text: item.text))
        }
        // Songs are minutes long. A list of half-minute pieces is the parts of one song, or a
        // list of something else.
        let lengths = entries.map(\.length).sorted()
        guard lengths[lengths.count / 2] >= 60 else { return nil }
        return entries
    }

    /// The entry playing at `position`.
    /// The list with the song start nearest `time` moved to `time`, and the song before it ending there.
    /// For a list that was guessed: the person says where a song really starts. The first song's
    /// start stays at 0. Nil when no start is within `reach` seconds, or when moving it would put it
    /// less than 5 s from the next or the previous start.
    public static func movingNearestStart(to time: Double, in entries: [Entry], reach: Double = 150) -> (entries: [Entry], index: Int)? {
        guard entries.count >= 2, time.isFinite else { return nil }
        var best: Int?
        for k in 1..<entries.count {
            let distance = abs(entries[k].start - time)
            if distance <= reach, best == nil || distance < abs(entries[best!].start - time) { best = k }
        }
        guard let k = best else { return nil }
        let earliest = entries[k - 1].start + 5
        let latest = entries[k].end - 5
        guard time >= earliest, time <= latest else { return nil }
        var moved = entries
        let before = entries[k].start
        moved[k].start = time
        moved[k - 1].end = time
        // A list that was guessed from the songs' lengths drifts the same way all along: what one start
        // was out by, the ones after it are out by about as much, in proportion to what is left of the
        // video. So the later guessed starts move with it, and the last song still ends where the video does.
        let finish = entries[entries.count - 1].end
        if entries[k].estimated, finish - before > 1, finish - time > 10, k + 1 < entries.count {
            let scale = (finish - time) / (finish - before)
            for j in (k + 1)..<entries.count where entries[j].estimated {
                let start = time + (entries[j].start - before) * scale
                moved[j].start = start
                moved[j - 1].end = start
            }
        }
        return (moved, k)
    }

    public static func index(in entries: [Entry], at position: Double) -> Int? {
        guard !entries.isEmpty, position.isFinite else { return nil }
        if position < 0 { return 0 }
        if let hit = entries.firstIndex(where: { position >= $0.start && position < $0.end }) { return hit }
        return position >= (entries.last?.end ?? 0) ? entries.count - 1 : nil
    }

    // MARK: Reading the lines

    struct Candidate: Equatable {
        var seconds: Double
        var text: String
    }

    private static let timePattern = try! NSRegularExpression(
        pattern: #"(?<![\d:])(?:(\d{1,2}):)?([0-5]?\d):([0-5]\d)(?![\d:])"#
    )

    private static let anyTime = try! NSRegularExpression(pattern: #"(?<![\d:\n])((?:\d{1,2}:)?[0-5]?\d:[0-5]\d)(?![\d:])"#)

    static func breakBeforeTimes(_ text: String) -> String {
        anyTime.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\n$1")
    }

    static func candidates(in description: String) -> [Candidate] {
        var out: [Candidate] = []
        for rawLine in description.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, line.count <= 220, let parsed = parse(line: line) else { continue }
            out.append(parsed)
        }
        return out
    }

    private static func parse(line: String) -> Candidate? {
        let whole = NSRange(line.startIndex..., in: line)
        guard let match = timePattern.firstMatch(in: line, range: whole), let range = Range(match.range, in: line) else { return nil }

        func number(_ group: Int) -> Double {
            guard let r = Range(match.range(at: group), in: line) else { return 0 }
            return Double(line[r]) ?? 0
        }
        let seconds = number(1) * 3600 + number(2) * 60 + number(3)

        let before = String(line[..<range.lowerBound])
        let after = String(line[range.upperBound...])

        // The time first: "0:00 Song", "1. [0:00] Song", "0:00 - 3:41 Song", "▶ 0:00 – Song".
        if isOnlyMarks(before) {
            var rest = after
            // "0:00 - 3:41 Song": the end time is not part of the name.
            if let second = timePattern.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
               let secondRange = Range(second.range, in: rest),
               isOnlyMarks(String(rest[..<secondRange.lowerBound])) {
                rest = String(rest[secondRange.upperBound...])
            }
            return named(seconds: seconds, text: rest, timeFirst: true)
        }
        // The time last: "Song - 3:41", "Song (3:41)".
        if isOnlyMarks(after) {
            return named(seconds: seconds, text: before, timeFirst: false)
        }
        return nil
    }

    /// Nothing but list numbers, brackets, dashes and the like.
    private static func isOnlyMarks(_ text: String) -> Bool {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces))
        // "12." or "03)" or "#4" in front.
        if let end = rest.firstIndex(where: { !$0.isNumber && $0 != "#" }), end > rest.startIndex {
            let digits = rest[rest.startIndex..<end]
            if digits.count <= 3, ".)]:、-–— ".contains(rest[end]) { rest = rest[rest.index(after: end)...] }
        }
        return !rest.contains { $0.isLetter || $0.isNumber }
    }

    /// The name beside a time. What was only there to hold the time (its brackets, the dash after it)
    /// goes; a bracket that belongs to the name, like "(feat. X)", stays.
    private static func named(seconds: Double, text: String, timeFirst: Bool) -> Candidate? {
        let separators = CharacterSet(charactersIn: " \t-–—_:|~•·.,;").union(.whitespaces)
        let closers = CharacterSet(charactersIn: ")]}>）］｝＞」』】》")
        let openers = CharacterSet(charactersIn: "([{<（［｛＜「『【《")
        var scalars = Array(text.unicodeScalars)
        if timeFirst {
            // "[0:00] Song" leaves "] Song".
            while let first = scalars.first, separators.contains(first) || closers.contains(first) { scalars.removeFirst() }
        } else {
            // "Song (3:41)" leaves "Song (".
            while let last = scalars.last, separators.contains(last) || openers.contains(last) { scalars.removeLast() }
        }
        var name = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        // A list number in front: "3. Song".
        if let index = indexPrefix.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)), let r = Range(index.range, in: name) {
            name = String(name[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        guard name.count >= 2, name.contains(where: { $0.isLetter }) else { return nil }
        return Candidate(seconds: seconds, text: name)
    }

    private static let indexPrefix = try! NSRegularExpression(pattern: #"^#?\d{1,3}[\.\)、]\s+"#)

    /// The longest stretch of lines whose times only go up, which starts near the start.
    /// Other times in the description (a "follow me" line, a timestamp for a comment) fall away.
    private static func longestRun(of items: [Candidate], duration: Double) -> [Candidate]? {
        var best: [Candidate] = []
        var current: [Candidate] = []
        for item in items {
            if let last = current.last, item.seconds <= last.seconds {
                if current.count > best.count { best = current }
                current = []
            }
            if item.seconds < duration - 5 { current.append(item) }
        }
        if current.count > best.count { best = current }
        guard let first = best.first, first.seconds <= 15 else { return nil }
        return best
    }
}
