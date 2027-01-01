// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Three effects for films, shows and games, which ordinary stereo carries more of than two speakers let out:
///
/// * **Surround.** In a stereo film the speech and whatever is on screen sit in the middle (the same in both channels),
///   and the room, the crowd and the music sit in what is different between them. That difference is what a cinema
///   sends to the speakers around the seats, so it is taken out, held back by about the time sound needs to cross a
///   room, made different for each ear and played around what comes from the front. A little of the middle comes back
///   as first reflections off side walls, so that a mono film opens up too.
/// * **Clear voices.** Speech comes and goes several times a second and stands in the middle; rooms, engines and most
///   film music do neither. So the middle is cut into eight bands, and each is let through as far as it rises above
///   what was there before and above what the sides hold. The sides are turned down a little too.
/// * **Late night.** Quiet speech comes up and loud scenes come down, so nobody has to hold the remote.
///
/// Each fades in and out over a few hundredths of a second, so switching one never clicks.
final class MovieEffects {
    private let rate: Double
    private let ease: Double

    private struct Fader {
        var mix = 0.0, on = false, amount = 0.0, goal = 0.0

        mutating func set(on newOn: Bool, amount value: Double) {
            if newOn && !on && mix == 0 { amount = value }
            on = newOn
            goal = value
        }

        /// True on the step where the fade out reaches silence.
        mutating func step(_ mixStep: Double, _ ease: Double) -> Bool {
            amount += (goal - amount) * ease
            let end = on ? 1.0 : 0.0
            guard mix != end else { return false }
            let gap = end - mix
            mix = abs(gap) <= mixStep ? end : mix + (gap > 0 ? mixStep : -mixStep)
            return mix == 0
        }
    }

    private var surround = Fader(), voice = Fader(), night = Fader()

    // What is held back: the sides in one line, the middle in the other.
    private let size = 8_192
    private let sideLine: UnsafeMutablePointer<Double>
    private let midLine: UnsafeMutablePointer<Double>
    private var at = 0
    private let sideDelay: (Int, Int)
    private let taps: [(left: Int, right: Int, gain: Double)]
    private var spreadL: Spread, spreadR: Spread
    private let highPass: Double, lowPass: Double
    private var sideLow = 0.0, sideTop = 0.0, midLow = 0.0, midTop = 0.0
    private var sideGain = 0.0, aroundGain = 0.0, wallGain = 0.0, frontGain = 1.0

    private var bands: [VoiceBand]
    private var presence: Bell
    private var voiceSides = 1.0, voiceMiddle = 1.0

    private var level = 0.0
    private var gainDB = 0.0, nightGain = 1.0
    private let attack: Double, release: Double

    init(sampleRate: Double, ease: Double) {
        rate = sampleRate
        self.ease = ease
        sideLine = UnsafeMutablePointer<Double>.allocate(capacity: size)
        sideLine.initialize(repeating: 0, count: size)
        midLine = UnsafeMutablePointer<Double>.allocate(capacity: size)
        midLine.initialize(repeating: 0, count: size)
        let longest = size - 1
        func frames(_ ms: Double) -> Int { min(longest, Int(ms / 1000 * sampleRate)) }
        sideDelay = (frames(14.3), frames(17.9))
        taps = [(frames(9.7), frames(11.3), 0.5), (frames(16.1), frames(19.9), 0.4), (frames(26.3), frames(23.1), 0.32), (frames(35.9), frames(39.7), 0.24)]
        spreadL = Spread([3.1, 5.3, 8.9].map(frames))
        spreadR = Spread([3.7, 6.1, 7.9].map(frames))
        highPass = Self.alpha(160, sampleRate)
        lowPass = Self.alpha(7_500, sampleRate)
        presence = Bell(hertz: 2_900, q: 0.75, rate: sampleRate)
        bands = [180, 310, 530, 900, 1_550, 2_650, 4_500, 7_600].map { VoiceBand(hertz: $0, rate: sampleRate) }
        attack = 1 - exp(-1 / (0.004 * sampleRate))
        release = 1 - exp(-1 / (0.35 * sampleRate))
    }

    deinit {
        sideLine.deallocate()
        midLine.deallocate()
    }

    private static func alpha(_ hertz: Double, _ rate: Double) -> Double {
        1 - exp(-2 * Double.pi * min(hertz, rate * 0.45) / rate)
    }

    var isRunning: Bool { surround.on || surround.mix > 0 || voice.on || voice.mix > 0 }
    var isLevelling: Bool { night.on || night.mix > 0 }

    func apply(_ s: AudioEffectSettings) {
        surround.set(on: s.surroundOn, amount: s.surroundAmount)
        voice.set(on: s.voiceOn, amount: s.voiceAmount)
        night.set(on: s.nightOn, amount: s.nightAmount)
    }

    func step(chunk: Int) {
        let mixStep = Double(chunk) / (0.06 * rate)
        if surround.step(mixStep, ease) { clearRoom() }
        if voice.step(mixStep, ease) { presence.clear(); for i in bands.indices { bands[i].clear() } }
        if night.step(mixStep, ease) { level = 0; gainDB = 0; nightGain = 1 }
        if surround.mix > 0 {
            let a = surround.amount * surround.mix
            sideGain = 0.6 * a
            aroundGain = 1.15 * a
            wallGain = 0.26 * a
            // Room for what is added, so a loud scene does not have to be pushed down.
            frontGain = pow(10, -1.6 * a / 20)
        }
        if voice.mix > 0 {
            let a = voice.amount * voice.mix
            presence.set(3 * a)
            let lowest = pow(10, -13 * a / 20)
            for i in bands.indices { bands[i].step(lowest: lowest, seconds: Double(chunk) / rate) }
            // With surround on, the sides are what is played around the seats, and stay.
            voiceSides = pow(10, -9 * a * (1 - surround.amount * surround.mix) / 20)
            voiceMiddle = pow(10, 2.5 * a / 20)
        }
        if night.mix > 0 {
            // Fifteen decibels under full is left as it is. Quieter comes up, louder comes down, by this share of the distance.
            let now = 20 * log10(max(level, 1e-7))
            let share = 0.72 * night.amount
            var wanted = min(14, max(-20, (Self.calm - now) * share))
            // Silence and hiss stay where they are.
            if wanted > 0 { wanted *= min(1, max(0, (now + 66) / 14)) }
            gainDB += (wanted - gainDB) * (wanted < gainDB ? 0.5 : 0.02)
            nightGain = pow(10, gainDB * night.mix / 20)
        }
    }

    private static let calm = -15.0

    private func clearRoom() {
        for i in 0..<size { sideLine[i] = 0; midLine[i] = 0 }
        spreadL.clear()
        spreadR.clear()
        (sideLow, sideTop, midLow, midTop) = (0, 0, 0, 0)
    }

    /// One frame of surround and clear voices.
    @inline(__always)
    func process(_ l: inout Double, _ r: inout Double) {
        if voice.mix > 0 {
            var mid = (l + r) * 0.5
            let side = (l - r) * 0.5
            var less = 0.0
            for i in bands.indices { less += bands[i].process(mid, side) }
            mid = presence.process(mid - less) * voiceMiddle
            l = mid + side * voiceSides
            r = mid - side * voiceSides
        }
        if surround.mix > 0 {
            let mid = (l + r) * 0.5, side = (l - r) * 0.5
            // Without the bass, which has no direction, and without the very top, which would give the place of a speaker away.
            sideLow += highPass * (side - sideLow)
            sideTop += lowPass * (side - sideLow - sideTop)
            midLow += highPass * (mid - midLow)
            midTop += lowPass * (mid - midLow - midTop)
            let mask = size - 1
            sideLine[at] = sideTop
            midLine[at] = midTop
            let aroundL = spreadL.process(sideLine[(at - sideDelay.0) & mask])
            let aroundR = spreadR.process(sideLine[(at - sideDelay.1) & mask])
            var wallL = 0.0, wallR = 0.0
            for tap in taps {
                wallL += midLine[(at - tap.left) & mask] * tap.gain
                wallR += midLine[(at - tap.right) & mask] * tap.gain
            }
            at = (at + 1) & mask
            l = l * frontGain + sideTop * sideGain + aroundL * aroundGain + wallL * wallGain
            r = r * frontGain - sideTop * sideGain - aroundR * aroundGain + wallR * wallGain
        }
    }

    /// One frame of late night, after everything that changes how loud the sound is.
    @inline(__always)
    func even(_ l: inout Double, _ r: inout Double) {
        let power = (l * l + r * r) * 0.5
        // The level of the last moment: up at once, down slowly.
        let now = power.squareRoot() * 1.2
        level += (now > level ? attack : release) * (now - level)
        l *= nightGain
        r *= nightGain
    }

    /// A few all-pass filters in a row: every pitch as loud as before, at slightly different moments.
    private struct Spread {
        private var lines: [[Double]]
        private var places: [Int]
        init(_ lengths: [Int]) {
            lines = lengths.map { [Double](repeating: 0, count: max(1, $0)) }
            places = lengths.map { _ in 0 }
        }

        mutating func clear() {
            for i in lines.indices { for j in lines[i].indices { lines[i][j] = 0 } }
        }

        @inline(__always)
        mutating func process(_ input: Double) -> Double {
            var x = input
            for i in lines.indices {
                let held = lines[i][places[i]]
                let into = x + held * 0.55
                lines[i][places[i]] = into
                x = held - into * 0.55
                places[i] += 1
                if places[i] >= lines[i].count { places[i] = 0 }
            }
            return x
        }
    }

    /// One band of the middle, turned down while there is nothing in it but what is always there.
    private struct VoiceBand {
        private let k: Double, a1: Double, a2: Double, a3: Double
        private var m1 = 0.0, m2 = 0.0, s1 = 0.0, s2 = 0.0
        private var middle = 0.0, sides = 0.0, floor = 0.0
        private var less = 0.0
        private let follow: Double

        init(hertz: Double, rate: Double) {
            let g = tan(Double.pi * min(hertz, rate * 0.45) / rate)
            k = 1 / 1.75
            a1 = 1 / (1 + g * (g + k))
            a2 = g * a1
            a3 = g * a2
            follow = 1 - exp(-1 / (0.012 * rate))
        }

        mutating func clear() { (m1, m2, s1, s2, middle, sides, floor, less) = (0, 0, 0, 0, 0, 0, 0, 0) }

        /// What is always there, and from it how much of the band is taken away.
        mutating func step(lowest: Double, seconds: Double) {
            if floor == 0 { floor = middle }
            // It follows down in a twentieth of a second and up by three decibels in a second, so a word never becomes it.
            floor = middle < floor ? floor + (middle - floor) * min(1, seconds / 0.05) : min(middle, floor * pow(10, 0.3 * seconds))
            let other = 2 * floor + 1.2 * sides + 1e-12
            let share = middle / (middle + other)
            let gain = max(lowest, min(1, share * 1.35))
            let goal = 1 - gain
            // Opens at once for a word and closes gently after it.
            less += (goal - less) * min(1, seconds / (goal < less ? 0.006 : 0.09))
        }

        /// What to take away from the middle in this band.
        @inline(__always)
        mutating func process(_ mid: Double, _ side: Double) -> Double {
            var v3 = mid - m2
            var v1 = a1 * m1 + a2 * v3
            var v2 = m2 + a2 * m1 + a3 * v3
            m1 = 2 * v1 - m1
            m2 = 2 * v2 - m2
            let inBand = v1 * k
            v3 = side - s2
            v1 = a1 * s1 + a2 * v3
            v2 = s2 + a2 * s1 + a3 * v3
            s1 = 2 * v1 - s1
            s2 = 2 * v2 - s2
            let besides = v1 * k
            middle += follow * (inBand * inBand - middle)
            sides += follow * (besides * besides - sides)
            // Neighbouring bands overlap: together they make the whole.
            return inBand * less * 0.72
        }
    }

    /// One bell-shaped band that can be moved while sound goes through it.
    private struct Bell {
        private let g: Double, q: Double
        private var k = 1.0, a1 = 1.0, a2 = 0.0, a3 = 0.0, m1 = 0.0
        private var s1 = 0.0, s2 = 0.0, set = 999.0

        init(hertz: Double, q: Double, rate: Double) {
            g = tan(Double.pi * min(hertz, rate * 0.45) / rate)
            self.q = q
        }

        mutating func set(_ gainDB: Double) {
            guard abs(gainDB - set) > 0.001 else { return }
            set = gainDB
            let A = pow(10, gainDB / 40)
            k = 1 / (q * A)
            a1 = 1 / (1 + g * (g + k))
            a2 = g * a1
            a3 = g * a2
            m1 = k * (A * A - 1)
        }

        mutating func clear() { s1 = 0; s2 = 0 }

        @inline(__always)
        mutating func process(_ x: Double) -> Double {
            let v3 = x - s2
            let v1 = a1 * s1 + a2 * v3
            let v2 = s2 + a2 * s1 + a3 * v3
            s1 = 2 * v1 - s1
            s2 = 2 * v2 - s2
            return x + m1 * v1
        }
    }
}
