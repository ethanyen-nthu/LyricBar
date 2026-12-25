// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Hears when each word of a song's lyrics is sung, while the song plays, from the sound alone.
///
/// The sound goes through `WordNet` twenty seconds at a time and is thrown away; what stays is how likely each speech sound
/// was at every moment. The lyrics say which sounds have to come in which order, and about when, and the likeliest way
/// to fit them all is where the words are. No word has to be recognized, which for singing over a band mostly fails.
///
/// On the 79 songs of JamendoLyrics (English, French, German, Spanish) with line times made worse on purpose, 93% of the words
/// came within 0.3 seconds of where people had marked them, against 67% for the best guess from the line times
/// (`scripts/word-model`).
public final class WordEar {
    /// What was heard of one line.
    public struct Line: Equatable, Sendable {
        /// When each piece of the line starts (`LineProgress.tokens`), in the song.
        public var starts: [Double]
        /// How well the sounds fit: around -2 for clear singing, below -6 for a guess.
        public var score: Double
    }

    static let gridSeconds = WordNet.stepSeconds
    /// Half an hour; nothing longer is a song.
    private static let maximumSteps = Int(1800 / WordNet.stepSeconds)
    /// How loud the songs it was tried on were.
    static let usualLoudness = 0.28

    private let net: WordNet
    private let sampleRate: Double
    private var resampler: Resampler
    /// Sound of the stretch being heard, `margin` steps of silence before its start.
    private var waiting: [Float] = []
    private var waitingFrom = 0.0
    private var power = 0.0
    private var counted = 0.0
    private var likely: [Float] = []
    private var isHeard: [Bool] = []

    public init(net: WordNet, sampleRate: Double) {
        self.net = net
        self.sampleRate = sampleRate
        resampler = Resampler(from: sampleRate, to: WordNet.sampleRate)
    }

    /// Seconds of the song that were heard.
    public var heardSeconds: Double { Double(isHeard.lazy.filter { $0 }.count) * Self.gridSeconds }

    /// What follows was playing at this place in the song: the start, or after a pause or a jump.
    public func begin(at position: Double) {
        finish()
        resampler = Resampler(from: sampleRate, to: WordNet.sampleRate)
        waiting = [Float](repeating: 0, count: WordNet.margin * WordNet.stride)
        waitingFrom = max(0, position) - Double(WordNet.margin) * Self.gridSeconds
    }

    /// Takes the next samples, in one channel. True when that finished another twenty seconds.
    @discardableResult
    public func add(_ samples: [Float]) -> Bool {
        guard !waiting.isEmpty else { return false }
        waiting += resampler.take(samples)
        var more = false
        while waiting.count >= WordNet.chunk {
            hear(Array(waiting[0..<WordNet.chunk]), steps: WordNet.steps - WordNet.margin)
            let used = (WordNet.steps - 2 * WordNet.margin) * WordNet.stride
            waiting.removeFirst(used)
            waitingFrom += Double(used) / WordNet.sampleRate
            more = true
        }
        return more
    }

    /// Looks at what is left of the stretch, which the next `begin` does too.
    public func finish() {
        defer { waiting = [] }
        let steps = waiting.count / WordNet.stride
        guard steps > WordNet.margin + 60 else { return }
        hear(waiting + [Float](repeating: 0, count: max(0, WordNet.chunk - waiting.count)), steps: min(steps, WordNet.steps))
    }

    private func hear(_ sound: [Float], steps: Int) {
        var sum = 0.0
        for sample in sound { sum += Double(sample * sample) }
        let level = (sum / Double(sound.count)).squareRoot()
        // Silence says nothing about how loud the song is, and nothing about its words.
        guard level > 0.0005 else { return }
        power += sum
        counted += Double(sound.count)
        let gain = Float(min(60, Self.usualLoudness / (power / counted).squareRoot()))
        let result = net.hear(sound.map { $0 * gain })
        let first = Int((waitingFrom / Self.gridSeconds).rounded())
        for step in WordNet.margin..<max(WordNet.margin, steps) {
            let at = first + step
            guard at >= 0, at < Self.maximumSteps else { continue }
            if isHeard.count <= at {
                likely += [Float](repeating: 0, count: (at + 1 - isHeard.count) * WordNet.sounds)
                isHeard += [Bool](repeating: false, count: at + 1 - isHeard.count)
            }
            for s in 0..<WordNet.sounds { likely[at * WordNet.sounds + s] = result[step * WordNet.sounds + s] }
            isHeard[at] = true
        }
    }

    // MARK: Fitting the words

    /// Where the words of the lines that were heard are. `times` is when each line should come, right to within
    /// `slack` seconds; `sounds` its pieces (`WordSounds`). Lines nobody heard are left out.
    public func place(_ sounds: [[[Int]]], times: [Double], slack: Double = 3) -> [Int: Line] {
        var out: [Int: Line] = [:]
        var from = 0
        while let start = isHeard[from...].firstIndex(of: true) {
            // Two stretches with a second or less between them are one.
            var end = start, at = start
            while at < isHeard.count, at - end <= Int(1 / Self.gridSeconds) { if isHeard[at] { end = at }; at += 1 }
            from = min(end + 1, isHeard.count)
            place(sounds, times, slack, in: start...end, into: &out)
        }
        return out
    }

    /// Where the words are with nothing known about when they come: lyrics that are text only, or timed to quite another
    /// version. The order of the lines has to be right, and most of the song heard. Nil when it cannot be trusted: on 79
    /// songs, 92% of the words came within 0.3 seconds where this gave an answer.
    public func placeFreely(_ sounds: [[[Int]]], duration: Double) -> [Int: Line]? {
        guard duration > 45, let first = isHeard.firstIndex(of: true), let last = isHeard.lastIndex(of: true) else { return nil }
        let steps = Int(duration / Self.gridSeconds)
        // What was not heard at the start or the end is mostly music, but not much of it may be missing.
        guard isHeard.lazy.filter({ $0 }).count * 100 >= steps * 88, first * 100 <= steps * 8, sounds.filter({ $0.contains { !$0.isEmpty } }).count >= 8 else { return nil }
        for at in first...last where !isHeard[at] {
            for s in 0..<WordNet.sounds { likely[at * WordNet.sounds + s] = s == WordSounds.nothing ? 0 : -14 }
        }
        var out: [Int: Line] = [:]
        place(sounds, [Double](repeating: 0, count: sounds.count), nil, in: first...last, into: &out)
        let scores = out.values.map(\.score).sorted()
        guard scores.count >= 8, scores[scores.count / 2] > -4 else { return nil }
        return out
    }

    /// `slack` nil: anywhere.
    private func place(_ sounds: [[[Int]]], _ times: [Double], _ slack: Double?, in range: ClosedRange<Int>, into out: inout [Int: Line]) {
        let grid = Self.gridSeconds, first = Double(range.lowerBound) * grid, last = Double(range.upperBound) * grid
        guard last - first > 8 else { return }
        var symbols: [Int] = [], low: [Int] = [], high: [Int] = []
        // For every symbol the line and the piece it belongs to.
        var owners: [(line: Int, piece: Int)] = []
        for i in sounds.indices where sounds[i].contains(where: { !$0.isEmpty }) {
            var a = 0, b = range.count
            if let slack {
                guard times[i] > first - 0.3 else { continue }
                let next = times[(i + 1)...].first { $0 > times[i] } ?? times[i] + 12
                let until = min(next, times[i] + 12)
                guard min(until, times[i] + 4) < last + 0.3 else { continue }
                a = Int(((times[i] - slack) / grid).rounded(.down)) - range.lowerBound
                b = Int(((until + slack) / grid).rounded(.up)) - range.lowerBound
            }
            for (j, piece) in sounds[i].enumerated() where !piece.isEmpty {
                // Chinese and Japanese are written without spaces, but the gap between pieces may be silent anyway.
                if !symbols.isEmpty { symbols.append(WordSounds.gap); low.append(a); high.append(b); owners.append((i, -1)) }
                for symbol in piece { symbols.append(symbol); low.append(a); high.append(b); owners.append((i, j)) }
            }
        }
        guard !symbols.isEmpty else { return }
        for n in symbols.indices.dropFirst() { low[n] = max(low[n], low[n - 1]); high[n] = max(high[n], high[n - 1]) }
        let steps = range.count
        guard let found = Self.fit(likely, from: range.lowerBound, steps: steps, symbols: symbols, low: low, high: high.map { min($0, steps - 1) }) else { return }

        var sums: [Int: (sum: Double, count: Int)] = [:]
        var starts: [Int: [Int: Int]] = [:]
        for (n, owner) in owners.enumerated() where owner.piece >= 0 {
            var best = -Float.infinity
            for t in found[n] { best = max(best, likely[(range.lowerBound + t) * WordNet.sounds + symbols[n]]) }
            sums[owner.line, default: (0, 0)].sum += Double(max(best, -14))
            sums[owner.line, default: (0, 0)].count += 1
            if starts[owner.line]?[owner.piece] == nil { starts[owner.line, default: [:]][owner.piece] = range.lowerBound + found[n].lowerBound }
        }
        for (i, total) in sums {
            guard let own = starts[i], let begins = own.values.min() else { continue }
            // A piece without a sound (a comma of its own) starts with the one before it.
            var row: [Double] = [], at = begins
            for j in sounds[i].indices {
                at = own[j] ?? at
                row.append(Double(at) * grid)
            }
            let line = Line(starts: row, score: total.sum / Double(total.count))
            if let old = out[i], old.score >= line.score { continue }
            out[i] = line
        }
    }

    /// The likeliest way for `symbols` to follow each other through the steps, each with "nothing new" after it as long as
    /// need be, and each only between its `low` and `high`: the steps each symbol takes. Nil when there is no way.
    static func fit(_ likely: [Float], from: Int, steps: Int, symbols: [Int], low: [Int], high: [Int]) -> [ClosedRange<Int>]? {
        let states = symbols.count * 2 + 1, kinds = WordNet.sounds, never = -Float.greatestFiniteMagnitude / 4
        var before = [Float](repeating: never, count: states), now = before
        // Only the states that can be reached at each step are kept: a song has thousands of steps and of symbols.
        var firstState = [Int](repeating: 0, count: steps)
        var rows: [[UInt8]] = []
        rows.reserveCapacity(steps)
        var open = 0, shut = 0
        for t in 0..<steps {
            // Symbols whose time is over, and symbols whose time has come.
            while shut < symbols.count, high[shut] < t { shut += 1 }
            while open < symbols.count, low[open] <= t { open += 1 }
            let a = shut * 2, b = min(states - 1, open * 2)
            firstState[t] = a
            guard b >= a else { return nil }
            var row = [UInt8](repeating: 0, count: b - a + 1)
            let at = (from + t) * kinds
            likely.withUnsafeBufferPointer { likely in
                before.withUnsafeBufferPointer { before in
                    now.withUnsafeMutableBufferPointer { now in
                        for s in a...b {
                            var best: Float, way: UInt8 = 0
                            if t == 0 {
                                best = s <= 1 ? 0 : never
                            } else {
                                best = before[s]
                                if s > 0, before[s - 1] > best { best = before[s - 1]; way = 1 }
                                if s & 1 == 1, s > 1, symbols[s / 2] != symbols[s / 2 - 1], before[s - 2] > best { best = before[s - 2]; way = 2 }
                            }
                            row[s - a] = way
                            now[s] = best <= never / 2 ? never : best + max(-14, likely[at + (s & 1 == 1 ? symbols[s / 2] : WordSounds.nothing)])
                        }
                    }
                }
            }
            rows.append(row)
            // What can no longer be reached must not be stepped from.
            for s in max(0, a - 3)..<a { now[s] = never }
            swap(&before, &now)
            if t + 1 < steps { for s in max(0, a - 3)...min(states - 1, b + 3) { now[s] = never } }
        }
        var s = before[states - 1] >= before[states - 2] ? states - 1 : states - 2
        guard before[s] > never / 2 else { return nil }
        var firstStep = [Int](repeating: -1, count: symbols.count), lastStep = firstStep
        for t in Swift.stride(from: steps - 1, through: 0, by: -1) {
            if s & 1 == 1 {
                firstStep[s / 2] = t
                if lastStep[s / 2] < 0 { lastStep[s / 2] = t }
            }
            s -= Int(rows[t][s - firstState[t]])
        }
        guard !firstStep.contains(-1) else { return nil }
        return zip(firstStep, lastStep).map { $0...$1 }
    }

    // MARK: Whom to believe

    /// Whether a line is where it was heard, and not only somewhere near: the sounds fit well, or they fit a little and
    /// the line comes about when it should (`usual` is how much later than their times the well-heard ones come).
    static func isBelieved(_ line: Line, time: Double, usual: Double) -> Bool {
        if line.score > -4 { return true }
        return line.score > -6 && abs((line.starts.first ?? .infinity) - time - usual) < 0.6
    }

    /// The lines worth using out of `place`. Empty when hardly any line fits, as when the lyrics are another song's.
    public static func believed(_ lines: [Int: Line], times: [Double]) -> [Int: Line] {
        let clear = lines.filter { $0.value.score > -4 }
        guard clear.count >= 3, clear.count * 8 >= lines.count else { return [:] }
        let moves = clear.compactMap { i, line in line.starts.first.map { $0 - times[i] } }.sorted()
        let usual = moves[moves.count / 2]
        return lines.filter { isBelieved($0.value, time: times[$0.key], usual: usual) }
    }
}

/// Brings sound to another rate, a stretch at a time, without what the new rate cannot hold.
struct Resampler {
    private static let phases = 64
    private let ratio: Double
    private let half: Int
    private let table: [Float]
    private var kept: [Float]
    /// Where in `kept` the next sample to make is.
    private var at: Double

    init(from: Double, to: Double) {
        ratio = from / to
        let widest = max(1, ratio)
        let half = Int((12 * widest).rounded(.up))
        let cut = min(1, 0.94 / widest)
        var table: [Float] = []
        table.reserveCapacity((Self.phases + 1) * half * 2)
        for phase in 0...Self.phases {
            var row = (0..<(half * 2)).map { i -> Double in
                let x = Double(i - half + 1) - Double(phase) / Double(Self.phases)
                let y = x * cut * Double.pi
                let wave = abs(y) < 1e-9 ? 1 : sin(y) / y
                let place = x / Double(half)
                return abs(place) >= 1 ? 0 : wave * (0.5 + 0.5 * cos(Double.pi * place))
            }
            let sum = row.reduce(0, +)
            row = row.map { $0 / sum }
            table += row.map(Float.init)
        }
        self.table = table
        self.half = half
        kept = [Float](repeating: 0, count: half - 1)
        at = Double(half - 1)
    }

    mutating func take(_ samples: [Float]) -> [Float] {
        kept += samples
        var out: [Float] = []
        out.reserveCapacity(Int(Double(samples.count) / ratio) + 2)
        let wide = half * 2
        while true {
            let whole = Int(at)
            guard whole + half < kept.count else { break }
            let row = Int(((at - Double(whole)) * Double(Self.phases)).rounded()) * wide
            var sum: Float = 0
            let first = whole - half + 1
            for i in 0..<wide { sum += kept[first + i] * table[row + i] }
            out.append(sum)
            at += ratio
        }
        let done = Int(at) - half + 1
        if done > 0 {
            kept.removeFirst(min(done, kept.count))
            at -= Double(done)
        }
        return out
    }
}
