// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// What following the singing found out about one song's lyrics, kept so that the next time it is right from the
/// first second: how far all lines are off, where a part of the song is missing or added, and single lines that come
/// at the wrong moment.
///
/// It belongs to one copy of the lyrics (`fingerprint`). With another copy it says nothing.
public struct SongTiming: Codable, Equatable, Sendable {
    /// From this line on the lyrics are off by something else than before it, because this recording has a part cut
    /// out or put in there.
    public struct Break: Codable, Equatable, Sendable {
        /// Lines from here up to `resume` are in the part that was cut out, and are not sung.
        public var skipFrom: Int
        public var resume: Int
        /// Seconds the lines from `resume` on come later (below zero: earlier) than the ones before.
        public var later: Double

        public init(skipFrom: Int, resume: Int, later: Double) {
            self.skipFrom = skipFrom
            self.resume = resume
            self.later = later
        }
    }

    public var fingerprint: String
    /// Seconds all lines come later than the lyrics say.
    public var shift: Double
    public var sureness: Double
    public var part: Break?
    /// Seconds single lines come later, by their number.
    public var moves: [Int: Double]
    /// When each piece of a line (`LineProgress.tokens`) was heard to be sung, by the line's number: moments in the song,
    /// whatever the shift. Nil in files from before 0.7.61.
    public var words: [Int: [Double]]?
    /// Lines nobody sings in this version of the song.
    public var absent: Set<Int>?
    /// How often most of the song was listened to for its words.
    public var heardTimes: Int?
    public var savedAt: Date

    public init(fingerprint: String, shift: Double, sureness: Double, part: Break? = nil, moves: [Int: Double] = [:], words: [Int: [Double]]? = nil, savedAt: Date = Date()) {
        self.fingerprint = fingerprint
        self.shift = shift
        self.sureness = sureness
        self.part = part
        self.moves = moves
        self.words = words
        self.savedAt = savedAt
    }

    /// Lines sung faster or slower than their times say, and shifted: all of them by what is right in the middle of the song, and
    /// each by what is left.
    public static func sloped(_ lines: [LyricLine], _ found: WordEar.Shift, words: [Int: [Double]]? = nil) -> SongTiming {
        let moves = lines.map { found.sung($0.time) - $0.time }, sorted = moves.sorted()
        let middle = sorted.isEmpty ? found.by : sorted[sorted.count / 2]
        var timing = SongTiming(fingerprint: fingerprint(of: lines), shift: middle, sureness: 0.99, words: words)
        for (i, move) in moves.enumerated() { timing.moves[i] = move - middle }
        return timing
    }

    /// Whether single lines, and not only all of them together, are put somewhere else.
    public var changesLines: Bool { part != nil || !moves.isEmpty || absent?.isEmpty == false || words?.isEmpty == false }

    /// Whether listening once more could still tell anything: not when nearly every line was heard, and what three times did not
    /// bring a fourth will not either.
    public func needsHearing(_ lines: [LyricLine]) -> Bool { share(of: lines) < 0.85 && (heardTimes ?? 0) < 3 }

    /// How many of these lines had their words heard, of those that have any.
    public func share(of lines: [LyricLine]) -> Double {
        let sung = lines.filter { $0.text.contains { $0.isLetter } && absent?.contains($0.id) != true }
        guard !sung.isEmpty else { return 0 }
        return Double(sung.filter { words?[$0.id] != nil }.count) / Double(sung.count)
    }

    /// When each line, as the source timed it, should be sung in the song; nil for one that is in a part cut out.
    public static func expected(_ lines: [LyricLine], timing: SongTiming?, shownLater shift: Double) -> [Double?] {
        lines.enumerated().map { i, line in
            guard let timing, timing.fingerprint == fingerprint(of: lines) else { return line.time + shift }
            if timing.absent?.contains(i) == true { return nil }
            var by = shift + (timing.moves[i] ?? 0)
            if let part = timing.part { if i >= part.resume { by += part.later } else if i >= part.skipFrom { return nil } }
            return line.time + by
        }
    }

    /// The same for two copies of the lyrics whose lines come at the same times.
    public static func fingerprint(of lines: [LyricLine]) -> String {
        // FNV-1a, which unlike Swift's own hashing is the same in every run.
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for line in lines {
            var tenths = UInt64(bitPattern: Int64((line.time * 10).rounded()))
            for _ in 0..<4 {
                hash = (hash ^ (tenths & 0xFF)) &* 0x100_0000_01B3
                tenths >>= 8
            }
        }
        return "\(lines.count)-" + String(hash, radix: 16)
    }

    /// The lines with the break and the single moves put right, and the words where they were heard. `shift` is not in it:
    /// it is for all of them, and `shownLater` is how much later than their times the lines are shown because of it.
    public func repaired(_ lines: [LyricLine], shownLater: Double = 0) -> [LyricLine] {
        guard changesLines, Self.fingerprint(of: lines) == fingerprint else { return lines }
        let known = words ?? [:]
        // A line that was not heard yet is sung in the rhythm of the ones like it; best of all, of the same line in the last chorus.
        let learned = WordPace.learned(lines, heard: known)
        var out: [LyricLine] = []
        var last = -Double.infinity
        for (i, line) in lines.enumerated() {
            if absent?.contains(i) == true { continue }
            var by = moves[i] ?? 0
            if let part {
                if i >= part.resume { by += part.later } else if i >= part.skipFrom { continue }
            }
            // Word times that came with the lyrics are left alone, unless they are plainly another recording's.
            var pieces = LineProgress.tokens(line.text)
            if line.words.count >= 2, known[i].map({ Self.agrees(line, pieces, heard: $0, shownLater: shownLater + by) }) ?? true { pieces = [] }
            if let starts = known[i], pieces.count >= 2, starts.count == pieces.count, let first = starts.first {
                let time = max(last, first - shownLater)
                last = time
                out.append(LyricLine(id: out.count, time: time, text: line.text, words: zip(starts, pieces).map { LyricWord(time: max(time, $0 - shownLater), text: $1) }))
                continue
            }
            if let starts = known[i], starts.count == pieces.count, let first = starts.first { by = first - shownLater - line.time }
            let time = max(last, line.time + by)
            last = time
            let moved = time - line.time
            var words = line.words.map { LyricWord(time: $0.time + moved, text: $0.text) }
            if known[i] == nil, pieces.count >= 2, let pace = learned[i], pace.count == pieces.count,
               i + 1 >= lines.count || (pace.last ?? 0) < (lines[i + 1].time - line.time) * 1.05 {
                words = zip(pace, pieces).map { LyricWord(time: time + $0, text: $1) }
            }
            out.append(LyricLine(id: out.count, time: time, text: line.text, words: words))
        }
        return out
    }

    /// Whether the word times a line came with are about where its words were heard: half of them within 0.3 seconds.
    static func agrees(_ line: LyricLine, _ pieces: [String], heard: [Double], shownLater: Double) -> Bool {
        guard pieces.count == heard.count, !pieces.isEmpty else { return true }
        // The sources cut lines in other places (into syllables), so each piece is found by where it starts in the text.
        var starts: [(at: Int, time: Double)] = []
        var at = 0
        for word in line.words {
            starts.append((at, word.time))
            at += word.text.filter { $0 != " " }.count
        }
        var gaps: [Double] = []
        at = 0
        for (piece, time) in zip(pieces, heard) {
            if let own = starts.last(where: { $0.at <= at }) { gaps.append(abs(own.time + shownLater - time)) }
            at += piece.filter { $0 != " " }.count
        }
        return gaps.sorted()[gaps.count / 2] <= 0.3
    }
}

/// What hearing the words says about all lines together.
public enum HeardWords {
    /// How much later than `expected` the lines are really sung, when enough of them agree on it.
    public static func shift(_ heard: [Int: WordEar.Line], expected: [Double?]) -> Double? {
        let moves = heard.compactMap { i, line -> Double? in
            guard line.score > -4, let first = line.starts.first, let time = expected[i] else { return nil }
            return first - time
        }.sorted()
        guard moves.count >= 8 else { return nil }
        let middle = moves[moves.count / 2]
        guard Double(moves.filter { abs($0 - middle) < 0.4 }.count) >= 0.7 * Double(moves.count) else { return nil }
        return middle
    }

    /// The words to keep: what was heard now, and from before what was not heard this time.
    public static func merged(_ old: [Int: [Double]]?, with new: [Int: WordEar.Line]) -> [Int: [Double]] {
        var out = old ?? [:]
        for (i, line) in new { out[i] = line.starts.map { ($0 * 100).rounded() / 100 } }
        return out
    }
}

extension SingingFinder {
    /// What a whole song says about its lyrics, or nil when nothing can be said for sure. `answer` is what was found
    /// for all lines together, `lines` the lyrics as they came.
    public func timing(for lines: [LyricLine], answer: Answer?, range: ClosedRange<Double>) -> SongTiming? {
        let (chances, heard) = singing()
        return Self.timing(for: lines, answer: answer, range: range, chances: chances, heard: heard)
    }

    static func timing(for lines: [LyricLine], answer: Answer?, range: ClosedRange<Double>, chances: [Double], heard: [Bool]) -> SongTiming? {
        let sung = lines.enumerated().filter { !$0.element.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard sung.count >= 8 else { return nil }
        let mark = SongTiming.fingerprint(of: lines)
        var out: SongTiming?
        if let found = findBreak(sung.map { (time: $0.element.time, text: $0.element.text) }, near: answer?.shift ?? 0, range: range, chances: chances, heard: heard) {
            let shift = abs(found.first) < smallestShift ? 0 : found.first
            // The first line that would come after the break, and the first that still has its place after it.
            let skip = sung.first { $0.element.time + found.first >= found.at }?.offset ?? lines.count
            let resume = sung.first { $0.offset >= skip && $0.element.time + found.second >= found.at - 0.5 }?.offset ?? lines.count
            if resume < lines.count {
                out = SongTiming(fingerprint: mark, shift: shift, sureness: found.sureness, part: .init(skipFrom: skip, resume: resume, later: found.second - shift))
            }
        }
        if out == nil, let answer, isSure(answer, range: range) {
            out = SongTiming(fingerprint: mark, shift: abs(answer.shift) < smallestShift ? 0 : answer.shift, sureness: answer.sureness)
        }
        guard var timing = out else { return nil }
        // Where every line is now taken to be, more exactly than the shift that is used when it is small.
        let exact = timing.part == nil ? (answer?.shift ?? 0) - timing.shift : 0
        var places: [(line: Int, time: Double, timed: Bool)] = []
        for (i, line) in sung {
            var time = line.time + timing.shift + exact
            if let part = timing.part {
                if i >= part.resume { time += part.later } else if i >= part.skipFrom { continue }
            }
            places.append((i, time, line.words.count >= 2))
        }
        for (place, by) in strayLines(places.map(\.time), chances: chances, heard: heard) where !places[place].timed {
            // Somebody who timed every word also timed the line.
            timing.moves[places[place].line] = by + exact
        }
        return timing
    }

    // MARK: A part cut out or put in

    struct BreakFound: Equatable {
        var at: Double
        var first: Double
        var second: Double
        var sureness: Double
    }

    /// Looks for the one place where the lyrics go from being off by one amount to being off by another. Both parts
    /// have to be sure of their own answer, and each has to fit clearly worse with the other one's.
    static func findBreak(
        _ lines: [(time: Double, text: String)], near: Double, range: ClosedRange<Double>, chances: [Double], heard: [Bool]
    ) -> BreakFound? {
        let rate = Double(stepsPerSecond)
        let wide = range.upperBound - range.lowerBound > 30
        let base = wide ? near : 0
        // Twelve seconds either way of where the lyrics are, or for a video of where most of them seem to be.
        let reachable = -12.0...12.0
        let template = Self.template(lines.map { (time: max(0, $0.time + base), text: $0.text) })
        guard let from = heard.firstIndex(of: true), let to = heard.lastIndex(of: true), template.count > 100 else { return nil }
        let shortestPart = 40 * stepsPerSecond, count = to + 1 - from
        guard count >= 2 * shortestPart + 5 else { return nil }

        let lowest = Int(reachable.lowerBound * rate), highest = Int(reachable.upperBound * rate)
        let pad = highest + reach + 1
        let padded = [Double](repeating: 0.05, count: pad) + template
            + [Double](repeating: 0.05, count: max(0, chances.count - template.count) + 2 * pad)
        let paddedChanges = edges(padded)
        let changes = edges(chances)
        var share = 0.0, places = 0.0
        for i in from...to where heard[i] { share += chances[i]; places += 1 }
        share = min(max(share / places, 0.02), 0.98)
        // What a template value is worth with and without somebody singing, compared with knowing nothing.
        let yes = padded.map { log($0 / share) }, no = padded.map { log((1 - $0) / (1 - share)) }

        let cuts = Array(stride(from: from + shortestPart, to: to + 1 - shortestPart, by: 5))
        var bestBefore = [Double](repeating: -.infinity, count: cuts.count), beforeLag = [Int](repeating: 0, count: cuts.count)
        var bestAfter = bestBefore, afterLag = beforeLag
        var bestWhole = -Double.infinity
        var sums = [Double](repeating: 0, count: cuts.count)
        for lag in lowest...highest {
            var sum = 0.0
            var next = 0
            for i in from...to {
                if next < cuts.count, cuts[next] == i {
                    sums[next] = sum
                    next += 1
                }
                guard heard[i] else { continue }
                let j = i - lag + pad
                let p = min(max(chances[i], 0.02), 0.98)
                sum += p * yes[j] + (1 - p) * no[j] + 3 * changes[i] * paddedChanges[j]
            }
            bestWhole = max(bestWhole, sum)
            for c in cuts.indices {
                if sums[c] > bestBefore[c] { bestBefore[c] = sums[c]; beforeLag[c] = lag }
                if sum - sums[c] > bestAfter[c] { bestAfter[c] = sum - sums[c]; afterLag[c] = lag }
            }
        }
        guard let best = cuts.indices.max(by: { bestBefore[$0] + bestAfter[$0] < bestBefore[$1] + bestAfter[$1] }) else { return nil }
        let gain = (bestBefore[best] + bestAfter[best] - bestWhole) / (Double(count) / rate)
        guard gain > 1.1, abs(beforeLag[best] - afterLag[best]) > stepsPerSecond else { return nil }

        let cut = cuts[best]
        func half(_ inside: (Int) -> Bool) -> Fits? {
            let mask = heard.indices.map { heard[$0] && inside($0) }
            return fits(chances: chances.indices.map { mask[$0] ? chances[$0] : 0 }, heard: mask, template: template, range: reachable)
        }
        guard let one = half({ $0 < cut }), let two = half({ $0 >= cut }) else { return nil }
        let sure = min(sureness(one.signs, wide: false), sureness(two.signs, wide: false))
        guard sure > 0.9, abs(one.shift - two.shift) > 1,
              one.best - one.value(near: two.shift) > 0.15, two.best - two.value(near: one.shift) > 0.15 else { return nil }
        return BreakFound(at: Double(cut) / rate, first: base + one.shift, second: base + two.shift, sureness: sure)
    }

    // MARK: Single lines

    /// Lines that come at a moment when nothing starts, while close by, after a pause, singing plainly does. Only a
    /// line that has the one such moment around it to itself is moved: most lines follow the one before without a
    /// pause, and nothing can be said about those.
    static func strayLines(_ times: [Double], chances: [Double], heard: [Bool]) -> [(Int, Double)] {
        let rate = Double(stepsPerSecond)
        let side = 10, reach = 1.5
        var sums = [0.0], run = [0]
        for i in chances.indices {
            sums.append(sums[i] + chances[i])
            run.append(run[i] + (heard[i] ? 1 : 0))
        }
        guard chances.count > 4 * side else { return [] }
        func rise(_ i: Int) -> (before: Double, after: Double)? {
            guard i >= side, i + side <= chances.count, run[i + side] - run[i - side] == 2 * side else { return nil }
            return ((sums[i] - sums[i - side]) / Double(side), (sums[i + side] - sums[i]) / Double(side))
        }
        let rises = chances.indices.map { i in rise(i).map { $0.after - $0.before } ?? -1 }
        var starts: [Double] = []
        for i in chances.indices {
            guard rises[i] >= 0.65, let sides = rise(i), sides.before <= 0.2, sides.after >= 0.8,
                  rises[max(0, i - 5)...min(rises.count - 1, i + 5)].max() == rises[i] else { continue }
            starts.append(Double(i) / rate)
        }
        // Each start belongs to the line nearest to it.
        let owners = starts.map { start in times.indices.min { abs(times[$0] - start) < abs(times[$1] - start) } }
        var out: [(Int, Double)] = []
        for (i, time) in times.enumerated() {
            let near = starts.indices.filter { abs(starts[$0] - time) <= reach }
            guard near.count == 1, owners[near[0]] == i else { continue }
            let by = starts[near[0]] - time
            guard abs(by) >= 0.4, i == 0 || time + by > times[i - 1] + 0.3, i + 1 == times.count || time + by < times[i + 1] - 0.3 else { continue }
            out.append((i, by))
        }
        return out
    }
}
