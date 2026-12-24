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

    public init(tonic: Int, minor: Bool, byHand: Bool = false) {
        self.tonic = ((tonic % 12) + 12) % 12
        self.minor = minor
        self.byHand = byHand
    }

    /// The major key with the same notes: the key itself, or for A minor, C.
    public var scale: Int { minor ? (tonic + 3) % 12 : tonic }

    public func shifted(by semitones: Int) -> SongKey {
        SongKey(tonic: tonic + semitones, minor: minor, byHand: byHand)
    }

    /// The smallest move that gives the song the notes of the major key `target`. A minor song stays minor,
    /// in the minor key with those notes: moving a song up or down cannot make it major.
    public func semitones(toMajor target: Int) -> Int {
        MusicalKey.semitones(from: scale, to: target)
    }
}

/// Works out the key of a song from its sound.
///
/// Every third of a second it finds the notes sounding (peaks of a long spectrum, each also counted a little
/// for the lower notes it could be an overtone of, after allowing for a recording that is tuned a bit sharp or
/// flat), adds them up over the song, and compares the total with how often each note is used in each key.
///
/// Tried on 606 pop songs from the POP909 set, played by a synthesizer with drums and up to a quarter of a
/// semitone out of tune: the first answer, usually after 9 seconds, had the right notes for 92 to 94 in a
/// hundred, and the one after a minute for 96. Real recordings with singing may do less well.
public struct KeyFinder: Sendable {
    static let window = 8192
    static let hop = 4096
    /// The spectrum is taken at about 12 kHz: the notes that tell the key are all well below 6 kHz.
    static let workingRate = 12_000.0
    private static let lowest = 60.0
    private static let highest = 1_500.0
    /// An answer is given when it stands out this much, or after `latest` seconds whatever it does.
    private static let clear = 0.15
    private static let earliest = 8.0
    private static let latest = 30.0
    /// The answer is looked at once more here, and then it stands.
    private static let final = 60.0
    private static let clearEnoughToChange = 0.08

    public let sampleRate: Double
    /// The answer so far.
    public private(set) var key: SongKey?
    /// Whether it has heard all it needs.
    public private(set) var isDone = false
    /// Seconds of music heard (silence not counted).
    public private(set) var seconds = 0.0

    private let factor: Int
    private let rate: Double
    private let hann: [Float]
    private var partial: Float = 0
    private var partialCount = 0
    private var buffer: [Float] = []
    private var notes = [Double](repeating: 0, count: 12)
    private var tuneX = 0.0
    private var tuneY = 0.0

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        factor = max(1, Int((sampleRate / Self.workingRate).rounded()))
        rate = sampleRate / Double(factor)
        let n = Self.window
        hann = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
        buffer.reserveCapacity(n * 2)
    }

    /// Takes the next stretch of the song, mixed to one channel.
    public mutating func add(_ samples: [Float]) {
        guard !isDone else { return }
        for sample in samples {
            partial += sample
            partialCount += 1
            if partialCount == factor {
                buffer.append(partial / Float(factor))
                partial = 0
                partialCount = 0
            }
        }
        var start = 0
        while !isDone, buffer.count - start >= Self.window {
            analyze(from: start)
            start += Self.hop
        }
        if start > 0 { buffer.removeFirst(min(start, buffer.count)) }
    }

    private mutating func analyze(from start: Int) {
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

        let low = max(2, Int(Self.lowest * Double(n) / rate))
        let high = min(n / 2 - 2, Int(Self.highest * Double(n) / rate))
        var size = [Double](repeating: 0, count: high + 2)
        var loudest = 0.0
        for bin in (low - 1)...(high + 1) {
            size[bin] = Double(re[bin] * re[bin] + im[bin] * im[bin]).squareRoot()
            if bin >= low, bin < high { loudest = max(loudest, size[bin]) }
        }
        guard loudest > 0 else { return }

        var peaks: [(pitch: Double, weight: Double)] = []
        for bin in low..<high where size[bin] > size[bin - 1] && size[bin] >= size[bin + 1] && size[bin] > loudest * 0.01 {
            // Where between the bins the peak really is.
            let a = log(size[bin - 1] + 1e-12), b = log(size[bin] + 1e-12), c = log(size[bin + 1] + 1e-12)
            let bend = a - 2 * b + c
            let offset = abs(bend) > 1e-12 ? 0.5 * (a - c) / bend : 0
            let frequency = (Double(bin) + offset) * rate / Double(n)
            peaks.append((69 + 12 * log2(frequency / 440), size[bin]))
        }
        for peak in peaks {
            tuneX += peak.weight * cos(2 * Double.pi * peak.pitch)
            tuneY += peak.weight * sin(2 * Double.pi * peak.pitch)
        }
        let tuning = atan2(tuneY, tuneX) / (2 * Double.pi)

        var now = [Double](repeating: 0, count: 12)
        for peak in peaks {
            var share = 1.0
            for harmonic in 1...4 {
                let pitch = peak.pitch - 12 * log2(Double(harmonic)) - tuning
                let nearest = pitch.rounded()
                let fit = cos(Double.pi * (pitch - nearest))
                now[((Int(nearest) % 12) + 12) % 12] += peak.weight * share * fit * fit
                share *= 0.6
            }
        }
        // Every stretch counts the same, however loud it is.
        let most = now.max() ?? 0
        guard most > 0 else { return }
        for i in 0..<12 { notes[i] += now[i] / most }
        seconds += Double(seconds == 0 ? n : Self.hop) / rate
        decide()
    }

    private mutating func decide() {
        guard seconds >= Self.earliest else { return }
        let (best, margin) = Self.match(notes)
        if let current = key {
            guard seconds >= Self.final else { return }
            if best.scale != current.scale, margin >= Self.clearEnoughToChange { key = best }
            isDone = true
        } else if margin >= Self.clear || seconds >= Self.latest {
            key = best
        }
    }

    /// How much each of the twelve notes, from the home note up, is used in major and in minor songs.
    private static let majorUse = [5, 0.6, 3.6, 0.6, 4.4, 3.2, 0.7, 4.8, 0.7, 3.9, 1.0, 2.6]
    private static let minorUse = [5, 0.6, 3.4, 4.4, 0.6, 3.4, 0.6, 4.6, 3.2, 0.8, 3.6, 1.0]

    /// The key that fits best, and how far ahead it is of the best one with different notes.
    static func match(_ notes: [Double]) -> (key: SongKey, margin: Double) {
        var byScale = [(score: Double, key: SongKey)]()
        for scale in 0..<12 {
            let relative = (scale + 9) % 12
            let major = likeness(notes, majorUse, scale)
            let minor = likeness(notes, minorUse, relative)
            byScale.append((score: max(major, minor), key: major >= minor ? SongKey(tonic: scale, minor: false) : SongKey(tonic: relative, minor: true)))
        }
        byScale.sort { $0.score > $1.score }
        return (byScale[0].key, byScale[0].score - byScale[1].score)
    }

    /// The correlation between the notes heard and a key's, from -1 to 1.
    private static func likeness(_ notes: [Double], _ use: [Double], _ tonic: Int) -> Double {
        let meanA = notes.reduce(0, +) / 12, meanB = use.reduce(0, +) / 12
        var ab = 0.0, aa = 0.0, bb = 0.0
        for i in 0..<12 {
            let a = notes[(tonic + i) % 12] - meanA, b = use[i] - meanB
            ab += a * b
            aa += a * a
            bb += b * b
        }
        return aa > 0 ? ab / (aa * bb).squareRoot() : 0
    }
}
