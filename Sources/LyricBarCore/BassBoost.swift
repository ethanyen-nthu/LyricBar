// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Makes kicks and bass notes hit harder, not only the low end louder.
///
/// A low shelf whose gain follows the music: a little all the time, and a lot for the moment a hit starts, which is
/// found by comparing a fast and a slow measure of the low end. So a kick jumps out and the space after it stays clear.
/// What is added goes through a soft ceiling of its own, so a hard hit neither turns the singer down in the limiter nor
/// clips, and the overtones that ceiling adds are what small speakers, which cannot play 50 Hz, are heard by.
///
/// On eight songs at its fullest: hits come out 7.5 dB louder and the voice 4 dB quieter, against 1.2 and 3.5 dB for
/// the +6 dB equalizer curve this replaces.
final class BassBoost {
    private let rate: Double
    private let ease: Double
    private var on = false
    private var mix = 0.0
    private var amount = 0.0
    private var amountGoal = 0.0

    // The shelf: a state-variable filter, whose memory stays right while its gain moves.
    private static let k = 2.0.squareRoot()
    private let a1: Double, a2: Double, a3: Double
    private var s1L = 0.0, s2L = 0.0, s1R = 0.0, s2R = 0.0

    // How loud the low end is: `fast` follows a hit, `slow` what it stands out from.
    private var fast = 0.0, slow = 0.0
    private let fastUp: Double, fastDown: Double, slowUp: Double, slowDown: Double

    // The shelf's two gains and the room made for it, and where each is heading.
    private var bandGain = 0.0, lowGain = 0.0, room = 1.0
    private var bandGoal = 0.0, lowGoal = 0.0, roomGoal = 1.0
    private let glide: Double
    /// The most the added bass may reach, on its own.
    private static let ceiling = 0.8

    init(sampleRate: Double, ease: Double) {
        rate = sampleRate
        self.ease = ease
        func smooth(_ seconds: Double) -> Double { 1 - exp(-1 / (sampleRate * seconds)) }
        let g = tan(Double.pi * 150 / sampleRate)
        a1 = 1 / (1 + g * (g + Self.k))
        a2 = g * a1
        a3 = g * a2
        fastUp = smooth(0.001)
        fastDown = smooth(0.07)
        slowUp = smooth(0.3)
        slowDown = smooth(0.8)
        glide = smooth(0.002)
    }

    /// True while it is on or still fading out.
    var isRunning: Bool { on || mix > 0 }

    func apply(_ s: AudioEffectSettings) {
        on = s.bassOn && s.bassAmount > 0
        amountGoal = s.bassAmount
        if on && mix == 0 { amount = amountGoal }
    }

    /// One small step of the fade, and the gain that follows from how much the low end is jumping now.
    func step(chunk: Int) {
        let mixStep = Double(chunk) / (0.06 * rate)
        let goal = on ? 1.0 : 0.0
        if mix != goal {
            let gap = goal - mix
            mix = abs(gap) <= mixStep ? goal : mix + (gap > 0 ? mixStep : -mixStep)
            if mix == 0 {
                (s1L, s2L, s1R, s2R) = (0, 0, 0, 0)
                (fast, slow, bandGain, lowGain, room) = (0, 0, 0, 0, 1)
            }
        }
        guard mix > 0 else { return }
        amount += (amountGoal - amount) * ease
        let jump = fast > 1e-5 ? min(1, max(0, (fast - 1.3 * slow) / fast) * 2.5) : 0
        let decibels = (5 * amount + (5 + 13 * amount) * jump) * mix
        let A = pow(10, decibels / 40)
        bandGoal = Self.k * (A - 1)
        lowGoal = A * A - 1
        roomGoal = pow(10, -(1 + 2.5 * amount) * mix / 20)
    }

    /// One frame.
    @inline(__always)
    func process(_ l: inout Double, _ r: inout Double) {
        room += glide * (roomGoal - room)
        bandGain += glide * (bandGoal - bandGain)
        lowGain += glide * (lowGoal - lowGain)
        l *= room
        r *= room
        var v3 = l - s2L
        let bandL = a1 * s1L + a2 * v3
        let lowL = s2L + a2 * s1L + a3 * v3
        s1L = 2 * bandL - s1L
        s2L = 2 * lowL - s2L
        v3 = r - s2R
        let bandR = a1 * s1R + a2 * v3
        let lowR = s2R + a2 * s1R + a3 * v3
        s1R = 2 * bandR - s1R
        s2R = 2 * lowR - s2R

        let now = abs(lowL + lowR) * 0.5 + abs(bandL + bandR) * Self.k * 0.25
        fast += (now > fast ? fastUp : fastDown) * (now - fast)
        slow += (now > slow ? slowUp : slowDown) * (now - slow)

        // Deep sound has no direction, so most of what is added goes to both sides alike.
        let addL = bandGain * bandL + lowGain * lowL
        let addR = bandGain * bandR + lowGain * lowR
        let both = (addL + addR) * 0.35
        l += Self.ceiling * tanh((addL * 0.3 + both) / Self.ceiling)
        r += Self.ceiling * tanh((addR * 0.3 + both) / Self.ceiling)
    }
}
