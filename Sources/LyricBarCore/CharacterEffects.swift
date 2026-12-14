// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Four effects that change what the music sounds like rather than how loud each pitch is: lo-fi
/// (an old tape: band-limited, warm, a little unsteady), muffled (as if heard through a wall), a
/// vocal remover for singing along, and a stereo widener. They are built from one-pole filters,
/// so nothing here can ring or blow up, and each is faded in and out over a few hundredths of a
/// second, so switching one never clicks.
///
/// This works on the sound that is playing, in real time, and can do only what can be done to a
/// sound as it goes by. It cannot change the speed of a song: a slowed-down copy of live sound would
/// fall further behind with every second.
final class CharacterEffects {
    private let rate: Double
    private let ease: Double

    /// One effect's switch (a fade from 0 to 1 and back) and amount (which eases to its goal).
    private struct Fader {
        var mix = 0.0
        var on = false
        var amount = 0.0
        var amountGoal = 0.0

        /// Moves towards the goals; true on the step where the fade out reaches silence.
        mutating func step(mixStep: Double, ease: Double) -> Bool {
            var faded = false
            let goal = on ? 1.0 : 0.0
            if mix != goal {
                let gap = goal - mix
                mix = abs(gap) <= mixStep ? goal : mix + (gap > 0 ? mixStep : -mixStep)
                if mix == 0 { faded = true }
            }
            if amount != amountGoal {
                let gap = amountGoal - amount
                amount = abs(gap) < 0.0005 ? amountGoal : amount + gap * ease
            }
            return faded
        }

        mutating func set(on newOn: Bool, amount goal: Double) {
            // An effect that is off and silent starts at its amount instead of easing up to it.
            if newOn && !on && mix == 0 { amount = goal }
            on = newOn
            amountGoal = goal
        }
    }

    private var lofi = Fader()
    private var muffle = Fader()
    private var vocal = Fader()
    private var wide = Fader()

    // Lo-fi
    private let delayMask = 2047
    private let delayL: UnsafeMutablePointer<Double>
    private let delayR: UnsafeMutablePointer<Double>
    private var delayPos = 0
    private let baseDelay: Double
    private var wowPhase = 0.0
    private var flutterPhase = 0.0
    private let wowStep: Double
    private let flutterStep: Double
    private var lofiLowAlpha = 0.5
    private var lofiHighAlpha = 0.01
    private var lofiDrive = 1.0
    private var lofiComp = 1.0
    private var lofiWobble = 0.0
    private var hpL = 0.0, hpR = 0.0
    private var lp1L = 0.0, lp2L = 0.0, lp1R = 0.0, lp2R = 0.0

    // Muffled
    private var muffleAlpha = 0.5
    private var m1L = 0.0, m2L = 0.0, m3L = 0.0, m4L = 0.0
    private var m1R = 0.0, m2R = 0.0, m3R = 0.0, m4R = 0.0

    // Vocal remover: the middle of the picture, above the bass, is taken out.
    private let vocalAlpha: Double
    private var vLow1 = 0.0, vLow2 = 0.0

    // Widener: the highs of the side signal are raised.
    private let wideAlpha: Double
    private var sideLow = 0.0

    init(sampleRate: Double, ease: Double) {
        rate = sampleRate
        self.ease = ease
        delayL = UnsafeMutablePointer<Double>.allocate(capacity: 2048)
        delayL.initialize(repeating: 0, count: 2048)
        delayR = UnsafeMutablePointer<Double>.allocate(capacity: 2048)
        delayR.initialize(repeating: 0, count: 2048)
        baseDelay = 0.004 * sampleRate
        wowStep = 2 * Double.pi * 0.55 / sampleRate
        flutterStep = 2 * Double.pi * 6.2 / sampleRate
        vocalAlpha = Self.alpha(160, sampleRate)
        wideAlpha = Self.alpha(220, sampleRate)
    }

    deinit {
        delayL.deallocate()
        delayR.deallocate()
    }

    /// The smoothing of a one-pole filter whose corner is at `hertz`.
    private static func alpha(_ hertz: Double, _ rate: Double) -> Double {
        1 - exp(-2 * Double.pi * min(max(hertz, 5), rate * 0.45) / rate)
    }

    /// True while any of the four is on or still fading out.
    var isRunning: Bool {
        lofi.on || lofi.mix > 0 || muffle.on || muffle.mix > 0
            || vocal.on || vocal.mix > 0 || wide.on || wide.mix > 0
    }

    func apply(_ s: AudioEffectSettings) {
        lofi.set(on: s.lofiOn, amount: s.lofiAmount)
        muffle.set(on: s.muffleOn, amount: s.muffleAmount)
        vocal.set(on: s.vocalCutOn, amount: s.vocalCutAmount)
        wide.set(on: s.wideOn, amount: s.wideAmount)
    }

    /// One small step of the fades and amounts, and the filter corners that follow from them.
    func step(chunk: Int) {
        let mixStep = Double(chunk) / (0.06 * rate)
        if lofi.step(mixStep: mixStep, ease: ease) { clearLofi() }
        if muffle.step(mixStep: mixStep, ease: ease) { clearMuffle() }
        if vocal.step(mixStep: mixStep, ease: ease) { vLow1 = 0; vLow2 = 0 }
        if wide.step(mixStep: mixStep, ease: ease) { sideLow = 0 }

        if lofi.mix > 0 {
            let amount = lofi.amount
            // From a slightly dulled 12 kHz down to a small speaker's 2.8 kHz.
            lofiLowAlpha = Self.alpha(12_000 * pow(2_800.0 / 12_000.0, amount), rate)
            lofiHighAlpha = Self.alpha(60 + 90 * amount, rate)
            lofiDrive = 1 + 3.5 * amount
            lofiComp = pow(lofiDrive, 0.2) / lofiDrive
            lofiWobble = amount * 0.00055 * rate
        }
        if muffle.mix > 0 {
            // From a gentle 7 kHz roll-off to a closed door's 350 Hz.
            muffleAlpha = Self.alpha(7_000 * pow(0.05, muffle.amount), rate)
        }
    }

    private func clearLofi() {
        hpL = 0; hpR = 0
        lp1L = 0; lp2L = 0; lp1R = 0; lp2R = 0
        for i in 0..<2048 { delayL[i] = 0; delayR[i] = 0 }
    }

    private func clearMuffle() {
        m1L = 0; m2L = 0; m3L = 0; m4L = 0
        m1R = 0; m2R = 0; m3R = 0; m4R = 0
    }

    /// One frame.
    @inline(__always)
    func process(_ l: inout Double, _ r: inout Double) {
        if vocal.mix > 0 {
            let mid = (l + r) * 0.5
            vLow1 += vocalAlpha * (mid - vLow1)
            vLow2 += vocalAlpha * (vLow1 - vLow2)
            let k = vocal.amount * vocal.mix
            let high = (mid - vLow2) * k
            // What is taken out was part of the loudness: some of it is given back.
            let comp = 1 + 0.3 * k
            l = (l - high) * comp
            r = (r - high) * comp
        }

        if wide.mix > 0 {
            let side = (l - r) * 0.5
            sideLow += wideAlpha * (side - sideLow)
            let boost = (side - sideLow) * wide.amount * wide.mix * 1.4
            l += boost
            r -= boost
        }

        if lofi.mix > 0 {
            hpL += lofiHighAlpha * (l - hpL)
            hpR += lofiHighAlpha * (r - hpR)
            var xl = tanh((l - hpL) * lofiDrive) * lofiComp
            var xr = tanh((r - hpR) * lofiDrive) * lofiComp

            // A tape's speed wanders a little: a slow wow and a faster flutter.
            delayL[delayPos & delayMask] = xl
            delayR[delayPos & delayMask] = xr
            wowPhase += wowStep
            if wowPhase >= 2 * Double.pi { wowPhase -= 2 * Double.pi }
            flutterPhase += flutterStep
            if flutterPhase >= 2 * Double.pi { flutterPhase -= 2 * Double.pi }
            let wobble = (sin(wowPhase) + 0.16 * sin(flutterPhase)) * lofiWobble
            let delay = baseDelay + wobble
            xl = Self.read(delayL, delayPos, delay, delayMask)
            xr = Self.read(delayR, delayPos, delay, delayMask)
            delayPos = (delayPos + 1) & delayMask

            lp1L += lofiLowAlpha * (xl - lp1L)
            lp2L += lofiLowAlpha * (lp1L - lp2L)
            lp1R += lofiLowAlpha * (xr - lp1R)
            lp2R += lofiLowAlpha * (lp1R - lp2R)
            l += (lp2L - l) * lofi.mix
            r += (lp2R - r) * lofi.mix
        }

        if muffle.mix > 0 {
            let a = muffleAlpha
            m1L += a * (l - m1L); m2L += a * (m1L - m2L); m3L += a * (m2L - m3L); m4L += a * (m3L - m4L)
            m1R += a * (r - m1R); m2R += a * (m1R - m2R); m3R += a * (m2R - m3R); m4R += a * (m3R - m4R)
            l += (m4L - l) * muffle.mix
            r += (m4R - r) * muffle.mix
        }
    }

    /// The sample `delay` samples ago, between two when it falls between.
    private static func read(_ line: UnsafeMutablePointer<Double>, _ position: Int, _ delay: Double, _ mask: Int) -> Double {
        let whole = Int(delay)
        let fraction = delay - Double(whole)
        let a = line[(position - whole) & mask]
        let b = line[(position - whole - 1) & mask]
        return a + (b - a) * fraction
    }
}
