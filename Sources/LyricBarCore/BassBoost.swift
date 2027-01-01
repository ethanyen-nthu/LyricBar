// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Brings out the beat: kick drums and the start of every bass note, over a bass line that is full and does not cover them.
///
/// Raising the low end as a whole (every version up to 0.7.77) raised held notes more than drums, which have less of their
/// sound down there, so the beat stood out less than in the song itself. Here the two are told apart.
///
/// - The sound is split at 170 Hz, steeply (48 dB an octave). A hit, which is the low end jumping far above what it was a moment
///   ago, is raised by up to 24 dB for as long as a drum lasts. What is held is raised by up to 18 dB, and only to
///   about the level of the rest of the music.
/// - The snap of the beater or the string, above 1.8 kHz, is raised with it, most when it comes with a low hit.
/// - The rest is turned down by up to 5 dB, by the same amount all the time, which makes the room the hits need.
/// - The bass is held to the room the rest leaves, looking 6 ms ahead. So it is always the bass that gives way.
/// - Overtones of the deepest notes are added. The ear puts the missing note back from them, which is how a small speaker
///   can sound deep. A Mac's own speakers get four times as much of them, and nothing below 70 Hz, which would only cost them power.
///
/// On 12 songs through a filter like a MacBook Pro's speakers, a hit stands 8.6 dB above the bass that follows it. The version
/// in 0.7.77 made that 6.0 dB at 80%, this one 10. Against the voice and the other instruments hits are 5.9 dB stronger than in the
/// song at 80%, and held bass 4.7 dB.
final class BassBoost {
    /// A state-variable filter, whose memory stays right while its gain moves.
    private struct Filter {
        var a1 = 0.0, a2 = 0.0, a3 = 0.0, damping = 0.0
        var s1L = 0.0, s2L = 0.0, s1R = 0.0, s2R = 0.0

        init(_ hertz: Double, damping: Double, rate: Double) {
            let g = tan(Double.pi * hertz / rate)
            self.damping = damping
            a1 = 1 / (1 + g * (g + damping))
            a2 = g * a1
            a3 = g * a2
        }

        /// The band and the low part of each side.
        @inline(__always)
        private mutating func take(_ l: Double, _ r: Double) -> (bandL: Double, lowL: Double, bandR: Double, lowR: Double) {
            let vL = l - s2L
            let bandL = a1 * s1L + a2 * vL
            let lowL = s2L + a2 * s1L + a3 * vL
            s1L = 2 * bandL - s1L
            s2L = 2 * lowL - s2L
            let vR = r - s2R
            let bandR = a1 * s1R + a2 * vR
            let lowR = s2R + a2 * s1R + a3 * vR
            s1R = 2 * bandR - s1R
            s2R = 2 * lowR - s2R
            return (bandL, lowL, bandR, lowR)
        }

        @inline(__always)
        mutating func low(_ l: inout Double, _ r: inout Double) {
            let p = take(l, r)
            l = p.lowL
            r = p.lowR
        }

        /// Without its low part, `much` of the way.
        @inline(__always)
        mutating func high(_ l: inout Double, _ r: inout Double, much: Double = 1) {
            let p = take(l, r)
            l -= much * (damping * p.bandL + p.lowL)
            r -= much * (damping * p.bandR + p.lowR)
        }

        mutating func clear() { (s1L, s2L, s1R, s2R) = (0, 0, 0, 0) }
    }

    /// Two fourth-order Butterworth filters in a row: with its opposite it adds up to the same loudness at every pitch.
    private struct Steep {
        var a: Filter, b: Filter, c: Filter, d: Filter

        init(_ hertz: Double, rate: Double) {
            a = Filter(hertz, damping: 1.847759, rate: rate)
            b = Filter(hertz, damping: 0.765367, rate: rate)
            c = a
            d = b
        }

        @inline(__always)
        mutating func low(_ l: inout Double, _ r: inout Double) {
            a.low(&l, &r)
            b.low(&l, &r)
            c.low(&l, &r)
            d.low(&l, &r)
        }

        @inline(__always)
        mutating func high(_ l: inout Double, _ r: inout Double) {
            a.high(&l, &r)
            b.high(&l, &r)
            c.high(&l, &r)
            d.high(&l, &r)
        }

        mutating func clear() {
            a.clear()
            b.clear()
            c.clear()
            d.clear()
        }
    }

    private let rate: Double
    private let ease: Double
    private var on = false
    private var small = false
    private var mix = 0.0
    private var amount = 0.0
    private var amountGoal = 0.0

    private var under: Steep
    private var over: Steep
    private var deep: Filter

    // How loud the low end is, heard ahead of the steep filters: `fast` follows a hit, `slow` what it stands out from, and
    // `held` what is there all the time.
    private var others = 0.0
    private var hitWait = 0
    private let hitKeep: Int
    private var e1 = 0.0, e2 = 0.0, fast = 0.0, lag = 0.0, steady = 0.0, hit = 0.0
    private let fastUp: Double, fastDown: Double, lagUp: Double, lagDown: Double, steadyUp: Double, steadyDown: Double, hitFall: Double

    // The snap of a drum: the same for what is above 1.8 kHz.
    private var c1L = 0.0, c1R = 0.0, c2L = 0.0, c2R = 0.0, snapFast = 0.0, snapLag = 0.0, snap = 0.0
    private let toSnap: Double, snapUp: Double, snapDown: Double, snapLagUp: Double, snapFall: Double
    private var hitLift = 1.0, hitLiftGoal = 1.0, snapLift = 0.0, snapLiftGoal = 0.0

    // The overtones: the low end three times smoothed, its level, and the band the overtones are kept to.
    private var b1 = 0.0, b2 = 0.0, b3 = 0.0, level = 0.0, h1 = 0.0, h2 = 0.0, t1 = 0.0, t2 = 0.0
    private let toBass: Double, fromBass: Double, toVoice: Double, levelUp: Double, levelDown: Double

    // The gains, and where each is heading.
    private var lift = 1.0, room = 1.0, cut = 0.0, overtones = 0.0, wet = 0.0
    private var liftGoal = 1.0, roomGoal = 1.0, cutGoal = 0.0, overtonesGoal = 0.0
    private let glide: Double

    /// The bass may always have this much of full scale, whatever the rest takes, both together this much, and the
    /// bass this much when it is alone.
    private static let least = 0.9, most = 1.2, alone = 0.95
    /// Above this the sum eases to full scale. Only the tops of a few waves get there.
    private static let knee = 0.7

    /// In decibels: how far what is held is raised at most, and a hit on top of it, and the snap of a drum. And how much
    /// of full scale held bass may take.
    private static let heldLift = 18.0, hitLiftMost = 24.0, snapMost = 12.0, heldTop = 0.25, beside = 0.45, restDown = -5.0

    // Holding the bass to its room: what waits for the look ahead, the gain each frame needs, and the lowest of them, kept
    // as a queue in which every gain is higher than the one before it.
    private let ahead: Int
    private let waiting: UnsafeMutablePointer<Double>   // rest left, right, bass left, right
    private let held: UnsafeMutablePointer<Double>
    private let queueGain: UnsafeMutablePointer<Double>
    private let queueTime: UnsafeMutablePointer<Int>
    private var queueStart = 0, queueCount = 0
    private var time = 0
    private var position = 0
    private var sum: Double
    private var hold = 1.0
    private let letGo: Double
    private var restPeak = 0.0, bassPeak = 0.0
    private let restFall: Double, bassFall: Double
    private var bassWait = 0
    private let bassKeep: Int

    init(sampleRate: Double, ease: Double) {
        rate = sampleRate
        self.ease = ease
        func smooth(_ seconds: Double) -> Double { 1 - exp(-1 / (sampleRate * seconds)) }
        func alpha(_ hertz: Double) -> Double { 1 - exp(-2 * Double.pi * hertz / sampleRate) }
        under = Steep(170, rate: sampleRate)
        over = under
        deep = Filter(70, damping: 2.0.squareRoot(), rate: sampleRate)
        fastUp = smooth(0.002)
        fastDown = smooth(0.05)
        lagUp = smooth(0.045)
        lagDown = smooth(0.12)
        steadyUp = smooth(0.25)
        steadyDown = smooth(0.25)
        hitKeep = Int(sampleRate * 0.03)
        hitFall = exp(-1 / (sampleRate * 0.05))
        toSnap = alpha(1_800)
        snapUp = smooth(0.0007)
        snapDown = smooth(0.012)
        snapLagUp = smooth(0.02)
        snapFall = exp(-1 / (sampleRate * 0.018))
        toBass = alpha(120)
        fromBass = alpha(90)
        toVoice = alpha(300)
        levelUp = smooth(0.004)
        levelDown = smooth(0.08)
        glide = smooth(0.006)
        letGo = smooth(0.1)
        restFall = exp(-1 / (sampleRate * 0.12))
        bassFall = exp(-1 / (sampleRate * 0.03))
        bassKeep = Int(sampleRate * 0.012)
        ahead = max(8, Int(sampleRate * 0.006))
        waiting = .allocate(capacity: ahead * 4)
        waiting.initialize(repeating: 0, count: ahead * 4)
        held = .allocate(capacity: ahead)
        held.initialize(repeating: 1, count: ahead)
        queueGain = .allocate(capacity: ahead)
        queueGain.initialize(repeating: 1, count: ahead)
        queueTime = .allocate(capacity: ahead)
        queueTime.initialize(repeating: 0, count: ahead)
        sum = Double(ahead)
    }

    deinit {
        waiting.deallocate()
        held.deallocate()
        queueGain.deallocate()
        queueTime.deallocate()
    }

    /// True while it is on or still fading out.
    var isRunning: Bool { on || mix > 0 }

    func apply(_ s: AudioEffectSettings) {
        on = s.bassOn && s.bassAmount > 0
        small = s.onSmallSpeakers
        amountGoal = s.bassAmount
        if on && mix == 0 { amount = amountGoal }
    }

    private func clear() {
        under.clear()
        over.clear()
        deep.clear()
        (others, hitWait) = (0, 0)
        (e1, e2, fast, lag, steady, hit) = (0, 0, 0, 0, 0, 0)
        (c1L, c1R, c2L, c2R, snapFast, snapLag, snap) = (0, 0, 0, 0, 0, 0, 0)
        (hitLift, hitLiftGoal, snapLift, snapLiftGoal) = (1, 1, 0, 0)
        (level, b1, b2, b3) = (0, 0, 0, 0)
        (h1, h2, t1, t2) = (0, 0, 0, 0)
        (lift, room, cut, overtones, wet) = (1, 1, 0, 0, 0)
        (restPeak, bassPeak, bassWait) = (0, 0, 0)
        for i in 0..<(ahead * 4) { waiting[i] = 0 }
        for i in 0..<ahead { held[i] = 1 }
        (queueStart, queueCount, time, position) = (0, 0, 0, 0)
        sum = Double(ahead)
        hold = 1
    }

    /// One small step of the fade, and the gains that follow from how loud the low end is now.
    func step(chunk: Int) {
        let mixStep = Double(chunk) / (0.06 * rate)
        let goal = on ? 1.0 : 0.0
        if mix != goal {
            let gap = goal - mix
            mix = abs(gap) <= mixStep ? goal : mix + (gap > 0 ? mixStep : -mixStep)
            if mix == 0 { clear() }
        }
        guard mix > 0 else { return }
        amount += (amountGoal - amount) * ease
        // What is held is raised only so far that a hit still has room to stand out from it.
        let wanted = pow(10, Self.heldLift * amount / 20)
        // Beside other music it comes up to that music; alone, to a good level of its own.
        let company = min(1, others / max(1e-5, 0.5 * steady))
        let top = Self.heldTop
        let full = top * (1 - company) + min(top, Self.beside * others) * company
        liftGoal = steady > 1e-5 ? max(min(1, wanted), min(wanted, full / steady)) : wanted
        hitLiftGoal = pow(10, Self.hitLiftMost * amount / 20)
        snapLiftGoal = pow(10, Self.snapMost * amount / 20) - 1
        roomGoal = pow(10, Self.restDown * amount * amount.squareRoot() / 20)
        cutGoal = small ? 1 : 0
        overtonesGoal = (small ? 12 : 3) * amount
        // Over a long time the running total would drift.
        if position < chunk {
            sum = 0
            for i in 0..<ahead { sum += held[i] }
        }
    }

    /// One frame.
    @inline(__always)
    func process(_ l: inout Double, _ r: inout Double) {
        lift += glide * (liftGoal - lift)
        hitLift += glide * (hitLiftGoal - hitLift)
        snapLift += glide * (snapLiftGoal - snapLift)
        room += glide * (roomGoal - room)
        cut += glide * (cutGoal - cut)
        overtones += glide * (overtonesGoal - overtones)
        wet += glide * (mix - wet)

        // A hit: the low end far above what it was a moment ago. It is open at once and closes over the length of a drum.
        e1 += toBass * ((l + r) * 0.5 - e1)
        e2 += toBass * (e1 - e2)
        let low = abs(e2)
        fast += (low > fast ? fastUp : fastDown) * (low - fast)
        lag += (fast > lag ? lagUp : lagDown) * (fast - lag)
        steady += (low > steady ? steadyUp : steadyDown) * (low - steady)
        let rises = fast > 1e-4 ? min(1, max(0, 1 - 1.25 * lag / fast) * 2.2) : 0
        if rises >= hit {
            hit = rises
            hitWait = hitKeep
        } else if hitWait > 0 {
            hitWait -= 1
        } else {
            hit *= hitFall
        }

        // The snap is raised for the first hundredths of a second, most when it comes with a low hit.
        c1L += toSnap * (l - c1L)
        c1R += toSnap * (r - c1R)
        let topL = l - c1L, topR = r - c1R
        let bright = abs(topL + topR) * 0.5
        snapFast += (bright > snapFast ? snapUp : snapDown) * (bright - snapFast)
        snapLag += (snapFast > snapLag ? snapLagUp : snapDown) * (snapFast - snapLag)
        let snaps = snapFast > 1e-4 ? min(1, max(0, 1 - 1.6 * snapLag / snapFast) * 1.8) : 0
        snap = max(snaps, snap * snapFall)
        let crisp = snap * (0.2 + 0.8 * hit) * snapLift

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

        var restL = l, restR = r
        deep.high(&restL, &restR, much: cut)
        var bassL = restL, bassR = restR
        under.low(&bassL, &bassR)
        over.high(&restL, &restR)

        others += steadyUp * 0.4 * (abs(restL + restR) * 0.5 - others)

        // Deep sound has no direction, so most of it goes to both sides alike.
        let middle = (bassL + bassR) * 0.5
        let raised = lift * (1 + (hitLift - 1) * hit)
        let shared = middle * 0.7 * raised + overtones * (0.55 + 0.45 * hit) * t2
        bassL = bassL * 0.3 * raised + shared
        bassR = bassR * 0.3 * raised + shared
        restL = (restL + topL * crisp) * room
        restR = (restR + topR * crisp) * room

        // The gain that keeps the bass within the room the rest leaves.
        let restNow = max(abs(restL), abs(restR))
        restPeak = restNow > restPeak ? restNow : restPeak * restFall
        let bassNow = max(abs(bassL), abs(bassR))
        if bassNow >= bassPeak {
            bassPeak = bassNow
            bassWait = bassKeep
        } else if bassWait > 0 {
            bassWait -= 1
        } else {
            bassPeak *= bassFall
        }
        let free = min(Self.alone, max(Self.least, Self.most - restPeak))
        let need = bassPeak > free ? free / bassPeak : 1

        // The lowest gain needed in the look ahead, let go slowly, spread over it.
        if queueCount > 0, queueTime[queueStart] <= time - ahead {
            queueStart = queueStart + 1 == ahead ? 0 : queueStart + 1
            queueCount -= 1
        }
        while queueCount > 0 {
            var last = queueStart + queueCount - 1
            if last >= ahead { last -= ahead }
            if queueGain[last] < need { break }
            queueCount -= 1
        }
        var end = queueStart + queueCount
        if end >= ahead { end -= ahead }
        queueGain[end] = need
        queueTime[end] = time
        queueCount += 1
        time += 1
        let lowest = queueGain[queueStart]
        hold = lowest < hold ? lowest : hold + (lowest - hold) * letGo
        sum += hold - held[position]
        held[position] = hold
        let gain = sum / Double(ahead)

        let slot = waiting + position * 4
        let outL = slot[0] + slot[2] * gain
        let outR = slot[1] + slot[3] * gain
        slot[0] = restL
        slot[1] = restR
        slot[2] = bassL
        slot[3] = bassR
        position = position + 1 == ahead ? 0 : position + 1

        // Music that was too loud before it came here is left to the limiter at the end.
        let scale = max(1, restPeak)
        l += wet * (Self.soften(outL, scale) - l)
        r += wet * (Self.soften(outR, scale) - r)
    }

    @inline(__always)
    private static func soften(_ x: Double, _ scale: Double) -> Double {
        let a = abs(x) / scale
        if a <= knee { return x }
        let y = (knee + (1 - knee) * tanh((a - knee) / (1 - knee))) * scale
        return x < 0 ? -y : y
    }
}
