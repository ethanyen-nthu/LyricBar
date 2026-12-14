// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// How loud the sound is before and after the effects, over a few seconds of music, so the Sound
/// page and the diagnostics can say how much quieter (or louder) the effects make it, in numbers.
public struct LevelMeter: Sendable {
    public struct Reading: Equatable, Sendable {
        /// Average level before and after the effects, in decibels below full scale (RMS).
        public var inputDB: Double
        public var outputDB: Double
        /// The loudest single sample before and after, in decibels below full scale.
        public var inputPeakDB: Double
        public var outputPeakDB: Double

        public init(inputDB: Double, outputDB: Double, inputPeakDB: Double, outputPeakDB: Double) {
            self.inputDB = inputDB
            self.outputDB = outputDB
            self.inputPeakDB = inputPeakDB
            self.outputPeakDB = outputPeakDB
        }

        /// How much louder (positive) or quieter (negative) the effects make the music on average.
        public var change: Double { outputDB - inputDB }
    }

    private var inSquares = 0.0
    private var outSquares = 0.0
    private var inPeak = 0.0
    private var outPeak = 0.0
    private(set) var samples = 0

    public init() {}

    /// The sum of squares and the biggest absolute value of `count` samples.
    public static func measure(_ data: UnsafePointer<Float>, count: Int) -> (squares: Double, peak: Double) {
        var squares = 0.0
        var peak = 0.0
        for i in 0..<max(count, 0) {
            let v = Double(data[i])
            squares += v * v
            peak = max(peak, abs(v))
        }
        return (squares, peak)
    }

    public mutating func add(input: (squares: Double, peak: Double), output: (squares: Double, peak: Double), samples count: Int) {
        guard count > 0 else { return }
        inSquares += input.squares
        outSquares += output.squares
        inPeak = max(inPeak, input.peak)
        outPeak = max(outPeak, output.peak)
        samples += count
    }

    /// What has been heard since the last `reset`, or nil before there is enough to say anything:
    /// silence has no level.
    public func reading(minimumSamples: Int = 1) -> Reading? {
        guard samples >= minimumSamples, inSquares > 1e-12, outSquares > 0 else { return nil }
        func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-9)) }
        let n = Double(samples)
        return Reading(
            inputDB: db((inSquares / n).squareRoot()),
            outputDB: db((outSquares / n).squareRoot()),
            inputPeakDB: db(inPeak),
            outputPeakDB: db(outPeak)
        )
    }

    public mutating func reset() { self = LevelMeter() }
}
