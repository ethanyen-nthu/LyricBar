// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Accelerate
import Foundation

/// The voice that sings along.
public enum HarmonyVoice: String, CaseIterable, Codable, Sendable {
    case thirdAbove, thirdBelow, fifthAbove, octaveAbove, octaveBelow, choir

    /// How a voice moves from the singer's note.
    enum Move: Equatable {
        /// This many steps of the song's scale: from C in C major, two is E, and from D it is F.
        case scale(Int)
        /// Always this many semitones.
        case semitones(Int)
    }

    /// The first voice, and the second one if there is one.
    var moves: (first: Move, second: Move?) {
        switch self {
        case .thirdAbove: return (.scale(2), nil)
        case .thirdBelow: return (.scale(-2), nil)
        case .fifthAbove: return (.semitones(7), nil)
        case .octaveAbove: return (.semitones(12), nil)
        case .octaveBelow: return (.semitones(-12), nil)
        case .choir: return (.scale(2), .scale(4))
        }
    }

    public var needsKey: Bool {
        if case .scale = moves.first { return true }
        return false
    }

    static let degrees = [0, 2, 4, 5, 7, 9, 11]

    /// From this note (MIDI) to the one the move asks for, in semitones. Nil when the note is not in the scale.
    static func interval(from note: Int, by steps: Int, scale: Int) -> Int? {
        let pitch = ((note - scale) % 12 + 12) % 12
        guard let degree = degrees.firstIndex(of: pitch) else { return nil }
        let to = degree + steps
        let octave = to >= 0 ? to / 7 : (to - 6) / 7
        return octave * 12 + degrees[to - octave * 7] - pitch
    }
}

/// Adds one or two voices in harmony, made from the singer's own.
///
/// About a hundred times a second it looks at the spectrum of the last 43 ms, finds the note being sung (what is in the
/// middle of the picture and has a row of overtones, followed from moment to moment), takes only that note and its overtones, and
/// puts them back at the harmony's pitch with the colour the voice had there. It is silent where it is not sure of a note, so
/// drums, chords and pauses make no harmony. The added voice comes 43 ms late, about as late as a second singer does.
/// How loud it is follows the music, so that it is heard over a full band as well as over a piano. In 0.7.75 it did not, and
/// at the default 60% it stood out only 21% of the time somebody sang (16 songs it was not tuned on); now it is about 78%.
///
/// Until the song's key is known it goes by the notes heard in the last seconds.
///
/// Measured on those songs against the voice taken out by a neural network: the voice in it is 3.5 dB above everything else (it was
/// 0.2 dB with the version in 0.7.74, which moved the whole middle), and about 80% of it is in the song's key, 75% before the key
/// is known. It is on the sung note about 72% of the time; where it is not, it mostly follows an instrument.
final class Harmonizer {
    private let rate: Double
    private let ease: Double
    private var voice = HarmonyVoice.thirdAbove
    private var scale: Int?
    private var on = false
    private var mix = 0.0
    private var amount = 0.0
    private var amountGoal = 0.0

    // The spectrum: a window this long, moved on by a quarter of it.
    private let size: Int
    private let hop: Int
    private let bin: Double
    /// Only this many bins, up to 9 kHz, are looked at.
    private let used: Int
    private let setup: FFTSetup
    private let log2n: vDSP_Length
    private let window: UnsafeMutablePointer<Float>
    private let heard: UnsafeMutablePointer<Float>    // the last `size` frames, left then right
    private let coming: UnsafeMutablePointer<Float>   // what is still to be played, first voice then second
    private let real: UnsafeMutablePointer<Float>
    private let imag: UnsafeMutablePointer<Float>
    private var position = 0
    private var untilNext: Int

    // The middle, bin by bin: its value, its size, and how much of it is in the middle only.
    private let midRe: UnsafeMutablePointer<Double>
    private let midIm: UnsafeMutablePointer<Double>
    private let midSize: UnsafeMutablePointer<Double>
    private let centred: UnsafeMutablePointer<Double>
    private let flat: UnsafeMutablePointer<Double>
    private let raw: UnsafeMutablePointer<Double>
    private let tilt: UnsafeMutablePointer<Double>

    // The notes it may be, from A2 to D#6 in fifths of a semitone, and where each one's overtones are.
    private static let notes = 211
    private static let lowest = 45.0
    private static let overtones = 12
    private struct Place {
        var at: Int32, between: Int32
        var atPart: Double, betweenPart: Double
        var weight: Double
    }
    private let places: UnsafeMutablePointer<Place>
    private let fit: UnsafeMutablePointer<Double>
    private let best: UnsafeMutablePointer<Double>
    private let next: UnsafeMutablePointer<Double>

    // How loud the music is, how loud the voice made from it is, and what brings the second up to the first.
    private var music = 0.0, made = 0.0, making = 0.0, lift = 1.0
    private let settle: Double

    // How much of each of the twelve notes was heard lately, and the major key they fit best.
    private let heardNotes: UnsafeMutablePointer<Double>
    private let forget: Double
    private var likely = 0

    // What is sung now, and what the voices do about it.
    private var open = 0.0
    private static let most = 64
    private let strength: UnsafeMutablePointer<Double>
    private let turns: UnsafeMutablePointer<Double>
    private var steps = [4, 7]
    private var asked = [4, 7]
    private var askedFor = [0, 0]
    private var moved = [4.0, 7.0]

    init(sampleRate: Double, ease: Double) {
        rate = sampleRate
        self.ease = ease
        var bits = 11
        if sampleRate > 64_000 { bits = 12 }
        if sampleRate > 128_000 { bits = 13 }
        size = 1 << bits
        hop = size / 4
        untilNext = hop
        bin = sampleRate / Double(size)
        used = min(size / 2 - 2, Int(9_000 / bin))
        log2n = vDSP_Length(bits)
        setup = vDSP_create_fftsetup(vDSP_Length(bits), FFTRadix(kFFTRadix2))!
        func floats(_ count: Int) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: count)
            p.initialize(repeating: 0, count: count)
            return p
        }
        func doubles(_ count: Int) -> UnsafeMutablePointer<Double> {
            let p = UnsafeMutablePointer<Double>.allocate(capacity: count)
            p.initialize(repeating: 0, count: count)
            return p
        }
        window = floats(size)
        heard = floats(size * 2)
        coming = floats(size * 2)
        real = floats(size)
        imag = floats(size)
        midRe = doubles(used)
        midIm = doubles(used)
        midSize = doubles(used)
        centred = doubles(used)
        flat = doubles(used)
        raw = doubles(used)
        tilt = doubles(used)
        fit = doubles(Self.notes)
        best = doubles(Self.notes)
        next = doubles(Self.notes)
        strength = doubles(Self.most + 1)
        turns = doubles(Self.most * 2)
        heardNotes = doubles(12)
        settle = 1 - exp(-Double(hop) / (sampleRate * 0.7))
        forget = exp(-Double(hop) / (sampleRate * 8))
        for i in 0..<size { window[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(size))) }
        for i in 0..<used {
            let f = Double(i) * bin
            tilt[i] = f * f / (f * f + 10_000) / (1 + f * f / 2_250_000)
        }
        places = .allocate(capacity: Self.notes * Self.overtones)
        var total = 0.0
        for k in 0..<Self.overtones { total += pow(0.8, Double(k)) }
        for n in 0..<Self.notes {
            let base = Self.frequency(n) / bin
            for k in 0..<Self.overtones {
                let at = Double(k + 1) * base
                let between = (Double(k) + 0.5) * base
                let inside = at * bin < 4_000 && Int(at) + 1 < used
                places[n * Self.overtones + k] = Place(
                    at: inside ? Int32(at) : 0, between: inside ? Int32(between) : 0,
                    atPart: at - at.rounded(.down), betweenPart: between - between.rounded(.down),
                    weight: inside ? pow(0.8, Double(k)) / total : 0
                )
            }
        }
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
        for p in [window, heard, coming, real, imag] { p.deallocate() }
        for p in [midRe, midIm, midSize, centred, flat, raw, tilt, fit, best, next, strength, turns, heardNotes] { p.deallocate() }
        places.deallocate()
    }

    private static func frequency(_ note: Int) -> Double { 440 * pow(2, (lowest + Double(note) / 5 - 69) / 12) }

    /// True while it is on or still fading out.
    var isRunning: Bool { on || mix > 0 }

    func apply(_ s: AudioEffectSettings) {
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
            if mix == 0 { clear() }
        }
        amount += (amountGoal - amount) * ease
    }

    private func clear() {
        for i in 0..<(size * 2) {
            heard[i] = 0
            coming[i] = 0
        }
        for i in 0..<Self.notes { best[i] = 0 }
        for i in 0..<12 { heardNotes[i] = 0 }
        (open, music, made, making, lift) = (0, 0, 0, 0, 1)
    }

    /// One frame.
    @inline(__always)
    func process(_ l: inout Double, _ r: inout Double) {
        heard[position] = Float(l)
        heard[position + size] = Float(r)
        let one = Double(coming[position])
        let two = Double(coming[position + size])
        coming[position] = 0
        coming[position + size] = 0
        position += 1
        if position == size { position = 0 }
        untilNext -= 1
        if untilNext == 0 {
            untilNext = hop
            look()
        }
        let level = amount * mix
        // Everything a little quieter, always by the same amount: the room a second voice needs, so that nothing is held down.
        let dry = 1 / (1 + 0.7 * level)
        let loud = dry * mix
        if voice == .choir {
            l = l * dry + (one * 0.8 + two * 0.35) * loud
            r = r * dry + (one * 0.35 + two * 0.8) * loud
        } else {
            l = l * dry + one * loud
            r = r * dry + one * loud
        }
    }

    // MARK: One look at the spectrum

    private func look() {
        // Left in the real part and right in the imaginary one: one transform does for both.
        for i in 0..<size {
            let from = (position + i) & (size - 1)
            real[i] = heard[from] * window[i]
            imag[i] = heard[from + size] * window[i]
        }
        var split = DSPSplitComplex(realp: real, imagp: imag)
        vDSP_fft_zip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        separate()
        let (note, sure) = follow()
        let goal = min(1, max(0, (sure - 0.5) / 0.3))
        open += (goal - open) * (goal > open ? 0.6 : 0.25)

        if voice.needsKey, scale == nil { listen() }
        balance()

        vDSP_vclr(real, 1, vDSP_Length(size))
        vDSP_vclr(imag, 1, vDSP_Length(size))
        if open > 0.003 {
            let sung = refine(Self.frequency(note))
            let nearest = Int((Self.lowest + Double(note) / 5).rounded())
            let moves = voice.moves
            sing(0, moves.first, note: nearest, sung: sung)
            if let second = moves.second { sing(1, second, note: nearest, sung: sung) }
        }
        vDSP_fft_zip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
        // The window squared adds up to one and a half at this overlap.
        let scale = Float(1 / (1.5 * Double(size)))
        for i in 0..<size {
            let to = (position + i) & (size - 1)
            let w = window[i] * scale
            coming[to] += real[i] * w
            coming[to + size] += imag[i] * w
        }
    }

    /// The middle of the picture out of the two channels, and how much of each bin is there and not at the sides.
    private func separate() {
        for k in 0..<used {
            let other = (size - k) & (size - 1)
            let a = Double(real[k]), b = Double(imag[k]), c = Double(real[other]), d = Double(imag[other])
            let leftRe = (a + c) * 0.5, leftIm = (b - d) * 0.5
            let rightRe = (b + d) * 0.5, rightIm = (c - a) * 0.5
            let mRe = (leftRe + rightRe) * 0.5, mIm = (leftIm + rightIm) * 0.5
            let sRe = (leftRe - rightRe) * 0.5, sIm = (leftIm - rightIm) * 0.5
            let middle = (mRe * mRe + mIm * mIm).squareRoot()
            let side = (sRe * sRe + sIm * sIm).squareRoot()
            midRe[k] = mRe
            midIm[k] = mIm
            midSize[k] = middle
            let share = side / (middle + 1e-9)
            centred[k] = max(0, 1 - share)
            raw[k] = max(0, 1 - 0.4 * share) * middle
        }
    }

    /// The note with the best row of overtones, following on from the one before, and how clear it is.
    private func follow() -> (note: Int, sure: Double) {
        // Every bin against the ones around it, so that a loud instrument does not hide a voice.
        var top = 0.0
        for k in 0..<used { top = max(top, raw[k]) }
        let floor = 0.003 * top + 1e-9
        for k in 0..<used { flat[k] = pow(raw[k], 0.7) }
        let reach = max(1, Int(175 / bin))
        var sum = 0.0
        for k in -reach...reach { sum += flat[k < 0 ? -k - 1 : k] }
        for k in 0..<used {
            let around = sum / Double(2 * reach + 1) + 1e-4
            let high = min(3, flat[k] / around)
            let clear = min(1, raw[k] / floor)
            raw[k] = high * clear * tilt[k]
            let gone = k - reach, new = k + reach + 1
            sum -= flat[gone < 0 ? -gone - 1 : gone]
            sum += flat[new >= used ? 2 * used - new - 1 : new]
        }
        var highest = 0.0
        for n in 0..<Self.notes {
            var total = 0.0
            for k in 0..<Self.overtones {
                let p = places[n * Self.overtones + k]
                if p.weight == 0 { break }
                let i = Int(p.at), j = Int(p.between)
                let there = raw[i] + (raw[i + 1] - raw[i]) * p.atPart
                let beside = raw[j] + (raw[j + 1] - raw[j]) * p.betweenPart
                total += (there - 0.5 * beside) * p.weight
            }
            fit[n] = total
            highest = max(highest, best[n])
        }
        var note = 0
        for n in 0..<Self.notes {
            var from = highest - 1.5
            for move in -6...6 {
                let before = n - move
                if before >= 0, before < Self.notes { from = max(from, best[before] - 0.05 * Double(abs(move))) }
            }
            next[n] = from * 0.9 + fit[n]
            if next[n] > next[note] { note = n }
        }
        for n in 0..<Self.notes { best[n] = next[n] }
        return (note, fit[note])
    }

    /// Brings the voice to its share of the music: at 100% somewhat over what is in the middle, at 60% a little over it.
    private func balance() {
        var now = 0.0
        for k in Int(300 / bin)..<min(used, Int(5_000 / bin)) { now += midSize[k] * midSize[k] }
        music += (now - music) * settle
        if making > 0, open > 0.4 { made += (making - made) * settle }
        making = 0
        let wanted = made > 0 ? min(8, 2.3 * amount * (music / made).squareRoot()) : 1.5 * amount
        lift += (wanted - lift) * 0.1
    }

    /// The major key that fits the notes heard in the last seconds, for as long as nobody has said what the key is.
    private func listen() {
        for i in 0..<12 { heardNotes[i] *= forget }
        for k in Int(400 / bin)..<Int(2_500 / bin) where midSize[k] > midSize[k - 1] && midSize[k] >= midSize[k + 1] {
            let y0 = log(midSize[k - 1] + 1e-9), y1 = log(midSize[k] + 1e-9), y2 = log(midSize[k + 1] + 1e-9)
            let bend = y0 - 2 * y1 + y2
            let place = Double(k) + (bend < 0 ? 0.5 * (y0 - y2) / bend : 0)
            let note = Int((69 + 12 * log2(place * bin / 440)).rounded())
            heardNotes[note % 12] += midSize[k]
        }
        var best = 0
        var top = -1.0
        for key in 0..<12 {
            let fits = fitOf(key)
            if fits > top {
                top = fits
                best = key
            }
        }
        // Not back and forth between two that fit alike.
        if top > 1.03 * fitOf(likely) { likely = best }
    }

    private func fitOf(_ key: Int) -> Double {
        var sum = 0.0
        for step in HarmonyVoice.degrees { sum += heardNotes[(key + step) % 12] }
        return sum + 0.3 * (heardNotes[key] + heardNotes[(key + 7) % 12] + heardNotes[(key + 9) % 12])
    }

    /// The sung pitch to a few cents, from where its strongest overtones really are.
    private func refine(_ about: Double) -> Double {
        var above = 0.0, below = 0.0
        for k in 1...8 {
            let centre = Double(k) * about / bin
            let middle = Int(centre.rounded())
            guard middle >= 2, middle < used - 2 else { break }
            let reach = max(1, Int(0.03 * centre))
            var peak = middle
            for i in max(1, middle - reach)...min(used - 2, middle + reach) where midSize[i] > midSize[peak] { peak = i }
            let y0 = log(midSize[peak - 1] + 1e-9), y1 = log(midSize[peak] + 1e-9), y2 = log(midSize[peak + 1] + 1e-9)
            let bend = y0 - 2 * y1 + y2
            let place = Double(peak) + (bend < 0 ? 0.5 * (y0 - y2) / bend : 0)
            let weight = midSize[peak]
            above += weight * Double(k) * place * bin
            below += weight * Double(k * k)
        }
        guard below > 0 else { return about }
        let found = above / below
        return abs(found / about - 1) < 0.03 ? found : about
    }

    /// Puts one voice's overtones into the spectrum to be played: the first voice as a real sound, the second as an imaginary one.
    private func sing(_ v: Int, _ move: HarmonyVoice.Move, note: Int, sung: Double) {
        switch move {
        case .semitones(let fixed):
            steps[v] = fixed
        case .scale(let degrees):
            let usual = degrees == 2 ? 4 : degrees == 4 ? 7 : -3
            // Left over from another voice.
            if abs(steps[v] - usual) > 2 { steps[v] = usual }
            if let wanted = HarmonyVoice.interval(from: note, by: degrees, scale: scale ?? likely) {
                // Two looks in a row, so that a slide through a note does not make the harmony jump.
                askedFor[v] = wanted == asked[v] ? askedFor[v] + 1 : 1
                asked[v] = wanted
                if askedFor[v] >= 2 { steps[v] = wanted }
            }
        }
        // A new choice of voice is not slid to.
        if abs(moved[v] - Double(steps[v])) > 3 { moved[v] = Double(steps[v]) }
        moved[v] += (Double(steps[v]) - moved[v]) * 0.5
        let ratio = pow(2, moved[v] / 12)
        let count = min(Self.most - 1, Int(6_000 / sung))
        guard count >= 1 else { return }
        let reach = min(sung / 2, 35) / bin
        for k in 1...count {
            let centre = Double(k) * sung / bin
            let from = Int((centre - reach).rounded(.up)), to = Int((centre + reach).rounded(.down))
            var power = 0.0
            if to < used, from <= to {
                for i in from...to {
                    let x = midSize[i] * centred[i]
                    power += x * x
                }
            }
            strength[k] = power.squareRoot()
        }
        strength[count + 1] = 0
        let turn = 2 * Double.pi * Double(hop) / rate
        for k in 1...count {
            let shift = Double(k) * sung * (ratio - 1)
            let slot = v * Self.most + k
            turns[slot] = (turns[slot] + turn * shift).truncatingRemainder(dividingBy: 2 * Double.pi)
            let centre = Double(k) * sung / bin
            let from = Int((centre - reach).rounded(.up)), to = Int((centre + reach).rounded(.down))
            let by = Int((shift / bin).rounded())
            if to >= used || from + by < 1 || to + by >= size / 2 || from > to { continue }
            // The loudness the voice itself has at the new pitch, so that it does not sound like a small or a large singer.
            let place = max(1, Double(k) * ratio)
            var want = 0.0
            if place < Double(count + 1) {
                let i = Int(place)
                want = strength[i] + (strength[i + 1] - strength[i]) * (place - Double(i))
            }
            let kept = min(4, want / (strength[k] + 1e-9))
            making += kept * kept * strength[k] * strength[k]
            // Brighter by up to 6 dB, where a band leaves more room.
            let high = Double(k) * sung * ratio / 1_500
            let gain = kept * open * lift * pow(2, high * high / (1 + high * high))
            let c = cos(turns[slot]) * gain, s = sin(turns[slot]) * gain
            for i in from...to {
                let re = (midRe[i] * c - midIm[i] * s) * centred[i]
                let im = (midRe[i] * s + midIm[i] * c) * centred[i]
                let up = i + by, down = size - up
                if v == 0 {
                    real[up] += Float(re)
                    imag[up] += Float(im)
                    real[down] += Float(re)
                    imag[down] -= Float(im)
                } else {
                    real[up] -= Float(im)
                    imag[up] += Float(re)
                    real[down] += Float(im)
                    imag[down] += Float(re)
                }
            }
        }
    }
}
