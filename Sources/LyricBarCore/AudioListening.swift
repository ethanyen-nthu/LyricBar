// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The words that speech recognition heard in the music itself, with where in the song each one was.
///
/// The app listens in short windows (a minute of music is about the most recognition takes in one
/// go). Each window starts at some position in the song, and every word it hears comes with how many
/// seconds into the window it was. This puts them on the song's own clock.
public struct ListenedWords: Equatable, Sendable {
    /// What was heard, in song seconds, in time order.
    public private(set) var words: [CaptionWord] = []
    /// The stretches of the song that were listened to, in song seconds, in time order.
    public private(set) var spans: [ClosedRange<Double>] = []

    public init() {}

    public var isEmpty: Bool { words.isEmpty }

    /// Adds one window: the song was at `start` when listening began, listening went on for `length`
    /// seconds, and `segments` are what was heard, each with its time in seconds into the window.
    /// `rate` is the speed the song played at (a video at 0.9x covers 9 seconds of song in 10 of sound).
    /// Listening to the same part of the song again replaces what was heard there before.
    public mutating func add(start: Double, length: Double, rate: Double = 1, segments: [(time: Double, text: String)]) {
        guard length > 0, start >= 0, rate > 0 else { return }
        let span = start...(start + length * rate)
        words.removeAll { span.contains($0.time) }
        for segment in segments where segment.time >= 0 && segment.time <= length {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { words.append(CaptionWord(time: start + segment.time * rate, text: text)) }
        }
        words.sort { $0.time < $1.time }
        spans.append(span)
        spans.sort { $0.lowerBound < $1.lowerBound }
        var merged: [ClosedRange<Double>] = []
        for each in spans {
            if let last = merged.last, last.overlaps(each) {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, each.upperBound)
            } else {
                merged.append(each)
            }
        }
        spans = merged
    }

    /// How many seconds of the song have been listened to.
    public var seconds: Double { spans.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) } }
}

/// Lines the lyrics up with the music by what is heard in it.
///
/// A synced copy of the lyrics can be timed to another recording, or a player can report its
/// position a little off. Neither can be told from the lyrics alone. What is heard in the music
/// is the one source that says when the words are really sung, here, now. Recognition of singing
/// is far from perfect, so this takes only what many lines agree on, the same way the
/// caption-based alignment does (`LyricAlignment`), and asks for more listening when they do not.
public enum AudioListening {
    /// Seconds listened to in one go.
    public static let windowLength = 40.0
    /// Windows listened to for one song before giving up.
    public static let maximumWindows = 4
    /// A song's lyrics are at most about this far from what is heard (a different recording is not
    /// lined up by this: the lines would not agree).
    public static let songRange: ClosedRange<Double> = -12...12
    /// A shift smaller than this is within what listening can tell apart from none.
    public static let minimumShift = 0.5
    /// Lines that must agree before a shift is believed.
    public static let minimumAgreeing = 4
    /// A shift this many lines agree on is believed from the first window.
    public static let strongAgreeing = 7

    /// The shift that what was heard says, or nil when too few lines turn up. Positive: the words
    /// are sung that much later than the lyrics say, so the lines should be shown that much later.
    ///
    /// For a song (a narrow range of shifts) only the lines that fall where listening was done are
    /// tried, so a window that covered a tenth of the song is not held against it for the other nine tenths.
    public static func estimate(
        lines: [(time: Double, text: String)],
        listened: ListenedWords,
        range: ClosedRange<Double> = songRange
    ) -> AlignmentEstimate? {
        guard !listened.isEmpty else { return nil }
        var tried = lines
        if range.upperBound - range.lowerBound <= 30 {
            // Lines can only turn up inside a window if their time plus the shift falls there; the
            // shifts that are likely are small, so only a few seconds each side are allowed for.
            let before = min(range.upperBound, 6)
            let after = max(range.lowerBound, -6)
            tried = lines.filter { line in
                listened.spans.contains { line.time >= $0.lowerBound - before && line.time <= $0.upperBound - after }
            }
        }
        guard let found = LyricAlignment.estimate(
            lines: tried, words: listened.words, range: range,
            minimumAgreeing: minimumAgreeing, minimumShare: 0.08
        ), ShiftCheck.believable(found.offset, lines: lines, heard: listened.words) else { return nil }
        return found
    }

    /// Words of the lyrics that say the most about where in the song they are, for speech recognition to look out
    /// for: long ones and rare ones first.
    public static func hints(from lines: [String], limit: Int = 80) -> [String] {
        var count: [String: Int] = [:]
        var order: [String] = []
        for line in lines {
            for word in Set(line.split { !$0.isLetter && $0 != "'" && $0 != "\u{2019}" }.map(String.init)) where word.count >= 4 {
                if count[word, default: 0] == 0 { order.append(word) }
                count[word, default: 0] += 1
            }
        }
        return Array(order.sorted { (count[$0]!, -$0.count, $0) < (count[$1]!, -$1.count, $1) }.prefix(limit))
    }

    public enum Verdict: Equatable, Sendable {
        /// Not sure yet: listen to more of the song.
        case needMore
        /// Sure, and the lyrics are off by this much: move them.
        case move(AlignmentEstimate)
        /// Sure, and the lyrics already fit.
        case fits(AlignmentEstimate)
    }

    /// Whether to believe what listening says, given what it said after the window before.
    /// A shift is believed when many lines agree on it at once, or when it comes out the same
    /// (within `tolerance` seconds) after two windows in a row.
    public static func verdict(
        previous: AlignmentEstimate?, latest: AlignmentEstimate?, tolerance: Double = 0.6
    ) -> Verdict {
        guard let latest, latest.agreeing >= minimumAgreeing else { return .needMore }
        let steady = previous.map { abs($0.offset - latest.offset) <= tolerance } ?? false
        guard steady || latest.agreeing >= strongAgreeing else { return .needMore }
        return abs(latest.offset) >= minimumShift ? .move(latest) : .fits(latest)
    }

    /// The speech recognition locales to try for `language`, best first. A Mac keeps a language's own
    /// model only for the dictation languages it has added, so one without Mainland Mandarin may still
    /// have Taiwan's, and singing in either is heard the same way (the words are compared in one script).
    public static func languageCandidates(for language: String) -> [String] {
        switch language {
        case "zh-CN": return ["zh-CN", "zh-TW", "zh-HK"]
        case "zh-TW": return ["zh-TW", "zh-CN", "zh-HK"]
        case "en-US": return ["en-US", "en-GB", "en-AU", "en-CA", "en-IN"]
        default: return [language]
        }
    }

    /// The speech recognition language to listen in, from the writing of the lyrics: Korean,
    /// Japanese (any kana), Chinese, otherwise English. Nil when there is no text.
    public static func language(of lines: [String]) -> String? {
        var hangul = 0, kana = 0, han = 0, latin = 0
        for line in lines {
            for scalar in line.unicodeScalars {
                switch scalar.value {
                case 0xAC00...0xD7AF: hangul += 1
                case 0x3040...0x30FF: kana += 1
                case 0x3400...0x9FFF, 0xF900...0xFAFF: han += 1
                default: if scalar.properties.isAlphabetic { latin += 1 }
                }
            }
        }
        let total = hangul + kana + han + latin
        guard total > 0 else { return nil }
        if hangul * 3 >= total { return "ko-KR" }
        if kana * 10 >= total { return "ja-JP" }
        if han * 3 >= total { return "zh-CN" }
        return "en-US"
    }
}
