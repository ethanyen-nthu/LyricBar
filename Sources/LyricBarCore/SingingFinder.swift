// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Finds where in a song its lyrics belong by hearing when somebody is singing, without making out a single word.
///
/// Recognizing sung words over a band mostly fails, but hearing that there is a voice at all works for most songs and
/// in any language. A small network (`SingingModel`) says so for every moment, and the pattern of singing and
/// pauses is laid over the pattern the lyrics' own times make: line, pause, line, line, long break. Where the two fit
/// far better than anywhere else is where the lyrics belong. On 79 songs with hand-checked times that the network had
/// never heard, an answer it was sure of was right 98 times in 100 and typically 0.12 seconds off
/// (`scripts/singing-model`).
public struct SingingFinder: Sendable {
    public struct Answer: Equatable, Sendable {
        /// The lyrics have to be moved this much later (or earlier, below zero).
        public var shift: Double
        /// From 0 to 1, how sure that is.
        public var sureness: Double
        /// Seconds of the song that were heard for it.
        public var heard: Double

        public init(shift: Double, sureness: Double, heard: Double) {
            self.shift = shift
            self.sureness = sureness
            self.heard = heard
        }
    }

    /// An answer is acted on from here up, after at least this much of a song.
    public static let sureEnough = 0.95
    public static let shortest = 60.0
    /// A video, whose intro can be any length, has far more places to choose from, so it needs longer.
    public static let shortestWide = 90.0
    /// Long enough for whole songs, so that a part cut out near the end is noticed too.
    public static let longest = 420.0
    /// Shifts smaller than this are left alone: the answer is not finer than that for every song.
    public static let smallestShift = 0.5

    static let framesPerSecond = 50
    static let stepsPerSecond = 25
    /// How loud the songs it learnt from were, on average.
    static let usualPower: Float = 0.0142
    private static let maximumFrames = 50 * 60 * 15

    public let sampleRate: Double
    private let size: Int
    private let window: [Float]
    private let bank: [(first: Int, weights: [Float])]
    private var buffer: [Float] = []
    /// Samples of the stretch being heard that are already used up.
    private var used = 0
    private var taken = 0
    private var startsAt = 0.0
    /// The loudness of each band, fifty times a second, by place in the song.
    private var power: [Float] = []
    private var isHeard: [Bool] = []
    private var heardFrames = 0

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        var size = 256
        // About 43 thousandths of a second, as in the songs it learnt from.
        while Double(size * 2) <= sampleRate * 0.0475 { size *= 2 }
        self.size = size
        window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        func mel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
        let low = mel(100), high = mel(8_000), count = SingingModel.bands
        let edges = (0..<(count + 2)).map { i in 700 * (pow(10, (low + (high - low) * Double(i) / Double(count + 1)) / 2595) - 1) }
        bank = (0..<count).map { b in
            let a = edges[b], c = edges[b + 1], d = edges[b + 2]
            var weights = (0...(size / 2)).map { bin -> Double in
                let f = Double(bin) * sampleRate / Double(size)
                return max(0, min((f - a) / (c - a), (d - f) / (d - c)))
            }
            let sum = weights.reduce(0, +) + 1e-9
            let first = weights.firstIndex { $0 > 0 } ?? 0
            let last = weights.lastIndex { $0 > 0 } ?? first
            weights = weights[first...last].map { $0 / sum }
            return (first, weights.map(Float.init))
        }
    }

    /// Seconds of the song heard so far, each part of it counted once.
    public var heardSeconds: Double { Double(heardFrames) / Double(Self.framesPerSecond) }

    /// What follows was playing at this place in the song: the start, or after a pause or a jump.
    public mutating func begin(at position: Double) {
        buffer.removeAll(keepingCapacity: true)
        used = 0
        taken = 0
        startsAt = max(0, position)
    }

    /// Takes the next samples, mixed to one channel.
    public mutating func add(_ samples: [Float]) {
        buffer += samples
        let gain = 1 / pow(window.reduce(0, +), 2)
        while true {
            // Counted from the start of the stretch, so that rates that do not divide evenly never drift.
            let from = Int((Double(taken) * sampleRate / Double(Self.framesPerSecond)).rounded()) - used
            guard from + size <= buffer.count else { break }
            let frame = Int((startsAt * Double(Self.framesPerSecond)).rounded()) + taken
            taken += 1
            guard frame < Self.maximumFrames else { continue }
            var re = [Float](repeating: 0, count: size)
            var im = [Float](repeating: 0, count: size)
            for i in 0..<size { re[i] = buffer[from + i] * window[i] }
            SpectrumAnalyzer.fft(&re, &im)
            if isHeard.count <= frame {
                power += [Float](repeating: 0, count: (frame + 1 - isHeard.count) * SingingModel.bands)
                isHeard += [Bool](repeating: false, count: frame + 1 - isHeard.count)
            }
            for (b, band) in bank.enumerated() {
                var sum: Float = 0
                for (i, weight) in band.weights.enumerated() {
                    let bin = band.first + i
                    sum += weight * (re[bin] * re[bin] + im[bin] * im[bin])
                }
                power[frame * SingingModel.bands + b] = sum * gain
            }
            if !isHeard[frame] { heardFrames += 1 }
            isHeard[frame] = true
        }
        let done = max(0, Int((Double(taken) * sampleRate / Double(Self.framesPerSecond)).rounded()) - used)
        if done > 0 {
            buffer.removeFirst(min(done, buffer.count))
            used += done
        }
    }

    /// For every twenty-fifth of a second of the song, how likely somebody is singing, and whether it was heard at all.
    func singing() -> (chances: [Double], heard: [Bool]) {
        guard let first = isHeard.firstIndex(of: true), let last = isHeard.lastIndex(of: true) else { return ([], []) }
        // Whole steps, so that the answer's places are the song's.
        let from = first - first % 2
        let frames = last + 1 - from
        let values = Self.chances(power: Array(power[(from * SingingModel.bands)..<((last + 1) * SingingModel.bands)]), heard: Array(isHeard[from...last]))
        var chances = [Double](repeating: 0, count: from / 2) + values
        var heard = [Bool](repeating: false, count: from / 2)
        for step in 0..<values.count { heard.append(isHeard[from + step * 2] && (step * 2 + 1 >= frames || isHeard[from + step * 2 + 1])) }
        for i in chances.indices where !heard[i] { chances[i] = 0 }
        return (chances, heard)
    }

    /// `power` holds the bands of one frame after another.
    static func chances(power: [Float], heard: [Bool]) -> [Double] {
        let bands = SingingModel.bands
        let frames = heard.count
        var total: Float = 0
        var count: Float = 0
        for t in 0..<frames where heard[t] {
            count += 1
            for b in 0..<bands { total += power[t * bands + b] }
        }
        guard count > 0, total > 0 else { return [Double](repeating: 0, count: (frames + 1) / 2) }
        let gain = usualPower / (total / count)
        var input = [Float](repeating: 0, count: bands * frames)
        for b in 0..<bands {
            var sum: Float = 0
            for t in 0..<frames where heard[t] {
                let value = 10 * log10(gain * power[t * bands + b] + 1e-9)
                input[b * frames + t] = value
                sum += value
            }
            let mean = sum / count
            for t in 0..<frames { input[b * frames + t] = heard[t] ? (input[b * frames + t] - mean) / 12 : 0 }
        }
        return SingingModel.shared.logits(input, frames: frames).map { 1 / (1 + exp(-Double(min(max($0, -4), 4)))) }
    }

    /// Where the lyrics belong, judged by everything heard so far; nil when there is too little to go by.
    public func answer(lines: [(time: Double, text: String)], range: ClosedRange<Double>) -> Answer? {
        let sung = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard sung.count >= 8, heardSeconds >= 20 else { return nil }
        let (chances, heard) = singing()
        return Self.match(chances: chances, heard: heard, template: Self.template(sung), range: range)
    }

    // MARK: The lyrics as a pattern

    /// How long a line takes to sing, in syllables (a Chinese, Japanese or Korean character is one).
    static func units(_ text: String) -> Int {
        var count = 0
        var word = ""
        func end() {
            count += WordPace.syllables(word)
            word = ""
        }
        for character in text {
            if let scalar = character.unicodeScalars.first, LineProgress.isWide(scalar) {
                end()
                if character.isLetter { count += 1 }
            } else if character.isLetter || character.isNumber || "'\u{2019}".contains(character) {
                word.append(character)
            } else {
                end()
            }
        }
        end()
        return max(1, count)
    }

    /// The chance of singing at every step if the lyrics' times are right.
    static func template(_ lines: [(time: Double, text: String)]) -> [Double] {
        guard let last = lines.last else { return [] }
        let rate = Double(stepsPerSecond)
        var out = [Double](repeating: 0.08, count: Int((last.time + 15) * rate))
        let units = lines.map { Double(Self.units($0.text)) }
        var paces: [Double] = []
        for i in lines.indices.dropLast() {
            let gap = lines[i + 1].time - lines[i].time
            if gap > 0.5, gap < 12 { paces.append(gap / units[i]) }
        }
        paces.sort()
        let pace = min(max((paces.isEmpty ? 0.25 : paces[paces.count / 2]) * 0.8, 0.12), 0.4)
        for (i, line) in lines.enumerated() {
            let room = i + 1 < lines.count ? max(0, lines[i + 1].time - line.time) : 6
            let length = min(room, max(0.8, units[i] * pace * 1.25))
            let a = min(out.count, Int(line.time * rate)), b = min(out.count, Int((line.time + length) * rate))
            let c = min(out.count, Int((line.time + min(room, length * 1.6)) * rate))
            if a < b { for t in a..<b { out[t] = 0.92 } }
            if b < c { for t in b..<c { out[t] = max(out[t], 0.5) } }
        }
        return out
    }

    // MARK: Laying one over the other

    /// Steps looked at on either side to say that singing starts or stops here.
    static let reach = 8

    /// The change at every step: how much more there is just after it than just before.
    static func edges(_ x: [Double]) -> [Double] {
        var sums = [0.0]
        sums.reserveCapacity(x.count + 1)
        for value in x { sums.append(sums[sums.count - 1] + value) }
        var out = [Double](repeating: 0, count: x.count)
        guard x.count > 2 * reach else { return out }
        for i in reach...(x.count - reach) where i < x.count { out[i] = (sums[i + reach] - 2 * sums[i] + sums[i - reach]) / Double(reach) }
        return out
    }

    static func match(chances: [Double], heard: [Bool], template: [Double], range: ClosedRange<Double>) -> Answer? {
        guard let measured = Self.fits(chances: chances, heard: heard, template: template, range: range) else { return nil }
        return Answer(shift: measured.shift, sureness: sureness(measured.signs, wide: range.upperBound - range.lowerBound > 30), heard: measured.heard)
    }

    /// How well the lyrics fit at every shift, the best one, and the signs that say how far it can be trusted.
    struct Fits {
        var lowest: Int
        var values: [Double]
        var shift: Double
        var signs: [Double]
        var heard: Double

        var best: Double { signs[0] }

        /// The best fit within a third of a second of a shift.
        func value(near shift: Double) -> Double {
            let middle = Int((shift * Double(SingingFinder.stepsPerSecond)).rounded()) - lowest
            let from = max(0, middle - SingingFinder.reach), to = min(values.count - 1, middle + SingingFinder.reach)
            return from <= to ? values[from...to].max() ?? -1 : -1
        }
    }

    static func fits(chances: [Double], heard: [Bool], template: [Double], range: ClosedRange<Double>) -> Fits? {
        let rate = Double(stepsPerSecond)
        let places = heard.indices.filter { heard[$0] }
        guard places.count > 100, template.count > 100 else { return nil }
        // Only where there is enough on both sides to say what changed.
        var run = [Int](repeating: 0, count: heard.count + 1)
        for i in heard.indices { run[i + 1] = run[i] + (heard[i] ? 1 : 0) }
        let turns = heard.indices.filter { $0 >= reach && $0 + reach <= heard.count && run[$0 + reach] - run[$0 - reach] == 2 * reach }

        let mean = places.reduce(0) { $0 + chances[$1] } / Double(places.count)
        let voice = places.map { chances[$0] - mean }
        let voiceSize = voice.reduce(0) { $0 + $1 * $1 }.squareRoot() + 1e-6
        let changes = edges(chances)
        let change = turns.map { changes[$0] }
        let changeSize = change.reduce(0) { $0 + $1 * $1 }.squareRoot() + 1e-6

        let lowest = Int((range.lowerBound * rate).rounded(.up)), highest = Int((range.upperBound * rate).rounded(.down))
        guard lowest <= highest else { return nil }
        // Room on both sides, so that no shift falls off the end.
        let before = max(0, highest) + reach + 1
        let after = max(0, -lowest) + max(0, heard.count - template.count) + 2 * reach + 1
        let padded = [Double](repeating: 0.05, count: before) + template + [Double](repeating: 0.05, count: after)
        let paddedChanges = edges(padded)

        var fits: [Double] = []
        fits.reserveCapacity(highest - lowest + 1)
        for lag in lowest...highest {
            var sum = 0.0, squares = 0.0, product = 0.0
            for (i, place) in places.enumerated() {
                let s = padded[place - lag + before]
                sum += s
                squares += s * s
                product += voice[i] * s
            }
            let spread = max(0, squares - sum * sum / Double(places.count)).squareRoot() + 1e-6
            var changeSquares = 0.0, changeProduct = 0.0
            for (i, place) in turns.enumerated() {
                let e = paddedChanges[place - lag + before]
                changeSquares += e * e
                changeProduct += change[i] * e
            }
            fits.append(0.4 * product / (voiceSize * spread) + 0.6 * changeProduct / (changeSize * (changeSquares.squareRoot() + 1e-6)))
        }
        var best = 0
        for i in fits.indices where fits[i] > fits[best] { best = i }
        var runnerUp = -1.0, near = -1.0
        for i in fits.indices {
            if abs(i - best) > stepsPerSecond { runnerUp = max(runnerUp, fits[i]) }
            if abs(lowest + i) <= reach { near = max(near, fits[i]) }
        }
        let seconds = Double(places.count) / rate
        let shift = Double(lowest + best) / rate
        let margin = fits[best] - (runnerUp > -1 ? runnerUp : 0)
        let length = (seconds / 60).squareRoot()
        return Fits(lowest: lowest, values: fits, shift: shift, signs: [
            fits[best], margin, fits[best] - (near > -1 ? near : 0), log(seconds), margin * length, fits[best] * length, abs(shift) > 1.5 ? 1 : 0,
        ], heard: seconds)
    }

    /// Fitted on the 79 songs, for a song (a few seconds either way) and for a video (up to a minute and more).
    static func sureness(_ signs: [Double], wide: Bool) -> Double {
        let weights = wide
            ? [-1.2263, 1.314, -1.2266, 0.7162, 10.0872, 4.1021, 3.568]
            : [5.9768, -1.3464, 1.5866, 0.8733, 16.5242, 0.5071, -1.3084]
        let sum = zip(weights, signs).reduce(wide ? -8.5959 : -6.0352) { $0 + $1.0 * $1.1 }
        return 1 / (1 + exp(-sum))
    }

    /// Whether an answer may move the lyrics.
    public static func isSure(_ answer: Answer, range: ClosedRange<Double>) -> Bool {
        answer.sureness >= sureEnough && answer.heard >= (range.upperBound - range.lowerBound > 30 ? shortestWide : shortest)
    }
}
