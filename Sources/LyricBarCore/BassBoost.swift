// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Makes the bass strong: held notes as much as drum hits, and on speakers that cannot play it.
///
/// - A low shelf raises everything below about 120 Hz, by up to 25 dB, and a little more at the moment a hit starts. It
///   raises quiet bass most: what is loud already only goes as far as it can without distorting.
/// - Overtones of the deepest notes are added. The ear puts the missing note back from them, which is how a small speaker
///   can sound deep. A Mac's own speakers get four times as much of them, and nothing below 60 Hz, which would only cost them power.
/// - A dip at 400 Hz keeps the voice clear of it all.
///
/// Measured as loudness to the ear, on 16 songs from ballads to a held 808 at the default 80%, through speakers like a
/// MacBook Pro's: the bass is 1.8 times as loud and the rest 0.92 times. The first version, in 0.7.73, raised hits only and
/// reached 1.16 times, and the +6 dB equalizer curve before it 1.04.
final class BassBoost {
    /// A state-variable filter, whose memory stays right while its gain moves.
    private struct Filter {
        var a1 = 0.0, a2 = 0.0, a3 = 0.0
        var s1L = 0.0, s2L = 0.0, s1R = 0.0, s2R = 0.0
        var bandL = 0.0, lowL = 0.0, bandR = 0.0, lowR = 0.0

        init(_ hertz: Double, damping: Double, rate: Double) {
            let g = tan(Double.pi * hertz / rate)
            a1 = 1 / (1 + g * (g + damping))
            a2 = g * a1
            a3 = g * a2
        }

        @inline(__always)
        mutating func take(_ l: Double, _ r: Double) {
            var v3 = l - s2L
            bandL = a1 * s1L + a2 * v3
            lowL = s2L + a2 * s1L + a3 * v3
            s1L = 2 * bandL - s1L
            s2L = 2 * lowL - s2L
            v3 = r - s2R
            bandR = a1 * s1R + a2 * v3
            lowR = s2R + a2 * s1R + a3 * v3
            s1R = 2 * bandR - s1R
            s2R = 2 * lowR - s2R
        }

        mutating func clear() { (s1L, s2L, s1R, s2R) = (0, 0, 0, 0) }
    }

    private let rate: Double
    private let ease: Double
    private var on = false
    private var small = false
    private var mix = 0.0
    private var amount = 0.0
    private var amountGoal = 0.0

    private static let flat = 2.0.squareRoot()
    private var shelf: Filter
    private var deep: Filter
    private var dip: Filter
    private static let dipDamping = 1.25

    // How loud the low end is: `fast` follows a hit, `slow` what it stands out from.
    private var fast = 0.0, slow = 0.0
    private let fastUp: Double, fastDown: Double, slowUp: Double, slowDown: Double

    // The overtones: the low end three times smoothed, its level, and the band the overtones are kept to.
    private var b1 = 0.0, b2 = 0.0, b3 = 0.0, level = 0.0, h1 = 0.0, h2 = 0.0, t1 = 0.0, t2 = 0.0
    private let toBass: Double, fromBass: Double, toVoice: Double, levelUp: Double, levelDown: Double

    // The gains, and where each is heading.
    private var bandGain = 0.0, lowGain = 0.0, dipGain = 0.0, cut = 0.0, overtones = 0.0, room = 1.0
    private var bandGoal = 0.0, lowGoal = 0.0, dipGoal = 0.0, cutGoal = 0.0, overtonesGoal = 0.0, roomGoal = 1.0
    private let glide: Double
    /// The most the added bass may reach, on its own.
    private static let ceiling = 0.7

    init(sampleRate: Double, ease: Double) {
        rate = sampleRate
        self.ease = ease
        func smooth(_ seconds: Double) -> Double { 1 - exp(-1 / (sampleRate * seconds)) }
        func alpha(_ hertz: Double) -> Double { 1 - exp(-2 * Double.pi * hertz / sampleRate) }
        shelf = Filter(120, damping: Self.flat, rate: sampleRate)
        deep = Filter(60, damping: Self.flat, rate: sampleRate)
        dip = Filter(400, damping: Self.dipDamping, rate: sampleRate)
        fastUp = smooth(0.001)
        fastDown = smooth(0.07)
        slowUp = smooth(0.3)
        slowDown = smooth(0.8)
        toBass = alpha(130)
        fromBass = alpha(90)
        toVoice = alpha(450)
        levelUp = smooth(0.002)
        levelDown = smooth(0.06)
        glide = smooth(0.002)
    }

    /// True while it is on or still fading out.
    var isRunning: Bool { on || mix > 0 }

    func apply(_ s: AudioEffectSettings) {
        on = s.bassOn && s.bassAmount > 0
        small = s.onSmallSpeakers
        amountGoal = s.bassAmount
        if on && mix == 0 { amount = amountGoal }
    }

    /// One small step of the fade, and the gains that follow from how loud the low end is now.
    func step(chunk: Int) {
        let mixStep = Double(chunk) / (0.06 * rate)
        let goal = on ? 1.0 : 0.0
        if mix != goal {
            let gap = goal - mix
            mix = abs(gap) <= mixStep ? goal : mix + (gap > 0 ? mixStep : -mixStep)
            if mix == 0 {
                shelf.clear()
                deep.clear()
                dip.clear()
                (fast, slow, level, b1, b2, b3) = (0, 0, 0, 0, 0, 0)
                (h1, h2, t1, t2) = (0, 0, 0, 0)
                (bandGain, lowGain, dipGain, cut, overtones, room) = (0, 0, 0, 0, 0, 1)
            }
        }
        guard mix > 0 else { return }
        amount += (amountGoal - amount) * ease
        let much = amount * mix
        let jump = fast > 1e-5 ? min(1, max(0, (fast - 1.3 * slow) / fast) * 2.5) : 0
        var decibels = (25 + 7 * jump) * much
        if fast > 1e-4 { decibels = min(decibels, 20 * log10(1.2 / fast + 1)) }
        let A = pow(10, decibels / 40)
        bandGoal = Self.flat * (A - 1)
        lowGoal = A * A - 1
        let D = pow(10, -6 * much / 20)
        dipGoal = Self.dipDamping * (D - 1)
        cutGoal = small ? mix : 0
        overtonesGoal = (small ? 10 : 2.5) * much
        roomGoal = pow(10, -much / 20)
    }

    /// One frame.
    @inline(__always)
    func process(_ l: inout Double, _ r: inout Double) {
        room += glide * (roomGoal - room)
        bandGain += glide * (bandGoal - bandGain)
        lowGain += glide * (lowGoal - lowGain)
        dipGain += glide * (dipGoal - dipGain)
        cut += glide * (cutGoal - cut)
        overtones += glide * (overtonesGoal - overtones)
        l *= room
        r *= room

        // The overtones, in proportion to the bass whatever its level: both halves of the wave turned the same way give
        // the even ones, its top cut off the odd ones.
        b1 += toBass * ((l + r) * 0.5 - b1)
        b2 += toBass * (b1 - b2)
        b3 += toBass * (b2 - b3)
        let size = abs(b3)
        level += (size > level ? levelUp : levelDown) * (size - level)
        let edge = 0.35 * level
        var h = size + min(max(b3, -edge), edge)
        h1 += fromBass * (h - h1)
        h -= h1
        h2 += fromBass * (h - h2)
        h -= h2
        t1 += toVoice * (h - t1)
        t2 += toVoice * (t1 - t2)

        deep.take(l, r)
        l -= cut * (Self.flat * deep.bandL + deep.lowL)
        r -= cut * (Self.flat * deep.bandR + deep.lowR)

        shelf.take(l, r)
        let now = abs(shelf.lowL + shelf.lowR) * 0.5 + abs(shelf.bandL + shelf.bandR) * Self.flat * 0.25
        fast += (now > fast ? fastUp : fastDown) * (now - fast)
        slow += (now > slow ? slowUp : slowDown) * (now - slow)
        // Deep sound has no direction, so most of what is added goes to both sides alike.
        let addL = bandGain * shelf.bandL + lowGain * shelf.lowL
        let addR = bandGain * shelf.bandR + lowGain * shelf.lowR
        let both = (addL + addR) * 0.35 + overtones * t2

        dip.take(l, r)
        l += dipGain * dip.bandL + Self.ceiling * tanh((addL * 0.3 + both) / Self.ceiling)
        r += dipGain * dip.bandR + Self.ceiling * tanh((addR * 0.3 + both) / Self.ceiling)
    }
}
