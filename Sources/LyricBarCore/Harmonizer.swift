// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The voice that sings along.
public enum HarmonyVoice: String, CaseIterable, Codable, Sendable {
    case thirdAbove, thirdBelow, fifthAbove, octaveAbove, octaveBelow, choir

    /// Steps above the singer, of the first voice and of the second one if there is one. Where there are two choices the song's
    /// key decides, from moment to moment: from C a third in C major is E, four steps, and from D it is F, three.
    var steps: (first: [Int], second: Int?) {
        switch self {
        case .thirdAbove: return ([3, 4], nil)
        case .thirdBelow: return ([-3, -4], nil)
        case .fifthAbove: return ([7], nil)
        case .octaveAbove: return ([12], nil)
        case .octaveBelow: return ([-12], nil)
        case .choir: return ([3, 4], 7)
        }
    }

    public var needsKey: Bool { steps.first.count > 1 }
}

/// Adds one or two voices in harmony, made from the middle of the picture, where the singer is, moved in pitch.
///
/// The voice cannot be taken out of live sound cleanly, so whatever else is in the middle is moved with it. That is why
/// a third has to follow the key: three or four steps all the time puts nearly half of the sound outside the song's scale,
/// and choosing between them a hundred times a second about 30%, where the recordings themselves have 20% (eight songs).
final class Harmonizer {
    private let rate: Double
    private let ease: Double
    private let first: PitchShifter
    private let second: PitchShifter
    private var voice = HarmonyVoice.thirdAbove
    private var scale: Int?
    private var on = false
    private var mix = 0.0
    private var amount = 0.0
    private var amountGoal = 0.0

    // The middle, without the bass and the hiss.
    private let highPass: Double, lowPass: Double
    private var h1 = 0.0, h2 = 0.0, top = 0.0

    // How strong each note from E3 to C6 is now: a row of resonators, on every few samples.
    private static let notes = 33
    private static let lowest = 52
    private let every: Int
    private var wait = 0
    private let noteLow: Double
    private var n1 = 0.0, n2 = 0.0
    private let turn: UnsafeMutablePointer<Double>   // cosine, sine for each note
    private let ring: UnsafeMutablePointer<Double>   // real, imaginary for each note
    private var fits = [0.0, 0.0]
    private var choice = 0
    private var untilChoice = 0

    init(sampleRate: Double, ease: Double) {
        rate = sampleRate
        self.ease = ease
        first = PitchShifter(sampleRate: sampleRate, ease: ease)
        second = PitchShifter(sampleRate: sampleRate, ease: ease)
        func alpha(_ hertz: Double) -> Double { 1 - exp(-2 * Double.pi * min(hertz, sampleRate * 0.45) / sampleRate) }
        highPass = alpha(180)
        lowPass = alpha(5_000)
        noteLow = alpha(1_800)
        every = max(1, Int((sampleRate / 8_000).rounded()))
        turn = .allocate(capacity: Self.notes * 2)
        ring = .allocate(capacity: Self.notes * 2)
        ring.initialize(repeating: 0, count: Self.notes * 2)
        let slowRate = sampleRate / Double(every)
        let keep = exp(-1 / (slowRate * 0.03))
        for i in 0..<Self.notes {
            let angle = 2 * Double.pi * 440 * pow(2, Double(Self.lowest + i - 69) / 12) / slowRate
            turn[i * 2] = keep * cos(angle)
            turn[i * 2 + 1] = keep * sin(angle)
        }
    }

    deinit {
        turn.deallocate()
        ring.deallocate()
    }

    /// True while it is on or still fading out.
    var isRunning: Bool { on || mix > 0 }

    func apply(_ s: AudioEffectSettings) {
        // A third waits until the key is known: the wrong one is worse than none.
        on = s.isHarmonyHeard
        if on {
            voice = s.harmony
            scale = s.harmonyScale
        }
        amountGoal = s.harmonyAmount
        if on && mix == 0 { amount = amountGoal }
    }

    func step(chunk: Int) {
        let mixStep = Double(chunk) / (0.1 * rate)
        let goal = on ? 1.0 : 0.0
        if mix != goal {
            let gap = goal - mix
            mix = abs(gap) <= mixStep ? goal : mix + (gap > 0 ? mixStep : -mixStep)
        }
        amount += (amountGoal - amount) * ease
        let steps = voice.steps
        untilChoice -= chunk
        if untilChoice <= 0 {
            untilChoice = Int(rate / 100)
            if steps.first.count > 1, let scale { choose(steps.first, scale: scale) } else { choice = 0 }
        }
        let singing = mix > 0
        first.set(on: singing, semitones: Double(steps.first[choice]))
        second.set(on: singing && steps.second != nil, semitones: Double(steps.second ?? 0))
        first.step(chunk: chunk)
        second.step(chunk: chunk)
    }

    /// Which of two moves keeps more of what is sounding now in the song's key.
    private func choose(_ options: [Int], scale: Int) {
        func power(_ i: Int) -> Double {
            i < 0 || i >= Self.notes ? 0 : ring[i * 2] * ring[i * 2] + ring[i * 2 + 1] * ring[i * 2 + 1]
        }
        for option in 0..<2 {
            var inKey = 0.0
            for i in 0..<Self.notes where Self.isInMajor(Self.lowest + i + options[option] - scale) {
                let own = power(i)
                // Only the peaks: beside a loud note its neighbours ring too.
                if own >= power(i - 1), own >= power(i + 1) { inKey += own }
            }
            fits[option] += 0.18 * (inKey - fits[option])
        }
        if fits[1 - choice] > fits[choice] * 1.2 { choice = 1 - choice }
    }

    private static func isInMajor(_ steps: Int) -> Bool {
        // Bits 0, 2, 4, 5, 7, 9 and 11.
        0b1010_1011_0101 >> (((steps % 12) + 12) % 12) & 1 == 1
    }

    /// One frame.
    @inline(__always)
    func process(_ l: inout Double, _ r: inout Double) {
        var x = (l + r) * 0.5
        h1 += highPass * (x - h1)
        x -= h1
        h2 += highPass * (x - h2)
        x -= h2
        top += lowPass * (x - top)
        x = top

        n1 += noteLow * (x - n1)
        n2 += noteLow * (n1 - n2)
        wait += 1
        if wait >= every {
            wait = 0
            for i in 0..<Self.notes {
                let (c, s, a, b) = (turn[i * 2], turn[i * 2 + 1], ring[i * 2], ring[i * 2 + 1])
                ring[i * 2] = a * c - b * s + n2
                ring[i * 2 + 1] = a * s + b * c
            }
        }

        var one = x, same = x
        first.process(&one, &same)
        let level = amount * mix
        // A little less of the music, so that it is joined and not only made louder.
        let dry = 1 - 0.15 * level
        if voice == .choir {
            var two = x
            same = x
            second.process(&two, &same)
            l = l * dry + (one * 0.8 + two * 0.35) * level
            r = r * dry + (one * 0.35 + two * 0.8) * level
        } else {
            l = l * dry + one * level
            r = r * dry + one * level
        }
    }
}
