// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A caption word, or a short phrase, and when it was said, in seconds into the video.
public struct CaptionWord: Equatable, Sendable {
    public var time: Double
    public var text: String

    public init(time: Double, text: String) {
        self.time = time
        self.text = text
    }
}

/// How far a video runs ahead of the lyrics' own timing.
public struct AlignmentEstimate: Equatable, Sendable {
    /// Seconds the video is ahead of the lyrics. Positive: the video starts with something before
    /// the song (an intro, a title card), so lines timed against the song come that much too early.
    public var offset: Double
    /// How many lyric lines agree on it, and how many were tried.
    public var agreeing: Int
    public var tested: Int

    public init(offset: Double, agreeing: Int, tested: Int) {
        self.offset = offset
        self.agreeing = agreeing
        self.tested = tested
    }

    /// A shift smaller than this is noise, or already within what the lead and the offsets cover.
    public var isWorthApplying: Bool { abs(offset) >= LyricAlignment.minimumShift }
}

/// Lines the lyrics up with a video by what the video's captions say.
///
/// Lyrics found by name are timed against the recording, but a video often starts with an intro
/// or is cut differently, so every line comes early or late by the same amount. YouTube's own
/// captions know when words were said in this very video. Each lyric line is looked for among
/// the caption words; where it turns up, minus where the lyrics say it is, is a guess at the
/// shift. A song's lines mostly agree, and the shift is taken only when several lines do.
public enum LyricAlignment {
    public static let minimumShift = 1.5
    /// Shifts outside this are not believed: a longer intro is a different recording.
    public static let range: ClosedRange<Double> = -20...90

    /// Small words and ad-libs that say nothing about where in the song a line is.
    static let stop: Set<String> = [
        "the", "and", "you", "your", "are", "for", "but", "not", "was", "with", "that", "this", "have", "just", "got",
        "its", "all", "can", "cant", "dont", "wont", "him", "her", "she", "his", "they", "them", "then", "than", "from",
        "what", "when", "who", "how", "out", "one", "too", "now", "yeah", "yea", "oh", "ooh", "uh", "hey", "la", "na",
        "woah", "whoa", "mmm", "huh", "ayy", "aye"
    ]

    /// Very common characters, which say nothing about where in a song a line is.
    static let commonCJK: Set<Character> = Set("的了我你他她它是不在有和就都也这那一人吧啊呀吗呢么着过来去要会说给把被让对与跟")

    /// The words of a line, to be compared. Latin words of two letters or more (no accents, no case,
    /// no apostrophes); Chinese, Japanese and Korean text one character at a time, with Chinese read
    /// in its Simplified spelling so either script matches either.
    public static func tokens(_ text: String) -> [String] {
        let flat = ChineseScript.convert(text, .toSimplified)
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
        var out: [String] = []
        var word = ""

        func endWord() {
            if word.count >= 2 { out.append(word) }
            word = ""
        }
        for ch in flat {
            if ch == "'" || ch == "\u{2019}" { continue }
            if isCJK(ch) {
                endWord()
                if !commonCJK.contains(ch) { out.append(String(ch)) }
            } else if ch.isLetter || ch.isNumber {
                word.append(ch)
            } else {
                endWord()
            }
        }
        endWord()
        return out
    }

    private static func isCJK(_ ch: Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value else { return false }
        return (0x3400...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v)
            || (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v)
    }

    private struct Vote {
        var offset: Double
        var weight: Double
        var line: Int
    }

    /// The shift that most lines agree on, or nil when too few lines turn up in the captions to say.
    /// A live performance or a clip cut from a longer song can start anywhere in the song, so it
    /// is given a wider range of shifts to look through (`performanceRange`).
    public static let performanceRange: ClosedRange<Double> = -300...90

    public static func estimate(
        lines: [(time: Double, text: String)],
        words: [CaptionWord],
        range: ClosedRange<Double> = LyricAlignment.range,
        minimumAgreeing: Int = 3,
        minimumShare: Double = 0.15
    ) -> AlignmentEstimate? {
        var heard: [(time: Double, token: String)] = []
        for word in words {
            for token in tokens(word.text) { heard.append((word.time, token)) }
        }
        guard heard.count >= 12 else { return nil }
        heard.sort { $0.time < $1.time }

        var votes: [Vote] = []
        var tested = 0
        for (index, line) in lines.enumerated() {
            let want = Set(tokens(line.text).filter { !stop.contains($0) })
            guard want.count >= 3 else { continue }
            tested += 1

            // How long this line takes to sing, from the line after it.
            let next = index + 1 < lines.count ? lines[index + 1].time : line.time + 6
            let span = min(10, max(3, next - line.time + 1.5))

            var found: [(time: Double, score: Double)] = []
            for i in heard.indices where want.contains(heard[i].token) {
                let start = heard[i].time
                var seen = Set<String>()
                var j = i
                while j < heard.count, heard[j].time <= start + span {
                    if want.contains(heard[j].token) { seen.insert(heard[j].token) }
                    j += 1
                }
                let ratio = Double(seen.count) / Double(want.count)
                if seen.count >= 3, ratio >= 0.6 { found.append((start, ratio)) }
            }

            // One candidate per time the line is sung (windows that start a word or two later in the same
            // singing are parts of it, not new places): the one that holds the most of the line.
            var candidates: [Double] = []
            var groupStart = -Double.infinity
            var best: (time: Double, score: Double)?
            for item in found {
                if item.time - groupStart > span {
                    if let best { candidates.append(best.time) }
                    groupStart = item.time
                    best = item
                } else if let current = best, item.score > current.score {
                    best = item
                }
            }
            if let best { candidates.append(best.time) }

            let offsets = candidates.map { $0 - line.time }.filter { range.contains($0) }
            guard !offsets.isEmpty else { continue }
            // A line that is sung again (a chorus) turns up in several places; its one vote is shared out.
            for offset in offsets { votes.append(Vote(offset: offset, weight: 1 / Double(offsets.count), line: index)) }
        }
        guard !votes.isEmpty else { return nil }

        var bins: [Int: Double] = [:]
        for vote in votes { bins[Int(vote.offset.rounded()), default: 0] += vote.weight }
        func score(_ bin: Int) -> Double { (bins[bin - 1] ?? 0) + (bins[bin] ?? 0) + (bins[bin + 1] ?? 0) }

        guard let centre = bins.keys.max(by: { a, b in
            let (sa, sb) = (score(a), score(b))
            return sa != sb ? sa < sb : abs(a) > abs(b)
        }) else { return nil }
        let bestScore = score(centre)
        // Another shift nearly as popular means the lines do not agree.
        let rival = bins.keys.filter { abs($0 - centre) > 3 }.map(score).max() ?? 0
        guard rival * 2 <= bestScore else { return nil }

        let supporters = votes.filter { abs($0.offset - Double(centre)) <= 1.5 }
        let agreeing = Set(supporters.map { $0.line }).count
        guard agreeing >= minimumAgreeing, Double(agreeing) >= minimumShare * Double(tested) else { return nil }
        let sorted = supporters.map { $0.offset }.sorted()
        let median = sorted[sorted.count / 2]
        return AlignmentEstimate(offset: (median * 10).rounded() / 10, agreeing: agreeing, tested: tested)
    }
}
