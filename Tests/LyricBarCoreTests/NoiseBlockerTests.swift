// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class NoiseBlockerTests: XCTestCase {
    private let rate = 48_000.0

    /// A 440 Hz tone that changes loudness: (seconds, amplitude) one after another.
    private func tone(_ parts: [(Double, Double)]) -> [Float] {
        var out: [Float] = []
        var i = 0
        for (seconds, amplitude) in parts {
            for _ in 0..<Int(seconds * rate) {
                let v = Float(amplitude * sin(2 * Double.pi * 440 * Double(i) / rate))
                out.append(v)
                out.append(v)
                i += 1
            }
        }
        return out
    }

    private func run(_ processor: AudioEffectsProcessor, _ input: [Float]) -> [Float] {
        var data = input
        let frames = data.count / 2
        data.withUnsafeMutableBufferPointer { buffer in
            var done = 0
            while done < frames {
                let n = min(512, frames - done)
                processor.process(buffer.baseAddress! + done * 2, frames: n, channels: 2)
                done += n
            }
        }
        return data
    }

    private func db(_ data: [Float], channel: Int = 0, _ from: Double, _ to: Double) -> Double {
        var sum = 0.0
        let a = Int(from * rate), b = Int(to * rate)
        for i in a..<b { sum += Double(data[i * 2 + channel]) * Double(data[i * 2 + channel]) }
        return 10 * log10(max(sum / Double(b - a), 1e-20))
    }

    private func settings(lift: Double, _ sound: BackgroundSound = .off, level: Double = 0.5) -> AudioEffectSettings {
        var s = AudioEffectSettings()
        s.blockNoiseOn = true
        s.quietLift = lift
        s.background = sound
        s.backgroundLevel = level
        s.keepVolume = false
        return s
    }

    private func processed(_ s: AudioEffectSettings, _ input: [Float]) -> [Float] {
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        return run(p, input)
    }

    func testQuietPartsAreLiftedAndLoudPartsLeftAlone() {
        let input = tone([(3, 0.4), (3, 0.04)])
        let out = processed(settings(lift: 1), input)
        XCTAssertEqual(db(out, 1.5, 2.8), db(input, 1.5, 2.8), accuracy: 0.3)
        let raised = db(out, 4.5, 5.8) - db(input, 4.5, 5.8)
        XCTAssertGreaterThan(raised, 6)
        XCTAssertLessThan(raised, NoiseBlocker.maxLiftDB + 0.1)
    }

    func testItDoesTheSameWhateverThePlayersVolumeIs() {
        func raised(_ volume: Double) -> Double {
            let input = tone([(3, 0.4 * volume), (3, 0.06 * volume)])
            return db(processed(settings(lift: 1), input), 4.5, 5.8) - db(input, 4.5, 5.8)
        }
        XCTAssertEqual(raised(1), raised(0.2), accuracy: 0.5)
    }

    func testTheSliderSetsHowFar() {
        let input = tone([(3, 0.4), (3, 0.04)])
        let quiet = db(input, 4.5, 5.8)
        let half = db(processed(settings(lift: 0.5), input), 4.5, 5.8) - quiet
        let full = db(processed(settings(lift: 1), input), 4.5, 5.8) - quiet
        XCTAssertEqual(half, full / 2, accuracy: 0.4)
    }

    func testSilenceStaysSilent() {
        let out = processed(settings(lift: 1), tone([(1, 0.4), (2, 0)]))
        XCTAssertLessThan(db(out, 2, 2.9), -150)
    }

    func testNearSilenceIsNotRaised() {
        XCTAssertEqual(NoiseBlocker.boost(level: -75, reference: -20), 0)
        XCTAssertEqual(NoiseBlocker.boost(level: -20, reference: -20), 0)
        XCTAssertGreaterThan(NoiseBlocker.boost(level: -40, reference: -20), 8)
        for level in stride(from: -100.0, through: 0, by: 1) {
            let b = NoiseBlocker.boost(level: level, reference: -15)
            XCTAssertTrue((0...NoiseBlocker.maxLiftDB).contains(b))
        }
    }

    func testEachSoundPlaysByItselfAtTheLoudnessSet() {
        // Deep sounds are played louder, to seem as loud.
        for (sound, wanted) in [(BackgroundSound.brown, -30.0), (.pink, -33), (.rain, -35)] {
            let out = processed(settings(lift: 0, sound, level: 0.5), tone([(6, 0)]))
            XCTAssertEqual(db(out, 1, 5.9), wanted, accuracy: 1.5, "\(sound)")
            XCTAssertEqual(db(out, channel: 1, 1, 5.9), wanted, accuracy: 1.5, "\(sound)")
            // The two ears hear different noise, so it surrounds rather than sitting in the middle.
            var both = 0.0, l = 0.0, r = 0.0
            for i in 48_000..<280_000 {
                let a = Double(out[i * 2]), b = Double(out[i * 2 + 1])
                both += a * b; l += a * a; r += b * b
            }
            XCTAssertLessThan(abs(both / (l * r).squareRoot()), 0.1, "\(sound)")
        }
    }

    func testTheSoundsDiffer() {
        // Share of the sound that is in the treble, by how much it changes from one sample to the next.
        func brightness(_ sound: BackgroundSound) -> Double {
            let out = processed(settings(lift: 0, sound), tone([(3, 0)]))
            var change = 0.0, all = 0.0
            for i in 48_000..<140_000 {
                let v = Double(out[i * 2]), before = Double(out[i * 2 - 2])
                change += (v - before) * (v - before)
                all += v * v
            }
            return change / all
        }
        XCTAssertLessThan(brightness(.brown) * 3, brightness(.pink))
        XCTAssertLessThan(brightness(.pink), brightness(.rain) * 1.5)
        XCTAssertGreaterThan(brightness(.rain), brightness(.brown) * 3)
    }

    func testItComesInAndGoesOutSoftlyAndThenNothingIsLeft() {
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(settings(lift: 0, .pink, level: 1))
        let start = run(p, tone([(1, 0)]))
        XCTAssertLessThan(db(start, 0, 0.02), db(start, 0.6, 1) - 12)
        p.configure(AudioEffectSettings())
        let end = run(p, tone([(1, 0)]))
        XCTAssertGreaterThan(db(end, 0, 0.05), -40)
        XCTAssertTrue(end[(end.count - 9_600)...].allSatisfy { $0 == 0 })
        // And music passes untouched again.
        let music = tone([(0.2, 0.3)])
        XCTAssertEqual(run(p, music), music)
    }

    func testItNeverPassesFullScaleOverLoudMusic() {
        let out = processed(settings(lift: 1, .rain, level: 1), tone([(1, 0.02), (2, 1), (1, 0.05), (1, 1)]))
        XCTAssertLessThanOrEqual(out.map(abs).max() ?? 0, 1)
    }

    func testTheVolumeMatchDoesNotCountTheBackgroundSound() {
        var s = settings(lift: 0, .brown, level: 1)
        s.keepVolume = true
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        _ = run(p, tone([(5, 0.05)]))
        XCTAssertEqual(p.matchDB, 0, accuracy: 0.05)
    }

    func testSettingsAreReadHeldAndSwitchedOff() throws {
        let old = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"reverbOn":true}"#.utf8))
        XCTAssertFalse(old.blockNoiseOn)
        XCTAssertEqual(old.background, .brown)
        // Switched off in 0.7.56 with nothing underneath: the next time it is switched on something plays.
        let before = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"blockNoiseOn":false,"background":"off","backgroundLevel":0.4}"#.utf8))
        XCTAssertEqual(before.background, .brown)
        // In use, or switched off since: left as it is.
        let inUse = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"blockNoiseOn":true,"background":"off"}"#.utf8))
        XCTAssertEqual(inUse.background, .off)
        var none = AudioEffectSettings()
        none.background = .off
        XCTAssertEqual(try JSONDecoder().decode(AudioEffectSettings.self, from: JSONEncoder().encode(none)).background, .off)
        let newer = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"blockNoiseOn":true,"background":"thunder","quietLift":9}"#.utf8))
        XCTAssertEqual(newer.background, .off)
        XCTAssertEqual(newer.quietLift, 1)
        let rain = settings(lift: 0.3, .rain)
        XCTAssertEqual(try JSONDecoder().decode(AudioEffectSettings.self, from: JSONEncoder().encode(rain)), rain)
        var s = settings(lift: 0)
        XCTAssertTrue(s.isOn)
        XCTAssertFalse(s.isActive)
        s.background = .brown
        XCTAssertTrue(s.isActive)
        s.switchAllOff()
        XCTAssertFalse(s.isOn)
    }
}
