// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class SpectrumAnalyzerTests: XCTestCase {
    private func sine(_ frequency: Double, rate: Double = 48_000, count: Int = 4096, amplitude: Float = 0.5) -> [Float] {
        (0..<count).map { amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / rate)) }
    }

    /// Runs a few readings so the smoothing has settled.
    private func settled(_ analyzer: inout SpectrumAnalyzer, _ samples: [Float]) -> [Float] {
        var bars: [Float] = []
        for _ in 0..<12 { bars = analyzer.analyze(samples) }
        return bars
    }

    func testSilenceGivesFlatBars() {
        var analyzer = SpectrumAnalyzer(bandCount: 24)
        let bars = settled(&analyzer, [Float](repeating: 0, count: 2048))
        XCTAssertEqual(bars.count, 24)
        XCTAssertTrue(bars.allSatisfy { $0 < 0.01 }, "\(bars)")
    }

    func testAToneLightsTheBarThatHoldsItsPitch() {
        for (frequency, rate) in [(200.0, 48_000.0), (1_000.0, 48_000.0), (5_000.0, 44_100.0)] {
            var analyzer = SpectrumAnalyzer(bandCount: 32, sampleRate: rate)
            let bars = settled(&analyzer, sine(frequency, rate: rate))
            let tallest = bars.firstIndex(of: bars.max()!)!
            let expected = analyzer.band(forFrequency: frequency)
            XCTAssertLessThanOrEqual(abs(tallest - expected), 1, "\(frequency) Hz lit bar \(tallest), expected about \(expected)")
            XCTAssertGreaterThan(bars[tallest], 0.5)
            // The bars a long way from it stay low.
            let far = bars[(tallest + 16) % 32]
            XCTAssertLessThan(far, 0.35, "\(frequency) Hz: a far bar is \(far)")
        }
    }

    func testBarsRiseFastAndFallSlowly() {
        var analyzer = SpectrumAnalyzer(bandCount: 16)
        let loud = sine(1_000)
        let first = analyzer.analyze(loud).max()!
        XCTAssertGreaterThan(first, 0.3, "a loud tone should show at once")
        let quiet = [Float](repeating: 0, count: 2048)
        let after = analyzer.analyze(quiet).max()!
        XCTAssertGreaterThan(after, first * 0.5, "bars should not drop to nothing in one reading")
        var heights = after
        for _ in 0..<80 { heights = analyzer.analyze(quiet).max()! }
        XCTAssertLessThan(heights, 0.05)
    }

    func testSettleSinksTheBars() {
        var analyzer = SpectrumAnalyzer(bandCount: 16)
        _ = settled(&analyzer, sine(800))
        var bars = analyzer.settle()
        for _ in 0..<60 { bars = analyzer.settle() }
        XCTAssertTrue(bars.allSatisfy { $0 < 0.01 })
    }

    func testAnyAmountOfSoundIsAccepted() {
        var analyzer = SpectrumAnalyzer()
        XCTAssertEqual(analyzer.analyze([]).count, 32)
        XCTAssertEqual(analyzer.analyze([0.1, 0.2, 0.3]).count, 32)
        XCTAssertEqual(analyzer.analyze(sine(440, count: 100_000)).count, 32)
        XCTAssertEqual(SpectrumAnalyzer(bandCount: 1).bandCount, 4)
    }

    func testAnimatedBarsStayInRangeAndGoQuietWhenPaused() {
        for t in stride(from: 0.0, to: 60.0, by: 0.37) {
            let bars = SpectrumAnalyzer.animated(time: t, playing: true, bandCount: 20)
            XCTAssertEqual(bars.count, 20)
            XCTAssertTrue(bars.allSatisfy { $0 >= 0 && $0 <= 1 }, "\(bars)")
        }
        let paused = SpectrumAnalyzer.animated(time: 5, playing: false, bandCount: 20)
        XCTAssertTrue(paused.allSatisfy { $0 < 0.1 })
        let a = SpectrumAnalyzer.animated(time: 1, playing: true)
        let b = SpectrumAnalyzer.animated(time: 1.4, playing: true)
        XCTAssertNotEqual(a, b)
    }

    func testTheFFTFindsATonesBin() {
        let n = SpectrumAnalyzer.window
        var re = (0..<n).map { Float(sin(2 * Double.pi * 64 * Double($0) / Double(n))) }
        var im = [Float](repeating: 0, count: n)
        SpectrumAnalyzer.fft(&re, &im)
        let magnitudes = (0..<n / 2).map { (re[$0] * re[$0] + im[$0] * im[$0]).squareRoot() }
        XCTAssertEqual(magnitudes.firstIndex(of: magnitudes.max()!), 64)
        XCTAssertEqual(magnitudes[64], Float(n) / 2, accuracy: 1)
    }
}
