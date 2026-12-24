// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The key a song is in.
public struct SongKey: Equatable, Codable, Sendable {
    /// The home note, from 0 (C) to 11 (B).
    public var tonic: Int
    public var minor: Bool
    /// The person said so, so listening never changes it.
    public var byHand: Bool
    /// Which version of the listening found it (nil: by hand, or before 0.7.56, whose answers were too often wrong).
    public var heardBy: Int?

    public init(tonic: Int, minor: Bool, byHand: Bool = false, heardBy: Int? = nil) {
        self.tonic = ((tonic % 12) + 12) % 12
        self.minor = minor
        self.byHand = byHand
        self.heardBy = heardBy
    }

    /// The major key with the same notes: the key itself, or for A minor, C.
    public var scale: Int { minor ? (tonic + 3) % 12 : tonic }

    /// Whether a saved answer can still be believed.
    public var isTrusted: Bool { byHand || heardBy == KeyFinder.version }

    public func shifted(by semitones: Int) -> SongKey {
        SongKey(tonic: tonic + semitones, minor: minor, byHand: byHand, heardBy: heardBy)
    }

    /// The smallest move that gives the song the notes of the major key `target`. A minor song stays minor,
    /// in the minor key with those notes: moving a song up or down cannot make it major.
    public func semitones(toMajor target: Int) -> Int {
        MusicalKey.semitones(from: scale, to: target)
    }
}

/// Works out the key of a song from its sound, and keeps listening in case it changes.
///
/// Every third of a second it finds the notes sounding: the peaks of a long spectrum that stand out from what is
/// around them, after allowing for a recording tuned a bit sharp or flat. A small network (`KeyModel`), shown the
/// notes of about a second and a half at a time as seen from each of the twelve home notes, says how much they
/// sound like home. It learnt that from real songs whose keys were written down by people; how, and how well it
/// does on songs it never heard, is in `scripts/key-model`.
public struct KeyFinder: Sendable {
    /// Raised when the listening changes so much that keys found before should be found again.
    public static let version = 2

    static let window = 8192
    static let hop = 4096
    static let workingRate = 12_000.0
    /// The notes looked at: six octaves from the A at 55 Hz.
    static let firstNote = 33
    static let noteCount = 72
    /// Stretches of the spectrum shown to the network at a time.
    static let framesPerLook = 4
    /// How many looks back are remembered, about 45 seconds, so that a song that changes key is followed.
    static let memory = 33

    public let sampleRate: Double
    /// The answer so far.
    public private(set) var key: SongKey?
    /// How sure it is that the song has the notes of `key`, from 0 to 1.
    public private(set) var confidence = 0.0
    /// The other keys it could be, likeliest first.
    public private(set) var others: [SongKey] = []
    /// Seconds of music heard (silence not counted).
    public private(set) var seconds = 0.0
    /// How likely each key is by what has been heard lately: the major keys from C, then the minor ones.
    public private(set) var chances: [Double] = []

    private let factor: Int
    private let rate: Double
    private let hann: [Float]
    /// The filter in front of the lower rate, and the last samples it needs.
    private let lowPass: [Float]
    private var tail: [Float]
    private var untilNext: Int
    private var buffer: [Float] = []
    private var tuneX = 0.0
    private var tuneY = 0.0
    private var look = [Float](repeating: 0, count: KeyFinder.noteCount)
    private var lookFrames = 0
    private var looks: [KeyModel.Look] = []
    /// A different answer, and how many looks in a row it has been ahead.
    private var rival: (scale: Int, times: Int) = (-1, 0)

    /// `hint` is the key this song had the last time: it is the answer until what is heard clearly says otherwise.
    public init(sampleRate: Double, hint: SongKey? = nil) {
        self.sampleRate = sampleRate
        factor = max(1, Int((sampleRate / Self.workingRate).rounded()))
        rate = sampleRate / Double(factor)
        let n = Self.window
        hann = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
        // A windowed sinc that lets through what is below 4.5 kHz or so.
        let taps = factor * 16 + 1
        let cut = 0.42 / Double(factor)
        var filter = (0..<taps).map { i -> Double in
            let x = Double(i) - Double(taps - 1) / 2
            let sinc = x == 0 ? 2 * cut : sin(2 * Double.pi * cut * x) / (Double.pi * x)
            return sinc * (0.5 - 0.5 * cos(2 * Double.pi * (Double(i) + 0.5) / Double(taps)))
        }
        let sum = filter.reduce(0, +)
        filter = filter.map { $0 / sum }
        lowPass = factor == 1 ? [1] : filter.map(Float.init)
        tail = [Float](repeating: 0, count: lowPass.count - 1)
        untilNext = 0
        key = hint
        hinted = hint != nil
        buffer.reserveCapacity(n * 2)
    }

    private var hinted: Bool

    /// Takes the next stretch of the song, mixed to one channel.
    public mutating func add(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        let taps = lowPass.count
        let line = tail + samples
        var at = untilNext
        line.withUnsafeBufferPointer { l in
            lowPass.withUnsafeBufferPointer { f in
                while at + taps <= l.count {
                    var sum: Float = 0
                    for i in 0..<taps { sum += l[at + i] * f[i] }
                    buffer.append(sum)
                    at += factor
                }
            }
        }
        untilNext = at - (line.count - (taps - 1))
        tail = Array(line.suffix(taps - 1))

        var start = 0
        while buffer.count - start >= Self.window {
            hear(from: start)
            start += Self.hop
        }
        if start > 0 { buffer.removeFirst(min(start, buffer.count)) }
    }

    private mutating func hear(from start: Int) {
        let n = Self.window
        var re = [Float](repeating: 0, count: n)
        var im = [Float](repeating: 0, count: n)
        var energy: Float = 0
        for i in 0..<n {
            let v = buffer[start + i]
            energy += v * v
            re[i] = v * hann[i]
        }
        guard (energy / Float(n)).squareRoot() > 0.001 else { return }
        SpectrumAnalyzer.fft(&re, &im)
        var size = [Double](repeating: 0, count: n / 2 + 1)
        for bin in 0...(n / 2) { size[bin] = Double(re[bin] * re[bin] + im[bin] * im[bin]).squareRoot() }
        guard let notes = Self.notes(in: size, rate: rate, tuneX: &tuneX, tuneY: &tuneY) else { return }
        for i in 0..<Self.noteCount { look[i] += notes[i] / Float(Self.framesPerLook) }
        lookFrames += 1
        seconds += Double(seconds == 0 ? n : Self.hop) / rate
        guard lookFrames == Self.framesPerLook else { return }
        looks.append(KeyModel.shared.look(look))
        if looks.count > Self.memory { looks.removeFirst() }
        look = [Float](repeating: 0, count: Self.noteCount)
        lookFrames = 0
        chances = KeyModel.shared.chances(looks)
        decide()
    }

    /// How strongly each of the 72 notes sounds, at a length of one, or nil when nothing does.
    static func notes(in size: [Double], rate: Double, tuneX: inout Double, tuneY: inout Double) -> [Float]? {
        let n = Double(window)
        let low = max(2, Int(50 * n / rate))
        let high = min(size.count - 2, Int(3_500 * n / rate))
        var loudest = 0.0
        for bin in low..<high { loudest = max(loudest, size[bin]) }
        guard loudest > 0 else { return nil }
        var running = [Double](repeating: 0, count: size.count + 1)
        for bin in 0..<size.count { running[bin + 1] = running[bin] + size[bin] }

        var peaks: [(pitch: Double, weight: Double)] = []
        for bin in low..<high where size[bin] > size[bin - 1] && size[bin] >= size[bin + 1] && size[bin] > loudest * 0.002 {
            // Where between the bins the peak really is.
            let a = log(size[bin - 1] + 1e-12), b = log(size[bin] + 1e-12), c = log(size[bin + 1] + 1e-12)
            let offset = min(0.5, max(-0.5, 0.5 * (a - c) / (a - 2 * b + c - 1e-12)))
            let pitch = 69 + 12 * log2((Double(bin) + offset) * rate / n / 440)
            tuneX += size[bin] * cos(2 * Double.pi * pitch)
            tuneY += size[bin] * sin(2 * Double.pi * pitch)
            // A note stands out from what is around it; a drum does not.
            let reach = max(6, bin / 10)
            let from = max(0, bin - reach), to = min(size.count, bin + reach + 1)
            let around = (running[to] - running[from]) / Double(to - from)
            peaks.append((pitch, size[bin].squareRoot() * log(max(1, size[bin] / around))))
        }
        let tuning = atan2(tuneY, tuneX) / (2 * Double.pi)
        var out = [Double](repeating: 0, count: noteCount)
        for peak in peaks {
            let nearest = (peak.pitch - tuning).rounded()
            let index = Int(nearest) - firstNote
            guard index >= 0, index < noteCount else { continue }
            let fit = cos(Double.pi * (peak.pitch - tuning - nearest))
            out[index] = max(out[index], peak.weight * fit * fit)
        }
        let length = out.reduce(0) { $0 + $1 * $1 }.squareRoot() + 1e-9
        return out.map { Float($0 / length) }
    }

    private mutating func decide() {
        // Major and minor keys with the same notes need the same move, so they are weighed together.
        let scales = (0..<12).map { chances[$0] + chances[12 + ($0 + 9) % 12] }
        func named(_ scale: Int) -> SongKey {
            let relative = (scale + 9) % 12
            return chances[scale] >= chances[12 + relative]
                ? SongKey(tonic: scale, minor: false, heardBy: Self.version)
                : SongKey(tonic: relative, minor: true, heardBy: Self.version)
        }
        let order = (0..<12).sorted { scales[$0] > scales[$1] }
        defer {
            confidence = key.map { scales[$0.scale] } ?? 0
            others = order.filter { $0 != key?.scale }.prefix(3).map(named)
        }
        let best = order[0]
        guard let current = key else {
            if KeyPolicy.answers(chance: scales[best], after: seconds) { key = named(best) }
            return
        }
        guard best != current.scale else {
            rival = (-1, 0)
            // The same notes, but now it sounds more like the other of the two keys that have them.
            if !hinted { key = named(best) }
            return
        }
        rival = rival.scale == best ? (best, rival.times + 1) : (best, 1)
        if KeyPolicy.changes(to: scales[best], from: scales[current.scale], times: rival.times, after: seconds, hinted: hinted) {
            key = named(best)
            hinted = false
            rival = (-1, 0)
        }
    }
}
