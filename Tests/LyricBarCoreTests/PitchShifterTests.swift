// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class PitchShifterTests: XCTestCase {
    private let rate = 48_000.0

    /// How much of the frequency `f` is in `x`, with a Hann window so the nearby notes do not leak in.
    private func magnitude(_ x: ArraySlice<Double>, at f: Double) -> Double {
        let n = x.count
        var re = 0.0, im = 0.0
        for (i, v) in x.enumerated() {
            let window = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))
            let angle = 2 * Double.pi * f * Double(i) / rate
            re += v * window * cos(angle)
            im -= v * window * sin(angle)
        }
        return (re * re + im * im).squareRoot()
    }

    /// A 440 Hz sine, `seconds` long, through the shifter in small steps like the audio thread's.
    private func shifted(by semitones: Double, seconds: Double = 1.5) -> [Double] {
        let shifter = PitchShifter(sampleRate: rate, ease: 0.5)
        var settings = AudioEffectSettings()
        settings.pitchOn = true
        settings.pitchSemitones = semitones
        shifter.apply(settings)
        var out: [Double] = []
        let frames = Int(seconds * rate)
        var i = 0
        while i < frames {
            let count = min(32, frames - i)
            shifter.step(chunk: count)
            for j in 0..<count {
                var l = 0.5 * sin(2 * Double.pi * 440 * Double(i + j) / rate)
                var r = l
                shifter.process(&l, &r)
                out.append(l)
            }
            i += count
        }
        return out
    }

    /// The strongest part of the sound within `spread` of `f` (the two heads' cross-fade moves the peak a few hertz).
    private func peak(_ x: ArraySlice<Double>, near f: Double, spread: Double) -> Double {
        var best = 0.0
        var at = f * (1 - spread)
        while at <= f * (1 + spread) {
            best = max(best, magnitude(x, at: at))
            at += 1
        }
        return best
    }

    private func assertHeard(_ semitones: Double, as expected: Double, file: StaticString = #filePath, line: UInt = #line) {
        let out = shifted(by: semitones)
        let tail = out[(out.count - 24_000)...]
        let wanted = peak(tail, near: expected, spread: 0.03)
        let original = magnitude(tail, at: 440)
        XCTAssertGreaterThan(wanted, original * 4, "\(semitones) semitones should be heard at \(expected) Hz, not 440", file: file, line: line)
        // The notes a semitone either side are much quieter: it is this note, not its neighbours.
        let up = peak(tail, near: expected * pow(2, 1.0 / 12), spread: 0.008)
        let down = peak(tail, near: expected / pow(2, 1.0 / 12), spread: 0.008)
        XCTAssertGreaterThan(wanted, up * 3, file: file, line: line)
        XCTAssertGreaterThan(wanted, down * 3, file: file, line: line)
    }

    func testDownTwoSemitonesIsE_to_D() {
        // 440 Hz (A) a whole tone down is G, 392 Hz.
        assertHeard(-2, as: 440 * pow(2, -2.0 / 12))
    }

    func testDownAnOctaveHalvesTheFrequency() {
        assertHeard(-12, as: 220)
    }

    func testUpAnOctaveDoublesTheFrequency() {
        assertHeard(12, as: 880)
    }

    func testUpFiveSemitones() {
        assertHeard(5, as: 440 * pow(2, 5.0 / 12))
    }

    func testTheSoundKeepsItsLoudness() {
        let out = shifted(by: -3)
        let tail = out[(out.count - 24_000)...]
        let rms = (tail.reduce(0) { $0 + $1 * $1 } / Double(tail.count)).squareRoot()
        // A 0.5 sine is 0.354 rms; the cross-fade of two heads may dip a little but never vanish or grow.
        XCTAssertGreaterThan(rms, 0.2)
        XCTAssertLessThan(rms, 0.4)
    }

    func testNothingIsDoneWhileItIsOff() {
        let shifter = PitchShifter(sampleRate: rate, ease: 0.5)
        shifter.apply(AudioEffectSettings())
        XCTAssertFalse(shifter.isRunning)
        var tiny = AudioEffectSettings()
        tiny.pitchOn = true
        tiny.pitchSemitones = 0.01
        shifter.apply(tiny)
        XCTAssertFalse(shifter.isRunning, "a hundredth of a semitone cannot be heard and would only add a comb filter")
    }

    func testItFadesOutAfterBeingSwitchedOff() {
        let shifter = PitchShifter(sampleRate: rate, ease: 0.5)
        var on = AudioEffectSettings()
        on.pitchOn = true
        shifter.apply(on)
        shifter.step(chunk: 32)
        XCTAssertTrue(shifter.isRunning)
        shifter.apply(AudioEffectSettings())
        XCTAssertTrue(shifter.isRunning, "it fades out, so switching it off is not a click")
        for _ in 0..<400 { shifter.step(chunk: 32) }
        XCTAssertFalse(shifter.isRunning)
    }

    // MARK: Through the whole processor

    func testThePitchControlWorksThroughTheProcessor() {
        let processor = AudioEffectsProcessor(sampleRate: rate)
        var settings = AudioEffectSettings()
        settings.pitchOn = true
        settings.pitchSemitones = -2
        settings.keepVolume = false
        processor.configure(settings)
        let frames = 512
        var buffer = [Float](repeating: 0, count: frames * 2)
        var left: [Double] = []
        var at = 0
        while left.count < Int(1.5 * rate) {
            for f in 0..<frames {
                let v = Float(0.5 * sin(2 * Double.pi * 440 * Double(at + f) / rate))
                buffer[f * 2] = v
                buffer[f * 2 + 1] = v
            }
            buffer.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frames: frames, channels: 2) }
            for f in 0..<frames { left.append(Double(buffer[f * 2])) }
            at += frames
        }
        let tail = left[(left.count - 24_000)...]
        XCTAssertGreaterThan(peak(tail, near: 440 * pow(2, -2.0 / 12), spread: 0.03), magnitude(tail, at: 440) * 4)
    }

    func testAnOldSettingsFileHasNoPitchAndKeepsWorking() throws {
        let old = #"{"equalizerOn":true,"gains":[1,0,0,0,0,0,0,0,0,0],"reverbOn":true}"#
        let settings = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(old.utf8))
        XCTAssertFalse(settings.pitchOn)
        XCTAssertEqual(settings.pitchSemitones, -2)
        XCTAssertTrue(settings.equalizerOn)
    }

    func testPitchIsHeldToAnOctaveEitherWay() {
        var s = AudioEffectSettings()
        s.pitchSemitones = 40
        XCTAssertEqual(s.clamped().pitchSemitones, 12)
        s.pitchSemitones = -40
        XCTAssertEqual(s.clamped().pitchSemitones, -12)
        s.pitchSemitones = .nan
        XCTAssertEqual(s.clamped().pitchSemitones, -2)
    }

    func testPitchCountsAsAnEffect() {
        var s = AudioEffectSettings()
        XCTAssertFalse(s.isOn)
        s.pitchOn = true
        XCTAssertTrue(s.isOn)
        XCTAssertTrue(s.isActive)
        s.pitchSemitones = 0
        XCTAssertTrue(s.isOn)
        XCTAssertFalse(s.isActive)
        s.switchAllOff()
        XCTAssertFalse(s.pitchOn)
    }

    // MARK: Keys

    func testEBecomesDWhenDroppedTwo() {
        let e = MusicalKey.names.firstIndex(of: "E")!
        XCTAssertEqual(MusicalKey.name(e, shiftedBy: -2), "D")
        XCTAssertEqual(MusicalKey.name(0, shiftedBy: -1), "B")
        XCTAssertEqual(MusicalKey.name(11, shiftedBy: 1), "C")
    }

    func testTheSmallestMoveBetweenTwoKeys() {
        let e = MusicalKey.names.firstIndex(of: "E")!
        let d = MusicalKey.names.firstIndex(of: "D")!
        XCTAssertEqual(MusicalKey.semitones(from: e, to: d), -2)
        XCTAssertEqual(MusicalKey.semitones(from: d, to: e), 2)
        XCTAssertEqual(MusicalKey.semitones(from: 0, to: 7), -5)
        XCTAssertEqual(MusicalKey.semitones(from: 0, to: 5), 5)
        XCTAssertEqual(MusicalKey.semitones(from: 0, to: 6), -6)
        XCTAssertEqual(MusicalKey.semitones(from: 3, to: 3), 0)
    }

    func testTheSignedLabel() {
        XCTAssertEqual(MusicalKey.signed(-2), "−2")
        XCTAssertEqual(MusicalKey.signed(3), "+3")
        XCTAssertEqual(MusicalKey.signed(0), "0")
    }

    func testTheExamplesLine() {
        XCTAssertTrue(MusicalKey.examples(shiftedBy: -2).contains("E → D"))
    }
}
