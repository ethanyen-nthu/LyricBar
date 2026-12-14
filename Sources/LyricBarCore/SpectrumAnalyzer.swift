// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Turns a short stretch of sound into the heights of a row of bars, low notes on the left. Pure
/// arithmetic, so it can be tested without a sound card: the app feeds it what it hears.
public struct SpectrumAnalyzer: Sendable {
    public let bandCount: Int
    public let sampleRate: Double
    /// How many samples one reading looks at. A power of two.
    public static let window = 1024
    public static let lowest = 45.0
    public static let highest = 15_000.0

    private var smoothed: [Float]
    private let hann: [Float]
    private let edges: [Int]

    public init(bandCount: Int = 32, sampleRate: Double = 48_000) {
        self.bandCount = max(4, bandCount)
        self.sampleRate = max(8_000, sampleRate)
        smoothed = Array(repeating: 0, count: max(4, bandCount))
        hann = (0..<Self.window).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(Self.window - 1))) }
        // The first FFT bin of each band, spaced evenly on a musical (logarithmic) scale.
        let binWidth = max(8_000, sampleRate) / Double(Self.window)
        let count = max(4, bandCount)
        var out: [Int] = []
        for i in 0...count {
            let f = Self.lowest * pow(Self.highest / Self.lowest, Double(i) / Double(count))
            out.append(min(max(Int((f / binWidth).rounded()), 1), Self.window / 2 - 1))
        }
        // Every band gets at least one bin of its own.
        for i in 1..<out.count where out[i] <= out[i - 1] { out[i] = min(out[i - 1] + 1, Self.window / 2 - 1) }
        edges = out
    }

    /// The bars for the latest samples (mono, any length; the last `window` are used), each 0 to 1.
    /// Bars rise fast and fall slowly, as on a hi-fi.
    public mutating func analyze(_ samples: [Float]) -> [Float] {
        let n = Self.window
        var re = [Float](repeating: 0, count: n)
        var im = [Float](repeating: 0, count: n)
        let take = min(samples.count, n)
        if take > 0 {
            let start = samples.count - take
            for i in 0..<take { re[n - take + i] = samples[start + i] * hann[n - take + i] }
        }
        Self.fft(&re, &im)

        var heights = [Float](repeating: 0, count: bandCount)
        for band in 0..<bandCount {
            let lo = edges[band]
            let hi = max(edges[band + 1], lo + 1)
            var peak: Float = 0
            for bin in lo..<min(hi, n / 2) {
                let magnitude = (re[bin] * re[bin] + im[bin] * im[bin]).squareRoot() / Float(n / 4)
                peak = max(peak, magnitude)
            }
            // Decibels, with -66 dB as the floor, so quiet passages still move.
            let db = 20 * log10(max(peak, 1e-6))
            heights[band] = min(max((db + 66) / 60, 0), 1)
        }
        for i in 0..<bandCount {
            let rise: Float = 0.65, fall: Float = 0.12
            smoothed[i] = heights[i] > smoothed[i]
                ? smoothed[i] + (heights[i] - smoothed[i]) * rise
                : smoothed[i] + (heights[i] - smoothed[i]) * fall
        }
        return smoothed
    }

    /// The bar a pitch shows up in.
    public func band(forFrequency frequency: Double) -> Int {
        let bin = Int((frequency / (sampleRate / Double(Self.window))).rounded())
        var found = 0
        for band in 0..<bandCount where edges[band] <= bin { found = band }
        return found
    }

    /// Lets the bars sink to nothing, for when the sound stops.
    public mutating func settle() -> [Float] {
        for i in 0..<bandCount { smoothed[i] *= 0.86 }
        return smoothed
    }

    /// Bars that move while a song plays but do not follow the sound: slow swells at different speeds
    /// for each bar, a bigger swell towards the low end. For when the real sound cannot be heard.
    public static func animated(time: Double, playing: Bool, bandCount: Int = 32) -> [Float] {
        guard playing else { return Array(repeating: 0.04, count: max(4, bandCount)) }
        let count = max(4, bandCount)
        return (0..<count).map { i in
            let x = Double(i)
            let slow = 0.5 + 0.5 * sin(time * (1.7 + x * 0.131) + x * 1.9)
            let quick = 0.5 + 0.5 * sin(time * (4.1 + x * 0.217) + x * 0.7)
            let tilt = 1 - 0.55 * x / Double(count)
            return Float(min(max(0.08 + tilt * (0.62 * slow + 0.3 * quick * slow), 0), 1))
        }
    }

    /// An in-place radix-2 FFT; `re.count` and `im.count` are the same power of two.
    static func fft(_ re: inout [Float], _ im: inout [Float]) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { re.swapAt(i, j); im.swapAt(i, j) }
        }
        var length = 2
        while length <= n {
            let angle = -2 * Float.pi / Float(length)
            let wr = cos(angle), wi = sin(angle)
            var start = 0
            while start < n {
                var cr: Float = 1, ci: Float = 0
                for k in 0..<length / 2 {
                    let a = start + k, b = a + length / 2
                    let tr = re[b] * cr - im[b] * ci
                    let ti = re[b] * ci + im[b] * cr
                    re[b] = re[a] - tr; im[b] = im[a] - ti
                    re[a] += tr; im[a] += ti
                    let next = cr * wr - ci * wi
                    ci = cr * wi + ci * wr
                    cr = next
                }
                start += length
            }
            length <<= 1
        }
    }
}
