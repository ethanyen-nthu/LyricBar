// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// A soft sound played under the music to hide the noise around you.
public enum BackgroundSound: String, CaseIterable, Codable, Sendable {
    case off, brown, pink, rain
}

/// Covers up the noise around the listener, in two ways: the quiet parts of the music are lifted so a fan or
/// a café does not bury them, and a soft steady sound can play underneath.
///
/// This is not noise cancelling. That plays the opposite of a sound at the ear within a fraction of a
/// millisecond, which needs a microphone and a chip in the earphone; sound from a Mac arrives far too late.
///
/// The lift measures quiet against the music's own loud parts, not against full scale, so it does the same
/// whatever the player's volume is, and it leaves the loud parts alone.
final class NoiseBlocker {
    static let maxLiftDB = 12.0
    private static let silence = -120.0

    private let rate: Double
    private let ease: Double

    // The lift
    private var liftGoal = 0.0
    private var lift = 0.0
    private var power = 0.0
    private let powerRise: Double
    private let powerFall: Double
    /// How loud the loud parts have been, in decibels.
    private var reference = NoiseBlocker.silence
    private var gain = 1.0
    private var gainStep = 0.0

    // The background sound
    private var wanted = BackgroundSound.off
    private var playing = BackgroundSound.off
    private var levelGoal = 0.0
    private var level = 0.0
    private var levelStep = 0.0
    private var random: UInt64 = 0x9E37_79B9_7F4A_7C15
    private var left: Voice
    private var right: Voice

    init(sampleRate: Double, ease: Double) {
        rate = sampleRate
        self.ease = ease
        powerRise = 1 - exp(-1 / (0.010 * sampleRate))
        powerFall = 1 - exp(-1 / (0.250 * sampleRate))
        left = Voice(sampleRate: sampleRate)
        right = Voice(sampleRate: sampleRate)
    }

    /// True while either part is on or still fading out.
    var isRunning: Bool { liftGoal > 0 || lift > 0 || gain != 1 || levelGoal > 0 || level > 0 }

    /// How loud the background sound is for a slider position. The ear hears little of a deep sound, so brown noise is
    /// played louder than rain to seem as loud: at the usual setting it sits just under the music instead of far below.
    static func loudness(_ amount: Double, _ sound: BackgroundSound = .rain) -> Double {
        let trim: Double
        switch sound {
        case .brown: trim = 5
        case .pink: trim = 2
        case .rain, .off: trim = 0
        }
        return amount <= 0 ? 0 : pow(10, (-50 + 30 * amount + trim) / 20)
    }

    func apply(_ s: AudioEffectSettings) {
        liftGoal = s.blockNoiseOn ? s.quietLift : 0
        wanted = s.blockNoiseOn && s.backgroundLevel > 0 ? s.background : .off
        levelGoal = wanted == .off ? 0 : Self.loudness(s.backgroundLevel, wanted)
    }

    /// One small step of the controls, `chunk` frames before the next.
    func step(chunk: Int) {
        let seconds = Double(chunk) / rate
        if lift != liftGoal {
            let gap = liftGoal - lift
            lift = abs(gap) < 0.002 ? liftGoal : lift + gap * ease
        }
        var goal = 1.0
        if lift > 0 {
            let now = power > 1e-12 ? 10 * log10(power) : Self.silence
            // Silence between songs says nothing about how loud the music is.
            if now > -65 {
                if reference <= Self.silence { reference = now }
                let time = now > reference ? 0.2 : 25.0
                reference += (now - reference) * (1 - exp(-seconds / time))
            }
            goal = pow(10, Self.boost(level: now, reference: reference) * lift / 20)
        } else {
            reference = Self.silence
            power = 0
        }
        if abs(goal - 1) < 1e-6 { goal = 1 }
        // Settling on exactly one, so that nothing is left running once it is off.
        if goal == 1 && abs(gain - 1) < 1e-6 { gain = 1 }
        gainStep = (goal - gain) / Double(chunk)

        // A different sound fades out before the next one fades in.
        if playing != wanted && level == 0 {
            playing = wanted
            left.clear()
            right.clear()
        }
        let target = playing == wanted ? levelGoal : 0
        if level != target {
            let most = Self.loudness(1, .brown) * seconds / 0.4
            let gap = target - level
            levelStep = max(-most, min(most, gap)) / Double(chunk)
            if abs(gap) < 1e-9 { level = target; levelStep = 0 }
        } else {
            levelStep = 0
        }
    }

    /// How many decibels a moment is raised: nothing near the loud parts, up to twelve far below them, and
    /// nothing again in near silence, where there would only be hiss to raise.
    static func boost(level: Double, reference: Double) -> Double {
        let below = reference - level
        guard below > 4 else { return 0 }
        let wanted = min(maxLiftDB, (below - 4) * 0.6)
        let audible = min(1, max(0, (level + 72) / 12))
        let near = min(1, max(0, (60 - below) / 15))
        return wanted * audible * near
    }

    /// Lifts one frame of the music.
    @inline(__always)
    func liftQuiet(_ l: inout Double, _ r: inout Double) {
        let now = (l * l + r * r) * 0.5
        power += (now - power) * (now > power ? powerRise : powerFall)
        gain += gainStep
        l *= gain
        r *= gain
    }

    var isLifting: Bool { liftGoal > 0 || lift > 0 || gain != 1 }
    var isPlayingSound: Bool { level > 0 || levelStep != 0 }

    /// Adds one frame of the background sound.
    @inline(__always)
    func addSound(_ l: inout Double, _ r: inout Double) {
        level = max(0, level + levelStep)
        l += left.next(playing, &random) * level
        r += right.next(playing, &random) * level
    }

    /// One ear's worth of the background sound. Each ear has its own, so it surrounds instead of sitting in the middle.
    private struct Voice {
        private let scale: Double
        private let brownLow: Double
        private let bassCut: Double
        private let rainLow: Double
        private let rainHigh: Double
        private let dropFade: Double
        private let dropChance: Double
        private let pink: (Double, Double, Double, Double, Double)
        private var p = (0.0, 0.0, 0.0, 0.0, 0.0)
        private var low = 0.0
        private var high = 0.0
        private var drop = 0.0

        init(sampleRate: Double) {
            func pole(_ f: Double) -> Double { 1 - exp(-2 * Double.pi * min(f, sampleRate * 0.4) / sampleRate) }
            // White noise spreads over the whole band, so a faster rate leaves less of it in any part of it.
            scale = (sampleRate / 48_000).squareRoot()
            brownLow = pole(200)
            bassCut = pole(30)
            rainLow = pole(500)
            rainHigh = pole(5_500)
            dropFade = exp(-1 / (0.004 * sampleRate))
            dropChance = 40 / sampleRate
            pink = (pole(20), pole(100), pole(500), pole(2_500), pole(12_000))
        }

        mutating func clear() {
            p = (0, 0, 0, 0, 0)
            low = 0
            high = 0
            drop = 0
        }

        @inline(__always)
        private static func white(_ random: inout UInt64) -> Double {
            random ^= random << 13
            random ^= random >> 7
            random ^= random << 17
            return Double(Int64(bitPattern: random)) / 9_223_372_036_854_775_808
        }

        /// The next sample, at a loudness of one whichever sound it is. The last factors were measured.
        @inline(__always)
        mutating func next(_ sound: BackgroundSound, _ random: inout UInt64) -> Double {
            let x = Self.white(&random) * scale
            switch sound {
            case .off:
                return 0
            case .brown:
                low += brownLow * (x - low)
                high += bassCut * (low - high)
                return (low - high) / 0.0614
            case .pink:
                p.0 += pink.0 * (x - p.0)
                p.1 += pink.1 * (x - p.1)
                p.2 += pink.2 * (x - p.2)
                p.3 += pink.3 * (x - p.3)
                p.4 += pink.4 * (x - p.4)
                let y = p.0 * 4.4721 + p.1 * 2 + p.2 * 0.8944 + p.3 * 0.4 + p.4 * 0.1826
                high += bassCut * (y - high)
                return (y - high) / 0.317
            case .rain:
                // A steady hiss with some forty small drops a second in it.
                drop *= dropFade
                if abs(Self.white(&random)) < dropChance {
                    let size = Self.white(&random)
                    drop = max(drop, size * size * 3)
                }
                let wet = x * (1 + drop)
                high += rainLow * (wet - high)
                low += rainHigh * (wet - high - low)
                return low / 0.375
            }
        }
    }
}
