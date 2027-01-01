// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import XCTest
@testable import LyricBarCore

final class AudioEffectsTests: XCTestCase {
    private let rate = 48_000.0

    private func stereoSine(_ frequency: Double, seconds: Double, amplitude: Float = 0.1) -> [Float] {
        let frames = Int(seconds * rate)
        var out = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let v = amplitude * Float(sin(2 * Double.pi * frequency * Double(i) / rate))
            out[i * 2] = v
            out[i * 2 + 1] = v
        }
        return out
    }

    /// Runs sound through in blocks of 512 frames, as the audio system would.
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

    /// Loudness of one channel from `from` seconds on, once the filters have settled.
    private func rms(_ data: [Float], channel: Int = 0, from: Double = 0.3, to: Double? = nil) -> Double {
        let start = Int(from * rate)
        let end = min(to.map { Int($0 * rate) } ?? Int.max, data.count / 2)
        guard end > start else { return 0 }
        var sum = 0.0
        for i in start..<end { sum += Double(data[i * 2 + channel]) * Double(data[i * 2 + channel]) }
        return (sum / Double(end - start)).squareRoot()
    }

    private func decibels(_ ratio: Double) -> Double { 20 * log10(ratio) }

    /// How much a setting changes a tone, in decibels (the preamp included).
    private func gain(at frequency: Double, _ settings: AudioEffectSettings) -> Double {
        let processor = AudioEffectsProcessor(sampleRate: rate)
        processor.configure(settings)
        let input = stereoSine(frequency, seconds: 1.0)
        let output = run(processor, input)
        return decibels(rms(output) / rms(input))
    }

    func testNothingSetLeavesTheSoundExactlyAsItWas() {
        let input = stereoSine(440, seconds: 0.5)
        let processor = AudioEffectsProcessor(sampleRate: rate)
        processor.configure(AudioEffectSettings())
        XCTAssertEqual(run(processor, input), input)

        // An equalizer that is on but flat changes nothing either: the sound only comes out a
        // millisecond later (the limiter's look-ahead), note for note the same.
        var flat = AudioEffectSettings()
        flat.equalizerOn = true
        let other = AudioEffectsProcessor(sampleRate: rate)
        other.configure(flat)
        let out = run(other, input)
        let late = other.latencyFrames
        XCTAssertGreaterThan(late, 0)
        XCTAssertEqual(Array(out[(late * 2)...]), Array(input[..<(input.count - late * 2)]))
        XCTAssertFalse(flat.isActive)
        XCTAssertTrue(flat.isOn)
    }

    func testABoostRaisesItsBandAboveTheRest() {
        var s = AudioEffectSettings()
        s.equalizerOn = true
        s.gains[5] = 12   // 1 kHz
        let atBand = gain(at: 1_000, s)
        let away = gain(at: 100, s)
        XCTAssertEqual(atBand - away, 12, accuracy: 1.0, "1 kHz is \(atBand) dB, 100 Hz is \(away) dB")
        // Everything is turned down a little to make room for the boost, so loud music stays clean.
        XCTAssertLessThan(s.autoLevel, -3)
        XCTAssertGreaterThan(s.autoLevel, -12)
        XCTAssertEqual(atBand, 12 + s.autoLevel, accuracy: 0.5)
    }

    func testACutLowersItsBand() {
        var s = AudioEffectSettings()
        s.equalizerOn = true
        s.gains[5] = -12
        XCTAssertEqual(gain(at: 1_000, s) - gain(at: 100, s), -12, accuracy: 1.0)
        XCTAssertEqual(s.autoLevel, 0, "a cut needs no making room for")
    }

    func testTheEndBandsAreShelves() {
        var bass = AudioEffectSettings()
        bass.equalizerOn = true
        bass.gains[0] = 9
        // A shelf gives half its boost at its corner and the whole of it far below.
        XCTAssertEqual(gain(at: 31.25, bass) - gain(at: 4_000, bass), 4.5, accuracy: 0.6)
        XCTAssertEqual(gain(at: 15, bass) - gain(at: 4_000, bass), 8.5, accuracy: 0.6)

        var treble = AudioEffectSettings()
        treble.equalizerOn = true
        treble.gains[9] = 9
        XCTAssertEqual(gain(at: 16_000, treble) - gain(at: 200, treble), 4.5, accuracy: 0.6)
        XCTAssertEqual(gain(at: 20_000, treble) - gain(at: 200, treble), 8.5, accuracy: 0.6)
    }

    func testEveryPresetStaysWithinFullScale() {
        for preset in EQPreset.allCases {
            var s = AudioEffectSettings()
            s.equalizerOn = true
            s.gains = preset.gains
            let processor = AudioEffectsProcessor(sampleRate: rate)
            processor.configure(s)
            // Loud, wide-band sound: a loud tone at every band's middle, added up.
            var input = [Float](repeating: 0, count: Int(rate) * 2)
            for f in AudioEffectSettings.frequencies {
                let tone = stereoSine(f, seconds: 1.0, amplitude: 0.09)
                for i in 0..<input.count { input[i] += tone[i] }
            }
            let out = run(processor, input)
            XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) <= 1 }, preset.rawValue)
        }
    }

    func testTheLimiterNeverPassesFullScale() {
        let processor = AudioEffectsProcessor(sampleRate: rate)
        var s = AudioEffectSettings()
        s.eightDOn = true
        processor.configure(s)
        var loud = [Float](repeating: 0, count: 9600)
        for i in 0..<loud.count { loud[i] = i % 2 == 0 ? 3 : -3 }
        let out = run(processor, loud)
        XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
        XCTAssertEqual(AudioEffectsProcessor.limit(0.5), 0.5)
        XCTAssertEqual(AudioEffectsProcessor.limit(-0.5), -0.5)
        XCTAssertLessThanOrEqual(AudioEffectsProcessor.limit(50), 1)
        XCTAssertGreaterThanOrEqual(AudioEffectsProcessor.limit(-50), -1)
        XCTAssertGreaterThan(AudioEffectsProcessor.limit(0.95), 0.9)
    }

    func testEightDCirclesTheListener() {
        var s = AudioEffectSettings()
        s.eightDOn = true
        s.eightDSeconds = 8
        s.eightDRoom = 0
        s.keepVolume = false   // this measures the effect itself, not the give-back
        let processor = AudioEffectsProcessor(sampleRate: rate)
        processor.configure(s)
        let input = stereoSine(300, seconds: 8, amplitude: 0.3)
        let out = run(processor, input)
        // A quarter of the way round (2 s) the sound is at the right, three quarters (6 s) at the left.
        let right = (l: rms(out, channel: 0, from: 1.8, to: 2.2), r: rms(out, channel: 1, from: 1.8, to: 2.2))
        XCTAssertGreaterThan(right.r, right.l * 3, "at the right: left \(right.l), right \(right.r)")
        let left = (l: rms(out, channel: 0, from: 5.8, to: 6.2), r: rms(out, channel: 1, from: 5.8, to: 6.2))
        XCTAssertGreaterThan(left.l, left.r * 3, "at the left: left \(left.l), right \(left.r)")
        // Straight ahead (the start) and straight behind (half way round) it is even between the ears.
        let front = (l: rms(out, channel: 0, from: 0.0, to: 0.08), r: rms(out, channel: 1, from: 0.0, to: 0.08))
        XCTAssertEqual(front.l, front.r, accuracy: front.l * 0.15)
        let back = (l: rms(out, channel: 0, from: 3.92, to: 4.08), r: rms(out, channel: 1, from: 3.92, to: 4.08))
        XCTAssertEqual(back.l, back.r, accuracy: back.l * 0.15)
        XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) < 1 })
    }

    func testEightDDarkensASoundThatIsBehind() {
        var s = AudioEffectSettings()
        s.eightDOn = true
        s.eightDRoom = 0
        s.eightDSeconds = 8
        s.keepVolume = false
        let processor = AudioEffectsProcessor(sampleRate: rate)
        processor.configure(s)
        let input = stereoSine(9_000, seconds: 8, amplitude: 0.3)
        let out = run(processor, input)
        // In front (0.3 to 0.5 s) a 9 kHz tone is heard; behind (3.8 to 4.2 s) it is much quieter.
        let ahead = rms(out, channel: 0, from: 0.3, to: 0.5) + rms(out, channel: 1, from: 0.3, to: 0.5)
        let behind = rms(out, channel: 0, from: 3.8, to: 4.2) + rms(out, channel: 1, from: 3.8, to: 4.2)
        XCTAssertLessThan(behind, ahead * 0.6, "ahead \(ahead), behind \(behind)")
    }

    func testTheRoomEchoDiesAway() {
        var s = AudioEffectSettings()
        s.eightDOn = true
        s.eightDRoom = 1
        let processor = AudioEffectsProcessor(sampleRate: rate)
        processor.configure(s)
        var input = [Float](repeating: 0, count: Int(rate) * 6 * 2)
        for i in 0..<2400 { input[i] = 0.5 }   // 25 ms of sound, then silence
        let out = run(processor, input)
        XCTAssertGreaterThan(rms(out, from: 0.05, to: 0.5), 1e-5, "there should be an echo")
        XCTAssertLessThan(rms(out, from: 5, to: 6), 1e-4, "and it should have died away")
        XCTAssertTrue(out.allSatisfy { $0.isFinite })
    }

    func testChangingSettingsWhileSoundPlaysDoesNotClick() {
        let processor = AudioEffectsProcessor(sampleRate: rate)
        var s = AudioEffectSettings()
        s.equalizerOn = true
        s.gains = EQPreset.loudness.gains
        processor.configure(s)
        var data = stereoSine(220, seconds: 1.0, amplitude: 0.2)
        let frames = data.count / 2
        var biggestStep: Float = 0
        var last: Float = 0
        data.withUnsafeMutableBufferPointer { buffer in
            var done = 0
            var toggle = false
            while done < frames {
                let n = min(256, frames - done)
                if done % 2048 == 0 {
                    toggle.toggle()
                    s.gains = toggle ? EQPreset.rock.gains : EQPreset.loudness.gains
                    processor.configure(s)
                }
                processor.process(buffer.baseAddress! + done * 2, frames: n, channels: 2)
                for i in done..<(done + n) {
                    biggestStep = max(biggestStep, abs(buffer[i * 2] - last))
                    last = buffer[i * 2]
                }
                done += n
            }
        }
        // A 220 Hz tone at 0.2 amplitude moves at most about 0.006 per sample. With the filters built
        // for live changes and the controls easing, the biggest jump stays about that (0.007 in a
        // simulation), where a switch made all at once with ordinary filters gave 0.09.
        XCTAssertLessThan(biggestStep, 0.015)
    }

    func testTheCurveOnScreenIsTheCurveOfTheSound() {
        var s = AudioEffectSettings()
        s.equalizerOn = true
        s.gains = EQPreset.rock.gains
        for f in [40.0, 100, 330, 1_000, 3_000, 9_000, 14_000] {
            XCTAssertEqual(gain(at: f, s), s.equalizerResponse(at: f) + s.autoLevel, accuracy: 0.4, "\(f) Hz")
        }
        var cut = AudioEffectSettings()
        cut.equalizerOn = true
        cut.gains = EQPreset.vocal.gains
        for f in [60.0, 250, 1_000, 5_000] {
            XCTAssertEqual(gain(at: f, cut), cut.equalizerResponse(at: f) + cut.autoLevel, accuracy: 0.4, "\(f) Hz")
        }
        // Switched off, the curve is flat and nothing is made room for.
        s.equalizerOn = false
        XCTAssertEqual(s.equalizerResponse(at: 1_000), 0)
        XCTAssertEqual(s.autoLevel, 0)
    }

    func testMakingRoomIsGentlerThanTheBiggestBoost() {
        for preset in EQPreset.allCases where preset != .flat {
            var s = AudioEffectSettings()
            s.equalizerOn = true
            s.gains = preset.gains
            let biggest = preset.gains.max() ?? 0
            XCTAssertLessThanOrEqual(s.autoLevel, 0, preset.rawValue)
            if biggest > 0 {
                XCTAssertGreaterThan(s.autoLevel, -biggest, preset.rawValue)
            }
        }
        var flat = AudioEffectSettings()
        flat.equalizerOn = true
        XCTAssertEqual(flat.autoLevel, 0)
    }

    func testTheLookAheadLimiterHoldsTheCeilingWithoutHarshness() {
        let processor = AudioEffectsProcessor(sampleRate: rate)
        var s = AudioEffectSettings()
        s.equalizerOn = true       // on, flat: only the limiter acts
        processor.configure(s)
        // A 100 Hz tone that suddenly doubles to well over full scale.
        var input = stereoSine(100, seconds: 1.0, amplitude: 0.8)
        for i in (input.count / 2)..<input.count { input[i] *= 2 }
        let out = run(processor, input)
        XCTAssertLessThanOrEqual(out.map { abs($0) }.max() ?? 0, 1.0)
        var biggestStep: Float = 0
        for i in 1..<(out.count / 2) { biggestStep = max(biggestStep, abs(out[i * 2] - out[(i - 1) * 2])) }
        // A clean 100 Hz tone at 0.99 moves at most 0.013 per sample; plain clipping would jump far more.
        XCTAssertLessThan(biggestStep, 0.03, "biggest step \(biggestStep)")
        // Before the jump the tone passes untouched (a millisecond later).
        let late = processor.latencyFrames
        let earlyIn = rms(input, from: 0.2, to: 0.4)
        let earlyOut = rms(out, from: 0.2 + Double(late) / rate, to: 0.4 + Double(late) / rate)
        XCTAssertEqual(earlyOut, earlyIn, accuracy: earlyIn * 0.01)
    }

    func testTheSoundFadesInWhenAskedTo() {
        let processor = AudioEffectsProcessor(sampleRate: rate)
        var s = AudioEffectSettings()
        s.equalizerOn = true
        processor.configure(s)
        processor.fadeIn(seconds: 0.05)
        let input = stereoSine(440, seconds: 0.3, amplitude: 0.5)
        let out = run(processor, input)
        XCTAssertLessThan(abs(out[2]), 0.01)
        XCTAssertLessThan(rms(out, from: 0.0, to: 0.005), rms(out, from: 0.2, to: 0.3) * 0.2)
        XCTAssertEqual(rms(out, from: 0.2, to: 0.3), rms(input, from: 0.2, to: 0.3), accuracy: 0.01)
    }

    func testSwitchingAnEffectOnKeepsTheSoundRouted() {
        var s = AudioEffectSettings()
        XCTAssertFalse(s.isOn)
        s.equalizerOn = true
        XCTAssertTrue(s.isOn)
        XCTAssertFalse(s.isActive, "on but flat: it changes nothing, and the audio path stays")
        s.equalizerOn = false
        s.eightDOn = true
        XCTAssertTrue(s.isOn)
        XCTAssertTrue(s.isActive)
    }

    func testOtherChannelsAreLeftAloneAndMonoIsLeftWhole() {
        let processor = AudioEffectsProcessor(sampleRate: rate)
        var s = AudioEffectSettings()
        s.equalizerOn = true
        s.gains = EQPreset.loudness.gains
        processor.configure(s)
        var mono: [Float] = (0..<64).map { Float($0) / 100 }
        let before = mono
        mono.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frames: 64, channels: 1) }
        XCTAssertEqual(mono, before)

        // Six channels: the first two are changed, the other four are not.
        var six = [Float](repeating: 0.25, count: 6 * 256)
        six.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frames: 256, channels: 6) }
        for frame in 0..<256 { for c in 2..<6 { XCTAssertEqual(six[frame * 6 + c], 0.25) } }
    }

    func testSettingsAreHeldToWhatMakesSense() throws {
        var s = AudioEffectSettings()
        s.gains = [40, -40, .nan, 0, 0, 0, 0, 0, 0, 0, 7, 7]
        s.eightDSeconds = 0
        s.eightDDepth = 5
        s.eightDRoom = -1
        s.reverbAmount = .nan
        s.reverbSize = 9
        let c = s.clamped()
        XCTAssertEqual(c.reverbAmount, 0.35)
        XCTAssertEqual(c.reverbSize, 1)
        XCTAssertEqual(c.gains.count, AudioEffectSettings.bandCount)
        XCTAssertEqual(c.gains[0], 12)
        XCTAssertEqual(c.gains[1], -12)
        XCTAssertEqual(c.gains[2], 0)
        XCTAssertEqual(c.eightDSeconds, 3)
        XCTAssertEqual(c.eightDDepth, 1)
        XCTAssertEqual(c.eightDRoom, 0)

        let damaged = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"gains":[99],"eightDOn":true}"#.utf8))
        XCTAssertEqual(damaged.gains.count, AudioEffectSettings.bandCount)
        XCTAssertEqual(damaged.gains[0], 12)
        XCTAssertTrue(damaged.eightDOn)
        XCTAssertEqual(try JSONDecoder().decode(AudioEffectSettings.self, from: Data("{}".utf8)), AudioEffectSettings())

        let roundTrip = try JSONDecoder().decode(AudioEffectSettings.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(roundTrip, c)
    }

    // MARK: Reverb

    /// A half second of noise followed by silence.
    private func burst() -> [Float] {
        var input = [Float](repeating: 0, count: Int(rate * 3) * 2)
        var seed: UInt32 = 12_345
        for i in 0..<Int(rate * 0.5) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let v = (Float(seed >> 8) / Float(1 << 24) - 0.5) * 0.4
            input[i * 2] = v
            input[i * 2 + 1] = v
        }
        return input
    }

    func testReverbKeepsRingingAfterTheSoundStopsAndRingsLongerWhenLarge() {
        func ringing(size: Double, on: Bool = true) -> Double {
            var s = AudioEffectSettings()
            s.reverbOn = on
            s.reverbAmount = 1
            s.reverbSize = size
            let p = AudioEffectsProcessor(sampleRate: rate)
            p.configure(s)
            // Half a second to a second after the noise ended.
            return rms(run(p, burst()), from: 1.0, to: 1.5)
        }
        let small = ringing(size: 0)
        let large = ringing(size: 1)
        // Worked out away from the code (a model of the same reverb): about 2e-5 and 1e-2.
        XCTAssertLessThan(small, 0.0005)
        XCTAssertGreaterThan(large, 0.004)
        XCTAssertGreaterThan(large, small * 20)
        XCTAssertEqual(ringing(size: 1, on: false), 0, accuracy: 1e-9, "switched off, the room is not there")
    }

    func testReverbWithNoneOfItHeardLeavesTheSoundAsItWas() {
        var s = AudioEffectSettings()
        s.reverbOn = true
        s.reverbAmount = 0
        let input = stereoSine(440, seconds: 0.5)
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        let out = run(p, input)
        let late = p.latencyFrames
        var worst: Float = 0
        for i in (late * 2)..<out.count { worst = max(worst, abs(out[i] - input[i - late * 2])) }
        XCTAssertLessThan(worst, 1e-6)
    }

    func testSwitchingReverbOffTakesTheRoomAwayAndDoesNotReturnItLater() {
        var on = AudioEffectSettings()
        on.reverbOn = true
        on.reverbAmount = 1
        on.reverbSize = 1
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(on)
        let first = run(p, burst())
        XCTAssertGreaterThan(rms(first, from: 0.1, to: 0.5), 0.01)

        p.configure(AudioEffectSettings())   // everything off
        let silence = [Float](repeating: 0, count: Int(rate * 1.0) * 2)
        let out = run(p, silence)
        XCTAssertLessThan(rms(out, from: 0.3, to: 1.0), 1e-7, "the tail is gone a moment after it is switched off")

        // Switched on again with nothing playing, nothing sounds: the old room is not remembered.
        p.configure(on)
        let again = run(p, silence)
        XCTAssertLessThan(rms(again, from: 0.0, to: 1.0), 1e-7)
    }

    func testReverbDoesNotClickWhenSwitchedOnDuringMusic() {
        // The sound is already passing through (the equalizer is on, flat), as it is in the app
        // whenever another effect is switched on.
        let p = AudioEffectsProcessor(sampleRate: rate)
        var base = AudioEffectSettings()
        base.equalizerOn = true
        p.configure(base)
        let input = stereoSine(300, seconds: 1.0, amplitude: 0.3)
        var first = Array(input[0..<(input.count / 2)])
        var second = Array(input[(input.count / 2)...])
        first = run(p, first)
        var on = base
        on.reverbOn = true
        on.reverbAmount = 1
        p.configure(on)
        second = run(p, second)
        let all = first + second
        var biggest: Float = 0
        var i = 2
        while i < all.count - 2 {
            biggest = max(biggest, abs(all[i] - all[i - 2]))
            i += 2
        }
        // A 300 Hz sine at 0.3 moves at most 2*pi*300/48000*0.3 = 0.012 a sample; reverb adds a little.
        XCTAssertLessThan(biggest, 0.05)
    }

    func testPresetsAreRecognised() {
        for preset in EQPreset.allCases { XCTAssertEqual(EQPreset.matching(preset.gains), preset) }
        XCTAssertNil(EQPreset.matching([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]))
        XCTAssertEqual(EQPreset.flat.gains.count, AudioEffectSettings.bandCount)
        XCTAssertTrue(EQPreset.allCases.allSatisfy { $0.gains.count == AudioEffectSettings.bandCount && $0.gains.allSatisfy { abs($0) <= 12 } })
    }

    func testOtherSampleRatesWork() {
        for sr in [22_050.0, 44_100.0, 96_000.0, 192_000.0] {
            let processor = AudioEffectsProcessor(sampleRate: sr)
            var s = AudioEffectSettings()
            s.equalizerOn = true
            s.gains = EQPreset.electronic.gains
            s.eightDOn = true
            processor.configure(s)
            var data = [Float](repeating: 0, count: Int(sr) * 2)
            for i in 0..<Int(sr) { let v = 0.2 * Float(sin(2 * Double.pi * 500 * Double(i) / sr)); data[i * 2] = v; data[i * 2 + 1] = v }
            data.withUnsafeMutableBufferPointer { processor.process($0.baseAddress!, frames: Int(sr), channels: 2) }
            XCTAssertTrue(data.allSatisfy { $0.isFinite && abs($0) < 1 }, "\(sr)")
        }
    }

    // MARK: Lo-fi, muffled, vocal remover, widener, looks

    /// The same tone in both channels, or in opposite directions (all of it "side", none "middle").
    private func tone(_ frequency: Double, opposite: Bool) -> [Float] {
        var data = stereoSine(frequency, seconds: 1.0)
        if opposite { for i in stride(from: 1, to: data.count, by: 2) { data[i] = -data[i] } }
        return data
    }

    private func change(_ settings: AudioEffectSettings, _ input: [Float]) -> Double {
        let processor = AudioEffectsProcessor(sampleRate: rate)
        processor.configure(settings)
        return decibels(rms(run(processor, input)) / rms(input))
    }

    func testTheVocalRemoverTakesTheMiddleOutAboveTheBassAndKeepsTheSides() {
        var s = AudioEffectSettings()
        s.vocalCutOn = true
        s.vocalCutAmount = 1
        XCTAssertLessThan(change(s, tone(1_000, opposite: false)), -20, "a centred 1 kHz voice is mostly gone")
        XCTAssertLessThan(change(s, tone(3_000, opposite: false)), -30)
        XCTAssertGreaterThan(change(s, tone(80, opposite: false)), -3, "the bass in the middle stays")
        XCTAssertGreaterThan(change(s, tone(1_000, opposite: true)), -1, "what is only at the sides stays")
        s.vocalCutAmount = 0.5
        let half = change(s, tone(1_000, opposite: false))
        XCTAssertLessThan(half, -3)
        XCTAssertGreaterThan(half, -12, "half of it takes out less")
    }

    func testMuffledKeepsTheLowsAndDarkensTheHighs() {
        var s = AudioEffectSettings()
        s.muffleOn = true
        s.muffleAmount = 0.6
        XCTAssertGreaterThan(change(s, tone(200, opposite: false)), -2)
        XCTAssertLessThan(change(s, tone(4_000, opposite: false)), -25)
        s.muffleAmount = 1
        XCTAssertLessThan(change(s, tone(1_000, opposite: false)), -25, "a closed door")
        s.muffleAmount = 0
        XCTAssertGreaterThan(change(s, tone(4_000, opposite: false)), -25, "the softest setting still lets the highs through")
    }

    func testLofiLimitsTheBandAndStaysAudible() {
        var s = AudioEffectSettings()
        s.lofiOn = true
        s.lofiAmount = 0.6
        let mid = change(s, tone(1_000, opposite: false))
        XCTAssertGreaterThan(mid, -3, "\(mid) dB at 1 kHz")
        XCTAssertLessThan(mid, 5)
        XCTAssertLessThan(change(s, tone(12_000, opposite: false)), mid - 8, "the top is rolled off")
        XCTAssertLessThan(change(s, tone(40, opposite: false)), mid - 3, "and so is the very bottom")
    }

    func testTheWidenerRaisesTheSidesAndLeavesTheMiddleAlone() {
        var s = AudioEffectSettings()
        s.wideOn = true
        s.wideAmount = 0.5
        XCTAssertEqual(change(s, tone(1_000, opposite: false)), 0, accuracy: 0.3)
        XCTAssertGreaterThan(change(s, tone(1_000, opposite: true)), 3)
        XCTAssertEqual(change(s, tone(60, opposite: true)), 0, accuracy: 1.5, "the bass is left centred")
    }

    func testSwitchingTheCharacterEffectsOnDuringMusicDoesNotClick() {
        for pick in 0..<6 {
            let p = AudioEffectsProcessor(sampleRate: rate)
            var base = AudioEffectSettings()
            base.equalizerOn = true
            p.configure(base)
            let input = stereoSine(300, seconds: 1.0, amplitude: 0.3)
            var first = Array(input[0..<(input.count / 2)])
            var second = Array(input[(input.count / 2)...])
            first = run(p, first)
            var on = base
            switch pick {
            case 0: on.lofiOn = true; on.lofiAmount = 1
            case 1: on.muffleOn = true; on.muffleAmount = 1
            case 2: on.vocalCutOn = true
            case 3: on.bassOn = true; on.bassAmount = 1
            case 4: on.harmonyOn = true; on.harmony = .fifthAbove; on.harmonyAmount = 0.6
            default: on.wideOn = true; on.wideAmount = 1
            }
            p.configure(on)
            second = run(p, second)
            let all = first + second
            var biggest: Float = 0
            var i = 2
            while i < all.count - 2 {
                biggest = max(biggest, abs(all[i] - all[i - 2]))
                i += 2
            }
            XCTAssertLessThan(biggest, 0.05, "effect \(pick) clicked: \(biggest)")
        }
    }

    func testSwitchingTheCharacterEffectsOffGivesTheSoundBackUntouched() {
        var on = AudioEffectSettings()
        on.lofiOn = true
        on.muffleOn = true
        on.vocalCutOn = true
        on.wideOn = true
        on.bassOn = true
        on.harmonyOn = true
        on.harmony = .choir
        on.harmonyScale = 0
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(on)
        _ = run(p, stereoSine(500, seconds: 0.5))
        var off = on
        off.lofiOn = false; off.muffleOn = false; off.vocalCutOn = false; off.wideOn = false; off.bassOn = false; off.harmonyOn = false
        p.configure(off)
        _ = run(p, stereoSine(500, seconds: 0.5))   // the fades finish
        let input = stereoSine(700, seconds: 0.5)
        let out = run(p, input)
        // Nothing is on any more: the sound passes as it came, with no memory of the effects.
        XCTAssertEqual(out, input)
    }

    func testTheLooksAreDistinctRecognisedAndOnlyWhileUntouched() throws {
        XCTAssertEqual(SoundLook.allCases.count, 14)
        for look in SoundLook.allCases {
            XCTAssertTrue(look.settings.isActive, "\(look) changes the sound")
            XCTAssertEqual(SoundLook.matching(look.settings), look)
            XCTAssertEqual(look.settings, look.settings.clamped())
            var moved = look.settings
            moved.eightDSeconds = 13
            XCTAssertNil(SoundLook.matching(moved), "\(look) is not marked once a setting moves")
            let again = try JSONDecoder().decode(AudioEffectSettings.self, from: JSONEncoder().encode(look.settings))
            XCTAssertEqual(again, look.settings)
        }
        XCTAssertEqual(Set(SoundLook.allCases.map { $0.settings.isOn }), [true])
        XCTAssertNil(SoundLook.matching(AudioEffectSettings()))
        // Settings saved before these effects existed still load, with the new ones off.
        let old = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"equalizerOn":true,"eightDOn":true}"#.utf8))
        XCTAssertFalse(old.lofiOn || old.muffleOn || old.vocalCutOn || old.wideOn)
        XCTAssertTrue(old.equalizerOn && old.eightDOn)
        var wild = AudioEffectSettings()
        wild.lofiAmount = .nan
        wild.muffleAmount = 7
        wild.vocalCutAmount = -2
        wild.wideAmount = .infinity
        let c = wild.clamped()
        XCTAssertEqual(c.lofiAmount, 0.6)
        XCTAssertEqual(c.muffleAmount, 1)
        XCTAssertEqual(c.vocalCutAmount, 0)
        XCTAssertEqual(c.wideAmount, 0.5)
    }

    func testLevelMeterReportsHowMuchQuieterTheOutputIs() {
        var meter = LevelMeter()
        XCTAssertNil(meter.reading())
        // A steady 0.5 in, half that out: 6 dB quieter, peaks the same distance apart.
        let input = [Float](repeating: 0.5, count: 4_800)
        let output = [Float](repeating: 0.25, count: 4_800)
        let a = input.withUnsafeBufferPointer { LevelMeter.measure($0.baseAddress!, count: $0.count) }
        let b = output.withUnsafeBufferPointer { LevelMeter.measure($0.baseAddress!, count: $0.count) }
        meter.add(input: a, output: b, samples: input.count)
        let reading = meter.reading()
        XCTAssertEqual(reading?.change ?? 0, -6.02, accuracy: 0.01)
        XCTAssertEqual(reading?.inputDB ?? 0, -6.02, accuracy: 0.01)
        XCTAssertEqual(reading?.outputPeakDB ?? 0, -12.04, accuracy: 0.01)
        meter.reset()
        XCTAssertNil(meter.reading())
        // Silence says nothing.
        let quiet = [Float](repeating: 0, count: 100)
        let q = quiet.withUnsafeBufferPointer { LevelMeter.measure($0.baseAddress!, count: $0.count) }
        meter.add(input: q, output: q, samples: 100)
        XCTAssertNil(meter.reading())
    }

    // MARK: The volume match

    /// A steady, music-like noise (equal energy in every octave) at a chosen loudness, the same in both ears.
    private func pinkNoise(seconds: Double, rms target: Double = 0.1) -> [Float] {
        let frames = Int(seconds * rate)
        var seed: UInt64 = 12_345
        var b0 = 0.0, b1 = 0.0, b2 = 0.0
        var mono = [Double](repeating: 0, count: frames)
        for i in 0..<frames {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let white = Double((seed >> 33) & 0xFF_FFFF) / Double(0xFF_FFFF) * 2 - 1
            b0 = 0.99765 * b0 + white * 0.0990460
            b1 = 0.96300 * b1 + white * 0.2965164
            b2 = 0.57000 * b2 + white * 1.0526913
            mono[i] = b0 + b1 + b2 + white * 0.1848
        }
        let level = (mono.reduce(0) { $0 + $1 * $1 } / Double(frames)).squareRoot()
        var out = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let v = Float(mono[i] / level * target)
            out[i * 2] = v
            out[i * 2 + 1] = v
        }
        return out
    }

    private func change(overall input: [Float], _ output: [Float], from: Double, to: Double) -> Double {
        decibels(rms(output, from: from, to: to) / rms(input, from: from, to: to))
    }

    func testTheVolumeMatchGivesBackWhatMuffledTakesAway() {
        let input = pinkNoise(seconds: 14)
        func result(keep: Bool) -> (change: Double, given: Double) {
            var s = AudioEffectSettings()
            s.muffleOn = true
            s.muffleAmount = 0.8
            s.keepVolume = keep
            let p = AudioEffectsProcessor(sampleRate: rate)
            p.configure(s)
            let out = run(p, input)
            return (change(overall: input, out, from: 10, to: 14), p.matchDB)
        }
        let off = result(keep: false)
        let on = result(keep: true)
        XCTAssertLessThan(off.change, -1.5, "the muffled sound is quieter: \(off.change) dB")
        XCTAssertEqual(off.given, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(on.given, 1.0, "something is given back: \(on.given) dB")
        XCTAssertLessThanOrEqual(on.given, 6.0001)
        XCTAssertEqual(on.change, 0, accuracy: 1.0, "and the loudness is about what it was: \(on.change) dB")
    }

    func testTheVolumeMatchIsOffUntilTheEffectsHaveBeenHeardForAWhile() {
        var s = AudioEffectSettings()
        s.muffleOn = true
        s.muffleAmount = 0.8
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        _ = run(p, pinkNoise(seconds: 1.5))
        XCTAssertEqual(p.matchDB, 0, accuracy: 1e-9, "nothing is given back in the first moments")
    }

    func testTheVolumeMatchNeverAddsToWhatEffectsMadeLouder() {
        var s = AudioEffectSettings()
        s.reverbOn = true
        s.reverbAmount = 0.6
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        _ = run(p, pinkNoise(seconds: 8))
        XCTAssertEqual(p.matchDB, 0, accuracy: 1e-9, "reverb adds sound, so there is nothing to give back")
    }

    func testTheVolumeMatchNeverPushesLoudMusicPastFullScale() {
        var s = AudioEffectSettings()
        s.muffleOn = true
        s.muffleAmount = 0.8
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        let out = run(p, pinkNoise(seconds: 12, rms: 0.2))
        XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) <= 1.0 })
        XCTAssertLessThanOrEqual(p.matchDB, 6.0001)
        // The quiet counterpart is given back more than the loud one, which has less room.
        let q = AudioEffectsProcessor(sampleRate: rate)
        q.configure(s)
        _ = run(q, pinkNoise(seconds: 12, rms: 0.05))
        XCTAssertGreaterThanOrEqual(q.matchDB, p.matchDB - 0.05)
    }

    func testTheVolumeMatchFallsAwayWhenTheEffectsAreSwitchedOff() {
        var on = AudioEffectSettings()
        on.muffleOn = true
        on.muffleAmount = 0.8
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(on)
        _ = run(p, pinkNoise(seconds: 10))
        XCTAssertGreaterThan(p.matchDB, 0.5)
        var off = on
        off.muffleOn = false
        p.configure(off)
        _ = run(p, pinkNoise(seconds: 4))
        XCTAssertEqual(p.matchDB, 0, accuracy: 1e-9)
        // And the sound passes untouched again.
        let input = stereoSine(700, seconds: 0.5)
        XCTAssertEqual(run(p, input), input)
    }

    func testTheVolumeMatchIsASettingThatSurvivesStorageAndLooks() throws {
        XCTAssertTrue(AudioEffectSettings().keepVolume)
        let empty = try JSONDecoder().decode(AudioEffectSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(empty.keepVolume, "older settings keep the volume steady")
        var s = AudioEffectSettings()
        s.keepVolume = false
        let again = try JSONDecoder().decode(AudioEffectSettings.self, from: JSONEncoder().encode(s))
        XCTAssertFalse(again.keepVolume)
        // A look is still recognised when the person has turned the match off.
        var karaoke = SoundLook.karaoke.settings
        karaoke.keepVolume = false
        XCTAssertEqual(SoundLook.matching(karaoke), .karaoke)
    }

    // MARK: The one switch

    func testOneSwitchRestsEveryEffectAndKeepsItsSettings() throws {
        var s = AudioEffectSettings()
        s.bassOn = true
        s.bassAmount = 0.65
        s.reverbOn = true
        XCTAssertTrue(s.isHeard)
        XCTAssertEqual(s.asHeard, s)
        s.paused = true
        XCTAssertTrue(s.isOn)
        XCTAssertFalse(s.isHeard)
        XCTAssertFalse(s.asHeard.isOn)
        XCTAssertFalse(s.asHeard.isActive)
        let again = try JSONDecoder().decode(AudioEffectSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(again, s)
        XCTAssertFalse(try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"bassOn":true}"#.utf8)).paused)
        // A slider moved while they rest changes nothing; an effect switched on wants to be heard.
        var moved = s
        moved.bassAmount = 0.9
        XCTAssertFalse(moved.resumes(after: s))
        moved.eightDOn = true
        XCTAssertTrue(moved.resumes(after: s))
        moved.paused = false
        XCTAssertFalse(moved.resumes(after: s))
        // A quick look is still the one picked while it rests.
        var look = SoundLook.bass.settings
        look.paused = true
        XCTAssertEqual(SoundLook.matching(look), .bass)
        // With the effects resting, the music comes out exactly as it went in, only the look ahead late.
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s.asHeard)
        let input = stereoSine(440, seconds: 1, amplitude: 0.5)
        XCTAssertEqual(run(p, input), input)
    }

    // MARK: Bass boost and harmony

    /// How loud one tone is in a stretch of the left channel.
    private func tone(_ data: [Float], _ frequency: Double, from: Double, to: Double) -> Double {
        var re = 0.0, im = 0.0
        let range = Int(from * rate)..<min(Int(to * rate), data.count / 2)
        for i in range {
            let angle = 2 * Double.pi * frequency * Double(i) / rate
            re += Double(data[i * 2]) * cos(angle)
            im += Double(data[i * 2]) * sin(angle)
        }
        return 2 * (re * re + im * im).squareRoot() / Double(range.count)
    }

    private func bass(_ amount: Double, small: Bool = false, _ input: [Float]) -> [Float] {
        var s = AudioEffectSettings()
        s.bassOn = true
        s.bassAmount = amount
        s.onSmallSpeakers = small
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        let out = run(p, input)
        XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
        return out
    }

    func testTheBassBoostRaisesHitsAndLeavesTheVoiceNearlyAlone() {
        // A kick every half second, with a steady tone where a singer would be.
        var input = stereoSine(1_000, seconds: 4, amplitude: 0.08)
        for i in 0..<(input.count / 2) {
            let t = (Double(i) / rate).truncatingRemainder(dividingBy: 0.5)
            let kick = Float(0.35 * sin(2 * Double.pi * 60 * t) * exp(-t / 0.12))
            input[i * 2] += kick
            input[i * 2 + 1] += kick
        }
        for small in [false, true] {
            for amount in [0.4, 0.8, 1.0] {
                let out = bass(amount, small: small, input)
                let hit = decibels(tone(out, 60, from: 3.0, to: 3.1) / tone(input, 60, from: 3.0, to: 3.1))
                let voice = decibels(tone(out, 1_000, from: 3.3, to: 3.4) / tone(input, 1_000, from: 3.3, to: 3.4))
                XCTAssertGreaterThan(hit, amount == 0.4 ? 5 : 7, "small \(small), \(amount)")
                XCTAssertGreaterThan(voice, -6.5)
            }
        }
    }

    func testTheBassBoostMakesTheBeatStandOutFromHeldBass() {
        // Kicks over a long bass note. Up to 0.7.77 the note came up more than the kicks did, and covered them.
        func contrast(_ x: [Float]) -> Double {
            var hits = 0.0, between = 0.0
            for beat in 4..<8 {
                func power(_ from: Double, _ to: Double) -> Double {
                    var sum = 0.0, low = 0.0
                    for i in Int((Double(beat) * 0.5 + from) * 48_000)..<Int((Double(beat) * 0.5 + to) * 48_000) {
                        low += 0.02 * (Double(x[i * 2]) - low)
                        sum += low * low
                    }
                    return sum / (to - from)
                }
                hits += power(0.01, 0.07)
                between += power(0.3, 0.45)
            }
            return 10 * log10(hits / between)
        }
        var input = stereoSine(55, seconds: 4, amplitude: 0.05)
        let singer = stereoSine(700, seconds: 4, amplitude: 0.1)
        for i in 0..<(input.count / 2) {
            let t = Double(i % 24_000) / 48_000
            let kick = Float(0.25 * exp(-t / 0.06) * sin(2 * Double.pi * 62 * t))
            input[i * 2] += kick + singer[i * 2]
            input[i * 2 + 1] += kick + singer[i * 2 + 1]
        }
        for amount in [0.6, 0.8, 1.0] {
            XCTAssertGreaterThan(contrast(bass(amount, small: false, input)), contrast(input) + 1, "at \(amount)")
        }
    }

    func testTheBassBoostDoesNotMakeTheRestSwingWithEachHit() {
        // 0.7.74 raised a wide shelf that followed the bass, and at 80% and more the music sounded squashed.
        for frequency in [330.0, 600, 3_000] {
            var input = stereoSine(frequency, seconds: 4, amplitude: 0.15)
            for i in 0..<(input.count / 2) {
                let t = (Double(i) / rate).truncatingRemainder(dividingBy: 0.5)
                // Eased in, so that it has no click of its own.
                let kick = Float(0.5 * sin(2 * Double.pi * 60 * t) * min(1, t / 0.03) * exp(-t / 0.1))
                input[i * 2] += kick
                input[i * 2 + 1] += kick
            }
            for small in [false, true] {
                let out = bass(1, small: small, input)
                let during = tone(out, frequency, from: 3.0, to: 3.1), between = tone(out, frequency, from: 3.35, to: 3.45)
                XCTAssertLessThan(abs(decibels(during / between)), 2.5, "\(frequency) Hz, small \(small)")
            }
        }
    }

    func testTheBassBoostRaisesLongSoftBassToo() {
        // The first version raised hits only: this note came out 1 dB louder.
        var last = 3.0
        for amount in [0.4, 0.8, 1.0] {
            let gain = decibels(tone(bass(amount, stereoSine(100, seconds: 3.5, amplitude: 0.05)), 100, from: 3, to: 3.4) / 0.05)
            XCTAssertGreaterThan(gain, last + 2, "at \(amount)")
            last = gain
        }
        XCTAssertGreaterThan(last, 17)
        // Bass that is loud already is raised as far as it goes cleanly, and its overtones stay well under it.
        let loud = bass(1, stereoSine(100, seconds: 3.5, amplitude: 0.4))
        XCTAssertLessThan(tone(loud, 300, from: 3, to: 3.4), tone(loud, 100, from: 3, to: 3.4) * 0.12)
    }

    func testSmallSpeakersGetTheOvertonesOfADeepNote() {
        let note = stereoSine(50, seconds: 3.5, amplitude: 0.05)
        let mac = bass(0.8, small: true, note), headphones = bass(0.8, note)
        // 100 Hz, which they can play, is as loud as the note itself was.
        XCTAssertGreaterThan(tone(mac, 100, from: 3, to: 3.4), 0.04)
        XCTAssertLessThan(tone(headphones, 100, from: 3, to: 3.4), 0.035)
        XCTAssertGreaterThan(tone(headphones, 50, from: 3, to: 3.4), tone(mac, 50, from: 3, to: 3.4))
        // Nothing of it reaches the voice.
        XCTAssertLessThan(tone(mac, 1_000, from: 3, to: 3.4), 0.001)
    }

    func testTheOldBassBoostCurveBecomesTheNewOne() throws {
        let old = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"equalizerOn":true,"gains":[6,5,4,2,0,0,0,0,0,0]}"#.utf8))
        XCTAssertTrue(old.bassOn && old.equalizerOn)
        XCTAssertEqual(old.gains, EQPreset.flat.gains)
        let off = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"equalizerOn":false,"gains":[6,5,4,2,0,0,0,0,0,0]}"#.utf8))
        XCTAssertFalse(off.bassOn)
        let own = try JSONDecoder().decode(AudioEffectSettings.self, from: Data(#"{"equalizerOn":true,"gains":[6,5,4,3,0,0,0,0,0,0]}"#.utf8))
        XCTAssertFalse(own.bassOn)
        XCTAssertEqual(own.gains[3], 3)
    }

    /// A sung note: the note and its overtones, each weaker than the one before, in the middle of the picture.
    private func sung(_ note: Double, seconds: Double, amplitude: Double = 0.2, side: Bool = false) -> [Float] {
        let frames = Int(seconds * rate)
        var out = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            var x = 0.0
            for k in 1...10 where Double(k) * note < 8_000 {
                x += sin(2 * Double.pi * Double(k) * note * Double(i) / rate + Double(k * k)) / Double(k)
            }
            out[i * 2] = Float(x * amplitude)
            out[i * 2 + 1] = Float(side ? -x * amplitude : x * amplitude)
        }
        return out
    }

    /// Plays a sung note through a harmony and says how loud each of these other notes is.
    private func harmony(_ voice: HarmonyVoice, scale: Int?, of note: Double, notes: [Double], side: Bool = false) -> [Double] {
        var s = AudioEffectSettings()
        s.harmonyOn = true
        s.harmony = voice
        s.harmonyAmount = 1
        s.harmonyScale = scale
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        let out = run(p, sung(note, seconds: 2, side: side))
        XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
        return notes.map { f in stride(from: -4.0, through: 4, by: 1).map { tone(out, f + $0, from: 1, to: 2) }.max() ?? 0 }
    }

    func testTheStepsOfAThirdInAKey() {
        // In C major, from C D E F G A B.
        let above = [60, 62, 64, 65, 67, 69, 71].map { HarmonyVoice.interval(from: $0, by: 2, scale: 0) }
        XCTAssertEqual(above, [4, 3, 3, 4, 4, 3, 3])
        let below = [60, 62, 64, 65, 67, 69, 71].map { HarmonyVoice.interval(from: $0, by: -2, scale: 0) }
        XCTAssertEqual(below, [-3, -3, -4, -3, -3, -4, -4])
        let fifth = [60, 62, 64, 65, 67, 69, 71].map { HarmonyVoice.interval(from: $0, by: 4, scale: 0) }
        XCTAssertEqual(fifth, [7, 7, 7, 7, 7, 7, 6])
        XCTAssertNil(HarmonyVoice.interval(from: 61, by: 2, scale: 0))
        XCTAssertEqual(HarmonyVoice.interval(from: 61, by: 2, scale: 9), 3)   // C sharp in A major goes to E
    }

    func testAThirdFollowsTheKeyOfTheSong() {
        let (a4, c5, cSharp5, e5, eFlat5, f5, d5) = (440.0, 523.25, 554.37, 659.26, 622.25, 698.46, 587.33)
        // In C major: from A up to C, three steps; from C up to E, four; from D up to F, three.
        for (note, right, wrong) in [(a4, c5, cSharp5), (c5, e5, eFlat5), (d5, f5, 739.99)] {
            let heard = harmony(.thirdAbove, scale: 0, of: note, notes: [right, wrong])
            XCTAssertGreaterThan(heard[0], 0.12, "from \(note)")
            XCTAssertGreaterThan(heard[0], heard[1] * 10, "from \(note): \(heard)")
        }
        // The same A in A major goes to C sharp.
        let sharp = harmony(.thirdAbove, scale: 9, of: a4, notes: [cSharp5, c5])
        XCTAssertGreaterThan(sharp[0], sharp[1] * 10, "\(sharp)")
        let below = harmony(.thirdBelow, scale: 0, of: c5, notes: [a4, 415.3])
        XCTAssertGreaterThan(below[0], below[1] * 10, "\(below)")
    }

    func testTheHarmonyFollowsTheSingerAndNotTheBand() {
        // The same note at the sides, where no singer is, makes no harmony.
        XCTAssertLessThan(harmony(.fifthAbove, scale: nil, of: 440, notes: [659.26], side: true)[0], 0.005)
        // Noise in the middle, such as a snare or a cymbal, makes next to none.
        var state: UInt32 = 7
        var noise = [Float](repeating: 0, count: Int(rate) * 4)
        for i in stride(from: 0, to: noise.count, by: 2) {
            state = state &* 1_664_525 &+ 1_013_904_223
            let x = Float(state >> 8) / Float(1 << 24) - 0.5
            noise[i] = x * 0.4
            noise[i + 1] = x * 0.4
        }
        var s = AudioEffectSettings()
        s.harmonyOn = true
        s.harmony = .fifthAbove
        s.harmonyAmount = 1
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        let out = run(p, noise)
        func loudness(_ x: [Float]) -> Double {
            let half = x.suffix(x.count / 2)
            return half.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(half.count)
        }
        XCTAssertEqual(decibels((loudness(out) / loudness(noise)).squareRoot()), -4.6, accuracy: 1.2)
    }

    func testTheHarmonyIsHeardOverAFullBandAndWithoutTheKey() {
        // A singer going up and down the scale of D major, quiet in the middle of a louder band at the sides and a drum.
        let scale = [293.66, 329.63, 369.99, 392.0, 440.0, 493.88, 554.37, 587.33]
        var input = [Float]()
        for note in scale + scale.reversed() + [440.0] { input += sung(note, seconds: 0.5, amplitude: 0.1) }
        for i in 0..<(input.count / 2) {
            let t = Double(i) / rate
            var band = 0.0
            for f in [146.83, 220.0, 369.99, 587.33] { band += 0.08 * sin(2 * Double.pi * f * t) }
            input[i * 2] += Float(band)
            input[i * 2 + 1] -= Float(band)
        }
        input += sung(440, seconds: 1, amplitude: 0.1)
        var s = AudioEffectSettings()
        s.harmonyOn = true
        s.harmony = .thirdAbove
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        let out = run(p, input)
        let end = Double(input.count / 2) / rate
        // From A in D major the third is C sharp, four steps up, and nobody said it was D major. It is as loud as the singer, about.
        let third = stride(from: 550.0, through: 558, by: 1).map { tone(out, $0, from: end - 0.6, to: end - 0.05) }.max() ?? 0
        let singer = tone(out, 440, from: end - 0.6, to: end - 0.05)
        XCTAssertGreaterThan(third, singer * 0.6)
        XCTAssertGreaterThan(third, tone(out, 523.25, from: end - 0.6, to: end - 0.05) * 4)
    }

    func testTheHarmonyKeepsUpAtOtherRates() {
        for other in [44_100.0, 96_000] {
            var s = AudioEffectSettings()
            s.harmonyOn = true
            s.harmony = .fifthAbove
            s.harmonyAmount = 1
            let p = AudioEffectsProcessor(sampleRate: other)
            p.configure(s)
            // Played at another rate the same numbers are another note, a fifth above which is still half as high again.
            let out = run(p, sung(300, seconds: 2))
            XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
            let heard = stride(from: 446.0, through: 454, by: 1).map { tone(out, $0, from: 1, to: 2) }.max() ?? 0
            XCTAssertGreaterThan(heard, 0.12, "at \(other)")
        }
    }

    func testFifthsOctavesAndTheChoirAndAThirdWithoutAKey() {
        XCTAssertGreaterThan(harmony(.fifthAbove, scale: nil, of: 440, notes: [659.26])[0], 0.12)
        XCTAssertGreaterThan(harmony(.octaveBelow, scale: nil, of: 440, notes: [220])[0], 0.12)
        let choir = harmony(.choir, scale: 0, of: 523.25, notes: [659.26, 783.99])
        XCTAssertGreaterThan(choir.min() ?? 0, 0.04, "\(choir)")
        // Every voice is one the settings can keep, and the song's key is not kept with them.
        for voice in HarmonyVoice.allCases {
            var s = AudioEffectSettings()
            s.harmonyOn = true
            s.harmony = voice
            s.harmonyScale = 4
            let again = try? JSONDecoder().decode(AudioEffectSettings.self, from: JSONEncoder().encode(s))
            XCTAssertEqual(again?.harmony, voice)
            XCTAssertNil(again?.harmonyScale)
        }
    }

    // MARK: For films

    /// Level of the middle and of the sides, from a moment on.
    private func middleAndSides(_ data: [Float], from: Double, to: Double) -> (Double, Double) {
        var mid = 0.0, side = 0.0
        for i in Int(from * rate)..<min(Int(to * rate), data.count / 2) {
            let l = Double(data[i * 2]), r = Double(data[i * 2 + 1])
            mid += (l + r) * (l + r) / 4
            side += (l - r) * (l - r) / 4
        }
        return (mid.squareRoot(), side.squareRoot())
    }

    /// Something like speech in the middle (syllables, three a second, with pauses) and a room all around it.
    private func scene(speech: Double, room: Double, seconds: Double) -> [Float] {
        var out = [Float](repeating: 0, count: Int(seconds * rate) * 2)
        var seed: UInt64 = 7, lowL = 0.0, lowR = 0.0
        func noise() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(Int64(bitPattern: seed)) / Double(Int64.max)
        }
        for i in 0..<(out.count / 2) {
            let t = Double(i) / rate
            lowL += 0.3 * (noise() - lowL)
            lowR += 0.3 * (noise() - lowR)
            var voice = 0.0
            if speech > 0 {
                let open = max(0, sin(2 * Double.pi * 3 * t)) * (t.truncatingRemainder(dividingBy: 2) < 1.4 ? 1 : 0)
                for h in stride(from: 2.0, through: 18, by: 2) { voice += sin(2 * Double.pi * 140 * h * t + h) / h }
                voice *= open * speech
            }
            out[i * 2] = Float(voice + lowL * room)
            out[i * 2 + 1] = Float(voice + lowR * room)
        }
        return out
    }

    private func film(_ change: (inout AudioEffectSettings) -> Void) -> AudioEffectsProcessor {
        var s = AudioEffectSettings()
        s.keepVolume = false
        change(&s)
        let p = AudioEffectsProcessor(sampleRate: rate)
        p.configure(s)
        return p
    }

    func testSurroundPlaysTheSidesAroundYouAndKeepsTheMiddle() {
        let input = scene(speech: 0.1, room: 0.1, seconds: 3)
        let output = run(film { $0.surroundOn = true; $0.surroundAmount = 1 }, input)
        let before = middleAndSides(input, from: 1, to: 3), after = middleAndSides(output, from: 1, to: 3)
        XCTAssertGreaterThan(decibels(after.1 / before.1), 3, "the sides are heard")
        XCTAssertLessThan(abs(decibels(after.0 / before.0)), 2.5, "the middle stays where it is")
        // A film in mono has no sides: the walls of the room make some.
        let mono = scene(speech: 0.2, room: 0, seconds: 3)
        let opened = middleAndSides(run(film { $0.surroundOn = true; $0.surroundAmount = 1 }, mono), from: 1, to: 3)
        XCTAssertEqual(middleAndSides(mono, from: 1, to: 3).1, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(decibels(opened.1 / opened.0), -30)
        XCTAssertLessThan(decibels(opened.1 / opened.0), -8, "and no echo that is louder than the voice")
    }

    func testClearVoicesLiftsSpeechOutOfTheRoom() {
        // The same room with the speech turned over: what the two have in common is the room, the rest the speech.
        let a = scene(speech: 0.08, room: 0.1, seconds: 6), b = scene(speech: -0.08, room: 0.1, seconds: 6)
        func clarity(_ x: [Float], _ y: [Float]) -> Double {
            var speech = 0.0, room = 0.0
            for i in Int(2 * rate) * 2..<x.count {
                let p = Double(x[i]), q = Double(y[i])
                speech += (p - q) * (p - q)
                room += (p + q) * (p + q)
            }
            return 10 * log10(speech / room)
        }
        // (A scene with the speech turned over is made by turning its sign; `scene` leaves it out below zero.)
        let silent = scene(speech: 0, room: 0.1, seconds: 6)
        let turned = zip(a, silent).map { 2 * $1 - $0 }
        XCTAssertEqual(b, silent)
        let on: () -> AudioEffectsProcessor = { self.film { $0.voiceOn = true; $0.voiceAmount = 1 } }
        let gained = clarity(run(on(), a), run(on(), turned)) - clarity(a, turned)
        XCTAssertGreaterThan(gained, 2.5)
    }

    func testLateNightBringsQuietAndLoudCloserTogether() {
        let quiet = scene(speech: 0.02, room: 0.001, seconds: 4), loud = scene(speech: 0.9, room: 0.05, seconds: 4)
        let p = film { $0.nightOn = true; $0.nightAmount = 1 }
        let output = run(p, quiet + loud)
        func level(_ x: [Float], _ from: Double, _ to: Double) -> Double { decibels(rms(x, from: from, to: to)) }
        let input = quiet + loud
        let before = level(input, 5, 8) - level(input, 2, 4), after = level(output, 5, 8) - level(output, 2, 4)
        XCTAssertGreaterThan(before, 25)
        XCTAssertLessThan(after, before * 0.6)
        XCTAssertGreaterThan(level(output, 2, 4), level(input, 2, 4) + 5, "quiet speech comes up")
        XCTAssertLessThan(level(output, 5, 8), level(input, 5, 8) - 2, "loud scenes come down")
        // The volume match must not undo it.
        let kept = run(film { $0.nightOn = true; $0.nightAmount = 1; $0.keepVolume = true }, input)
        XCTAssertEqual(level(kept, 5, 8), level(output, 5, 8), accuracy: 0.3)
        // Silence stays silence.
        let hush = run(film { $0.nightOn = true }, [Float](repeating: 0.00002, count: Int(rate) * 4))
        XCTAssertLessThan(hush.map(abs).max() ?? 1, 0.0001)
    }

    func testTheEffectsForFilmsComeAndGoWithoutAClickAndAtAnyRate() {
        let input = stereoSine(220, seconds: 3, amplitude: 0.3)
        // (The equalizer, flat, keeps the sound on its way through, as the app does while anything is on.)
        let p = film { $0.equalizerOn = true }
        var s = AudioEffectSettings()
        s.keepVolume = false
        s.equalizerOn = true
        let third = input.count / 3
        var out = run(p, Array(input[..<third]))
        (s.surroundOn, s.voiceOn, s.nightOn) = (true, true, true)
        p.configure(s)
        out += run(p, Array(input[third..<(2 * third)]))
        (s.surroundOn, s.voiceOn, s.nightOn) = (false, false, false)
        p.configure(s)
        out += run(p, Array(input[(2 * third)...]))
        var biggest: Float = 0
        for i in stride(from: Int(rate), to: out.count, by: 2) { biggest = max(biggest, abs(out[i] - out[i - 2])) }
        XCTAssertLessThan(biggest, 0.05)
        // Off again, the sound is its own.
        XCTAssertEqual(rms(out, from: 2.6), rms(input, from: 2.6), accuracy: 0.002)
        for other in [8_000.0, 44_100, 96_000, 192_000] {
            let fast = AudioEffectsProcessor(sampleRate: other)
            fast.configure(SoundLook.cinema.settings)
            XCTAssertTrue(run(fast, scene(speech: 0.3, room: 0.3, seconds: 1)).allSatisfy { $0.isFinite && abs($0) <= 1 }, "\(other)")
        }
    }

    func testTheFilmSettingsAreKept() throws {
        for look in SoundLook.allCases {
            let again = try JSONDecoder().decode(AudioEffectSettings.self, from: JSONEncoder().encode(look.settings))
            XCTAssertEqual(SoundLook.matching(again), look)
        }
        XCTAssertEqual(SoundLook.forWatching.count + SoundLook.forMusic.count, SoundLook.allCases.count)
        XCTAssertFalse(try JSONDecoder().decode(AudioEffectSettings.self, from: Data("{}".utf8)).surroundOn)
    }
}
