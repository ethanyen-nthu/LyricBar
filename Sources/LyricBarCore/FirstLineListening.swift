// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Finds when the first line of a song is really sung, from what speech recognition heard in the music
/// from the start of the song on.
///
/// Lyrics timed to another recording, or to a video with an intro of its own, are late or early by one
/// steady amount, and the first line says what it is. Hearing it is enough to start the lyrics in the
/// right place, so the app can wait for it instead of guessing. Recognition of singing is unreliable,
/// so a line counts only when most of its words turn up together, and a lone line counts only when
/// nearly all of it does; otherwise the next line has to say the same thing.
public enum FirstLineListening {
    /// Lines from the top of the song that are tried (a first line the recognition misses can be
    /// found by one of the next).
    public static let linesTried = 5
    /// Seconds of sound handed to speech recognition at a time.
    public static let chunkLength = 10.0
    /// The most the first line can be late or early by, in seconds. (A video can open with a long intro.)
    public static let range: ClosedRange<Double> = -15...240
    /// A first line that is the only one heard must have this share of its words (and four of them).
    public static let loneShare = 0.8
    /// Two lines agree when the shifts they give are this close, in seconds.
    public static let agreement = 1.5

    public struct Found: Equatable, Sendable {
        /// How much later (positive) the first lines are sung than the lyrics say.
        public var offset: Double
        /// The line (index into the lyrics) that gave it.
        public var line: Int
        /// How many lines gave it (more than one when they agree).
        public var agreeing: Int
        /// How many lines were tried.
        public var tested: Int
    }

    private struct Match {
        var line: Int
        var shift: Double
        var ratio: Double
        var seen: Int
    }

    /// The shift that what was heard says, or nil when the first lines have not turned up (yet).
    /// `range` is what the first line can be late or early by here (`ShiftCheck.allowed`).
    public static func find(lines: [(time: Double, text: String)], heard: [CaptionWord], range: ClosedRange<Double> = FirstLineListening.range) -> Found? {
        search(lines: lines, heard: heard, range: range).flatMap { ShiftCheck.believable($0.offset, lines: lines, heard: heard) ? $0 : nil }
    }

    private static func search(lines: [(time: Double, text: String)], heard: [CaptionWord], range: ClosedRange<Double>) -> Found? {
        var tokens: [(time: Double, token: String)] = []
        for word in heard {
            for token in LyricAlignment.tokens(word.text) { tokens.append((word.time, token)) }
        }
        guard tokens.count >= 3 else { return nil }
        tokens.sort { $0.time < $1.time }

        var matches: [Match] = []
        var tested = 0
        for (index, line) in lines.enumerated() {
            let all = LyricAlignment.tokens(line.text)
            let want = Set(all.filter { !LyricAlignment.stop.contains($0) })
            guard want.count >= 3 else { continue }
            tested += 1
            if tested > linesTried { break }

            // How long this line takes to sing, from the line after it.
            let next = index + 1 < lines.count ? lines[index + 1].time : line.time + 6
            let duration = min(8, max(2, next - line.time))
            let span = min(10, max(3, duration + 1.5))
            // Where the line starts, from the word that was heard first: the words before it are
            // taken to be sung at an even pace.
            let perWord = min(0.8, max(0.15, duration * 0.7 / Double(max(all.count, 1))))

            // The first time the line is heard: of the places it turns up together, the one that
            // holds most of it, and (among equals) the earliest.
            var best: (start: Double, ratio: Double, seen: Int, token: String)?
            var groupStart = -Double.infinity
            for i in tokens.indices where want.contains(tokens[i].token) {
                let start = tokens[i].time
                if best != nil, start - groupStart > span { break }
                var seen = Set<String>()
                var j = i
                while j < tokens.count, tokens[j].time <= start + span {
                    if want.contains(tokens[j].token) { seen.insert(tokens[j].token) }
                    j += 1
                }
                let ratio = Double(seen.count) / Double(want.count)
                guard seen.count >= 3, ratio >= 0.6 else { continue }
                if best == nil {
                    groupStart = start
                    best = (start, ratio, seen.count, tokens[i].token)
                } else if let current = best, ratio > current.ratio {
                    best = (start, ratio, seen.count, tokens[i].token)
                }
            }
            guard let top = best else { continue }
            let before = Double(all.firstIndex(of: top.token) ?? 0)
            let shift = top.start - before * perWord - line.time
            guard range.contains(shift) else { continue }
            matches.append(Match(line: index, shift: shift, ratio: top.ratio, seen: top.seen))
        }
        guard !matches.isEmpty else { return nil }

        // Lines that agree (the shift of the earliest line is the one that is asked for).
        for anchor in matches {
            let together = matches.filter { abs($0.shift - anchor.shift) <= agreement }
            if together.count >= 2 {
                let shifts = together.map(\.shift).sorted()
                return Found(offset: tenth(shifts[shifts.count / 2]), line: anchor.line, agreeing: together.count, tested: tested)
            }
        }
        // One line alone must have been heard nearly whole.
        if let lone = matches.first(where: { $0.ratio >= loneShare && $0.seen >= 4 }) {
            return Found(offset: tenth(lone.shift), line: lone.line, agreeing: 1, tested: tested)
        }
        return nil
    }

    private static func tenth(_ value: Double) -> Double { (value * 10).rounded() / 10 }
}
