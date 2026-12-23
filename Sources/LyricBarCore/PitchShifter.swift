// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// Lowers or raises the pitch of live sound without changing its speed (down 2 semitones turns E into D).
///
/// Two read heads move through a short delay line at a different speed from the one that writes it, so
/// what they read comes out higher or lower in pitch. Each head's delay grows (or shrinks) steadily and
/// then jumps back; the two are half a window apart and cross-fade with a squared sine, so one is silent
/// at the moment it jumps and the two weights always add up to one. Both channels use the same heads, so
/// the stereo picture stays where it was.
///
/// This is the cheap way to change pitch in real time and it has the cheap way's character: a slight
/// warble on dense, loud music, more the further the pitch moves, and about 30 ms of added delay. Down
/// a tone or two on a song sounds natural; an octave is plainly an effect.
final class PitchShifter {
    /// The window a head travels through, in seconds.
    static let windowSeconds = 0.06

    private let rate: Double
    private let ease: Double
    private let window: Double
    private let mask: Int
    private let lineL: UnsafeMutablePointer<Double>
    private let lineR: UnsafeMutablePointer<Double>
    private var position = 0
    private var phase = 0.0
    private var on = false
    private var mix = 0.0
    private var semitones = 0.0
    private var goal = 0.0
    private var advance = 0.0

    init(sampleRate: Double, ease: Double) {
        rate = sampleRate
        self.ease = ease
        window = max(256, (sampleRate * Self.windowSeconds).rounded())
        var capacity = 1
        while capacity < Int(window) + 4 { capacity <<= 1 }
        mask = capacity - 1
        lineL = UnsafeMutablePointer<Double>.allocate(capacity: capacity)
        lineL.initialize(repeating: 0, count: capacity)
        lineR = UnsafeMutablePointer<Double>.allocate(capacity: capacity)
        lineR.initialize(repeating: 0, count: capacity)
    }

    deinit {
        lineL.deallocate()
        lineR.deallocate()
    }

    /// True while the effect is on or still fading out.
    var isRunning: Bool { on || mix > 0 }

    func apply(_ s: AudioEffectSettings) {
        // Under a twentieth of a semitone nothing can be heard, and the two heads at the same speed as the
        // writer would only add a comb filter.
        let active = s.pitchOn && abs(s.pitchSemitones) >= 0.05
        goal = s.pitchSemitones
        // Switched on from silence, it starts where it is meant to be instead of gliding there.
        if active && !on && mix == 0 { semitones = goal }
        on = active
    }

    /// One small step of the fade and the glide, and the speed of the heads that follows from them.
    func step(chunk: Int) {
        let mixStep = Double(chunk) / (0.06 * rate)
        let target = on ? 1.0 : 0.0
        if mix != target {
            let gap = target - mix
            mix = abs(gap) <= mixStep ? target : mix + (gap > 0 ? mixStep : -mixStep)
            if mix == 0 { clear() }
        }
        if semitones != goal {
            let gap = goal - semitones
            semitones = abs(gap) < 0.002 ? goal : semitones + gap * ease
        }
        // How fast the delay changes, per sample: 1 minus the pitch ratio, over the window.
        advance = (1 - pow(2, semitones / 12)) / window
    }

    private func clear() {
        for i in 0...mask {
            lineL[i] = 0
            lineR[i] = 0
        }
        phase = 0
    }

    /// One frame.
    @inline(__always)
    func process(_ l: inout Double, _ r: inout Double) {
        lineL[position & mask] = l
        lineR[position & mask] = r
        let other = phase < 0.5 ? phase + 0.5 : phase - 0.5
        let sine = sin(Double.pi * phase)
        let first = sine * sine
        let second = 1 - first
        let d1 = phase * window
        let d2 = other * window
        let shiftedL = Self.read(lineL, position, d1, mask) * first + Self.read(lineL, position, d2, mask) * second
        let shiftedR = Self.read(lineR, position, d1, mask) * first + Self.read(lineR, position, d2, mask) * second
        l = l * (1 - mix) + shiftedL * mix
        r = r * (1 - mix) + shiftedR * mix
        phase += advance
        if phase >= 1 { phase -= 1 } else if phase < 0 { phase += 1 }
        position = (position + 1) & mask
    }

    /// The sample `delay` samples ago, between two when it falls between.
    @inline(__always)
    private static func read(_ line: UnsafeMutablePointer<Double>, _ position: Int, _ delay: Double, _ mask: Int) -> Double {
        let whole = Int(delay)
        let fraction = delay - Double(whole)
        let a = line[(position - whole) & mask]
        let b = line[(position - whole - 1) & mask]
        return a + (b - a) * fraction
    }
}

/// Note names, for saying what a change of pitch does to a song's key.
public enum MusicalKey {
    /// The twelve notes from C. A black key has two names, and a shift does not know which the song uses.
    public static let names = ["C", "C♯/D♭", "D", "D♯/E♭", "E", "F", "F♯/G♭", "G", "G♯/A♭", "A", "A♯/B♭", "B"]

    private static func wrap(_ index: Int) -> Int { ((index % 12) + 12) % 12 }

    /// The name of the note `semitones` steps from note `index`.
    public static func name(_ index: Int, shiftedBy semitones: Int = 0) -> String {
        names[wrap(index + semitones)]
    }

    /// The smallest move that takes the key `from` to the key `to`, from -6 to +5 (six steps are the same
    /// distance either way, and the lower one is taken because lowering is what is asked for most).
    public static func semitones(from: Int, to: Int) -> Int {
        var move = wrap(to - from)
        if move > 6 { move -= 12 }
        if move == 6 { move = -6 }
        return move
    }

    /// "+2", "−3" or "0", with a real minus sign.
    public static func signed(_ semitones: Int) -> String {
        semitones > 0 ? "+\(semitones)" : semitones < 0 ? "−\(-semitones)" : "0"
    }

    /// Four notes and what they become, for the line under the slider: "C → A♯/B♭ · E → D · G → F · A → G".
    public static func examples(shiftedBy semitones: Int) -> String {
        [0, 4, 7, 9].map { "\(name($0)) → \(name($0, shiftedBy: semitones))" }.joined(separator: " · ")
    }
}
