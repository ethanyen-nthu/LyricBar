import Foundation

/// What the sound effects are set to: a ten-band equalizer and "8D" (the sound circling your head).
public struct AudioEffectSettings: Equatable, Codable, Sendable {
    public static let bandCount = 10
    /// The middle of each band, in hertz: one every octave from bass to treble.
    public static let frequencies: [Double] = [31.25, 62.5, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    public static let gainRange = -12.0...12.0
    public static let secondsRange = 3.0...20.0

    public var equalizerOn = false
    /// Decibels for each band, bass first.
    public var gains = [Double](repeating: 0, count: AudioEffectSettings.bandCount)
    public var eightDOn = false
    /// Seconds for the sound to go once around the head.
    public var eightDSeconds = 8.0
    /// How far to the sides it goes, 0 (nowhere) to 1 (all the way).
    public var eightDDepth = 1.0
    /// How much room echo is added, 0 to 1.
    public var eightDRoom = 0.3

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case equalizerOn, gains, eightDOn, eightDSeconds, eightDDepth, eightDRoom
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        equalizerOn = try c.decodeIfPresent(Bool.self, forKey: .equalizerOn) ?? false
        gains = try c.decodeIfPresent([Double].self, forKey: .gains) ?? gains
        eightDOn = try c.decodeIfPresent(Bool.self, forKey: .eightDOn) ?? false
        eightDSeconds = try c.decodeIfPresent(Double.self, forKey: .eightDSeconds) ?? 8
        eightDDepth = try c.decodeIfPresent(Double.self, forKey: .eightDDepth) ?? 1
        eightDRoom = try c.decodeIfPresent(Double.self, forKey: .eightDRoom) ?? 0.3
        self = clamped()
    }

    /// Every number held to what makes sense (and a damaged setting made harmless).
    public func clamped() -> AudioEffectSettings {
        func clean(_ v: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : fallback
        }
        var out = self
        var g = gains
        if g.count > Self.bandCount { g = Array(g.prefix(Self.bandCount)) }
        while g.count < Self.bandCount { g.append(0) }
        out.gains = g.map { clean($0, Self.gainRange, 0) }
        out.eightDSeconds = clean(eightDSeconds, Self.secondsRange, 8)
        out.eightDDepth = clean(eightDDepth, 0...1, 1)
        out.eightDRoom = clean(eightDRoom, 0...1, 0.3)
        return out
    }

    /// Whether anything would change the sound. When not, the sound is left completely alone.
    public var isActive: Bool {
        (equalizerOn && gains.contains { abs($0) >= 0.05 }) || eightDOn
    }
}

/// Starting points for the equalizer.
public enum EQPreset: String, CaseIterable, Codable, Sendable {
    case flat, bass, treble, vocal, rock, electronic, loudness

    public var gains: [Double] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bass: return [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        case .treble: return [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]
        case .vocal: return [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]
        case .rock: return [5, 4, 2, -1, -2, -1, 2, 4, 5, 5]
        case .electronic: return [5, 4, 1, 0, -2, 2, 1, 2, 4, 5]
        case .loudness: return [5, 3, 0, 0, -1, 0, 0, 1, 3, 4]
        }
    }

    /// The preset these gains are, if they are one.
    public static func matching(_ gains: [Double]) -> EQPreset? {
        allCases.first { preset in
            preset.gains.count == gains.count && zip(preset.gains, gains).allSatisfy { abs($0 - $1) < 0.05 }
        }
    }
}

// MARK: - The sound

/// Applies the effects to sound as it goes by. One of these is owned by whatever is listening to the
/// sound; `configure` may be called from any thread, `process` from the audio thread, and neither
/// waits for the other.
public final class AudioEffectsProcessor {
    public let sampleRate: Double

    private let lock = NSLock()
    private var pending: Prepared?

    // MARK: Equalizer

    private struct Biquad {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var z1L = 0.0, z2L = 0.0, z1R = 0.0, z2R = 0.0
    }

    /// What the audio thread is told to head for, worked out away from it.
    private struct Prepared {
        var settings: AudioEffectSettings
        var gains: [Double]
        var preamp: Double
    }

    private var settings = AudioEffectSettings()
    private var filters = [Biquad](repeating: Biquad(), count: AudioEffectSettings.bandCount)
    private var used = [Bool](repeating: false, count: AudioEffectSettings.bandCount)
    /// Where each band's gain is now, and where it is going. A change is made in small steps, so
    /// that moving a slider, or switching a preset, does not click.
    private var gainNow = [Double](repeating: 0, count: AudioEffectSettings.bandCount)
    private var gainGoal = [Double](repeating: 0, count: AudioEffectSettings.bandCount)
    private var preampNow = 1.0
    private var preampGoal = 1.0
    /// How much of the 8D sound is mixed in, 0 to 1, moving towards 0 or 1 when it is switched.
    private var eightMix = 0.0

    // MARK: 8D

    private var phase = 0.0
    private let delayMask = 255
    private var delayLine = [Float](repeating: 0, count: 256)
    private var delayPos = 0
    private var shadow = 0.0
    private var reverb: Reverb

    public init(sampleRate: Double) {
        self.sampleRate = min(max(sampleRate, 8_000), 192_000)
        reverb = Reverb(sampleRate: min(max(sampleRate, 8_000), 192_000))
    }

    /// Changes the settings; takes effect within a moment, without a click.
    public func configure(_ new: AudioEffectSettings) {
        let value = new.clamped()
        // Boosts are made up for by turning everything down, so loud music does not clip.
        let loudest = value.equalizerOn ? max(0, value.gains.max() ?? 0) : 0
        let prepared = Prepared(
            settings: value,
            gains: value.equalizerOn ? value.gains : [Double](repeating: 0, count: AudioEffectSettings.bandCount),
            preamp: pow(10, -loudest / 20)
        )
        lock.lock()
        pending = prepared
        lock.unlock()
    }

    enum Kind { case peaking, lowShelf, highShelf }

    /// Filter coefficients from Robert Bristow-Johnson's audio EQ cookbook, divided through by a0.
    static func coefficients(_ kind: Kind, frequency: Double, gainDB: Double, sampleRate: Double) -> (b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        let f = min(frequency, sampleRate * 0.45)
        let A = pow(10, gainDB / 40)
        let w0 = 2 * Double.pi * f / sampleRate
        let cosW = cos(w0), sinW = sin(w0)
        let b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double
        switch kind {
        case .peaking:
            let alpha = sinW / (2 * 1.41)
            b0 = 1 + alpha * A; b1 = -2 * cosW; b2 = 1 - alpha * A
            a0 = 1 + alpha / A; a1 = -2 * cosW; a2 = 1 - alpha / A
        case .lowShelf:
            let alpha = sinW / 2 * 2.0.squareRoot()
            let s = 2 * A.squareRoot() * alpha
            b0 = A * ((A + 1) - (A - 1) * cosW + s)
            b1 = 2 * A * ((A - 1) - (A + 1) * cosW)
            b2 = A * ((A + 1) - (A - 1) * cosW - s)
            a0 = (A + 1) + (A - 1) * cosW + s
            a1 = -2 * ((A - 1) + (A + 1) * cosW)
            a2 = (A + 1) + (A - 1) * cosW - s
        case .highShelf:
            let alpha = sinW / 2 * 2.0.squareRoot()
            let s = 2 * A.squareRoot() * alpha
            b0 = A * ((A + 1) + (A - 1) * cosW + s)
            b1 = -2 * A * ((A - 1) + (A + 1) * cosW)
            b2 = A * ((A + 1) + (A - 1) * cosW - s)
            a0 = (A + 1) - (A - 1) * cosW + s
            a1 = 2 * ((A - 1) - (A + 1) * cosW)
            a2 = (A + 1) - (A - 1) * cosW - s
        }
        return (b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0)
    }

    /// Changes the sound in place. `data` holds `frames` frames of `channels` interleaved floats; the
    /// first two channels are treated as left and right, any others are left alone.
    public func process(_ data: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        guard channels >= 2, frames > 0 else { return }
        if lock.try() {
            if let next = pending {
                pending = nil
                settings = next.settings
                gainGoal = next.gains
                preampGoal = next.preamp
            }
            lock.unlock()
        }

        var done = 0
        while done < frames {
            let count = min(Self.chunk, frames - done)
            stepControls()
            let eq = preampNow != 1 || used.contains(true)
            let eight = eightMix > 0
            if eq || eight {
                render(data + done * channels, frames: count, channels: channels, eq: eq, eight: eight)
            }
            done += count
        }
    }

    /// Frames between one small step of the controls and the next.
    private static let chunk = 64

    /// Moves every control a little towards where it is meant to be.
    private func stepControls() {
        for band in 0..<AudioEffectSettings.bandCount where gainNow[band] != gainGoal[band] {
            let gap = gainGoal[band] - gainNow[band]
            gainNow[band] = abs(gap) <= 0.6 ? gainGoal[band] : gainNow[band] + (gap > 0 ? 0.6 : -0.6)
            let kind: Kind = band == 0 ? .lowShelf : (band == AudioEffectSettings.bandCount - 1 ? .highShelf : .peaking)
            let c = Self.coefficients(kind, frequency: AudioEffectSettings.frequencies[band], gainDB: gainNow[band], sampleRate: sampleRate)
            filters[band].b0 = c.b0; filters[band].b1 = c.b1; filters[band].b2 = c.b2
            filters[band].a1 = c.a1; filters[band].a2 = c.a2
            let on = abs(gainNow[band]) >= 0.05
            if !on && used[band] {
                filters[band].z1L = 0; filters[band].z2L = 0; filters[band].z1R = 0; filters[band].z2R = 0
            }
            used[band] = on
        }
        if preampNow != preampGoal {
            let gap = preampGoal - preampNow
            preampNow = abs(gap) < 1e-4 ? preampGoal : preampNow + gap * 0.25
        }
        let mixGoal = settings.eightDOn ? 1.0 : 0.0
        if eightMix != mixGoal {
            let step = Double(Self.chunk) / (0.06 * sampleRate)
            let gap = mixGoal - eightMix
            eightMix = abs(gap) <= step ? mixGoal : eightMix + (gap > 0 ? step : -step)
            if eightMix == 0 { shadow = 0 }
        }
    }

    private func render(_ data: UnsafeMutablePointer<Float>, frames: Int, channels: Int, eq: Bool, eight: Bool) {
        let depth = settings.eightDDepth
        let room = settings.eightDRoom
        let mix = eightMix
        let step = 2 * Double.pi / (settings.eightDSeconds * sampleRate)
        let maxDelay = 0.00066 * sampleRate
        let shadowAlphaFront = 1 - exp(-2 * Double.pi * 14_000 / sampleRate)
        let shadowAlphaBehind = 1 - exp(-2 * Double.pi * 2_500 / sampleRate)

        for frame in 0..<frames {
            let at = frame * channels
            var l = Double(data[at])
            var r = Double(data[at + 1])

            if eq {
                l *= preampNow
                r *= preampNow
                for band in 0..<AudioEffectSettings.bandCount where used[band] {
                    let b0 = filters[band].b0, b1 = filters[band].b1, b2 = filters[band].b2
                    let a1 = filters[band].a1, a2 = filters[band].a2
                    let yl = b0 * l + filters[band].z1L
                    filters[band].z1L = b1 * l - a1 * yl + filters[band].z2L
                    filters[band].z2L = b2 * l - a2 * yl
                    let yr = b0 * r + filters[band].z1R
                    filters[band].z1R = b1 * r - a1 * yr + filters[band].z2R
                    filters[band].z2R = b2 * r - a2 * yr
                    l = yl
                    r = yr
                }
            }

            if eight {
                let side = (l - r) * 0.5
                let mid = (l + r) * 0.5
                let sine = sin(phase) * depth          // -1 left ... +1 right
                let behind = (1 - cos(phase)) * 0.5    // 0 in front ... 1 behind
                phase += step
                if phase >= 2 * Double.pi { phase -= 2 * Double.pi }

                // The head shadows the highs of a sound that is behind it.
                let alpha = shadowAlphaFront + (shadowAlphaBehind - shadowAlphaFront) * behind * depth
                shadow += alpha * (mid - shadow)
                let source = Float(shadow * (1 - 0.2 * behind * depth))

                delayLine[delayPos & delayMask] = source
                // The far ear hears it a moment later.
                let lateL = max(0, sine) * maxDelay
                let lateR = max(0, -sine) * maxDelay
                let heardL = Double(Self.read(delayLine, delayPos, lateL, delayMask))
                let heardR = Double(Self.read(delayLine, delayPos, lateR, delayMask))
                delayPos = (delayPos + 1) & delayMask

                let angle = (sine + 1) * Double.pi / 4
                let gainL = cos(angle) * 2.0.squareRoot()
                let gainR = sin(angle) * 2.0.squareRoot()
                var outL = gainL * heardL + side * 0.5
                var outR = gainR * heardR - side * 0.5

                if room > 0 {
                    let wet = reverb.process(Float((outL + outR) * 0.5))
                    outL += Double(wet.left) * room * 0.35
                    outR += Double(wet.right) * room * 0.35
                }
                // Fading in or out, so switching it is not a jump.
                l = l * (1 - mix) + outL * mix
                r = r * (1 - mix) + outR * mix
            }

            data[at] = Float(Self.limit(l))
            data[at + 1] = Float(Self.limit(r))
        }
    }

    /// The sample `delay` samples ago, between two when it falls between.
    private static func read(_ line: [Float], _ position: Int, _ delay: Double, _ mask: Int) -> Float {
        let whole = Int(delay)
        let fraction = Float(delay - Double(whole))
        let a = line[(position - whole) & mask]
        let b = line[(position - whole - 1) & mask]
        return a + (b - a) * fraction
    }

    /// Never louder than full scale: below 0.9 the sound is untouched, above it eases to a ceiling.
    @inline(__always)
    static func limit(_ x: Double) -> Double {
        let a = abs(x)
        if a <= 0.9 { return x }
        let y = 0.9 + 0.1 * tanh((a - 0.9) / 0.1)
        return x < 0 ? -y : y
    }
}

/// A small room: the freeverb arrangement of eight combs and four all-pass filters, kept short.
struct Reverb {
    private struct Comb {
        var buffer: [Float]
        var index = 0
        var store: Float = 0
        init(length: Int) { buffer = [Float](repeating: 0, count: max(length, 1)) }

        mutating func process(_ input: Float, feedback: Float, damp: Float) -> Float {
            let out = buffer[index]
            store = out * (1 - damp) + store * damp
            buffer[index] = input + store * feedback
            index += 1
            if index >= buffer.count { index = 0 }
            return out
        }
    }

    private struct AllPass {
        var buffer: [Float]
        var index = 0
        init(length: Int) { buffer = [Float](repeating: 0, count: max(length, 1)) }

        mutating func process(_ input: Float) -> Float {
            let held = buffer[index]
            let out = -input + held
            buffer[index] = input + held * 0.5
            index += 1
            if index >= buffer.count { index = 0 }
            return out
        }
    }

    private var combsL: [Comb]
    private var combsR: [Comb]
    private var passL: [AllPass]
    private var passR: [AllPass]
    private let feedback: Float = 0.82
    private let damp: Float = 0.25

    init(sampleRate: Double) {
        let scale = sampleRate / 44_100
        let combs = [1116, 1188, 1277, 1356].map { Int((Double($0) * scale).rounded()) }
        let passes = [556, 441].map { Int((Double($0) * scale).rounded()) }
        let spread = Int((23 * scale).rounded())
        combsL = combs.map { Comb(length: $0) }
        combsR = combs.map { Comb(length: $0 + spread) }
        passL = passes.map { AllPass(length: $0) }
        passR = passes.map { AllPass(length: $0 + spread) }
    }

    mutating func process(_ input: Float) -> (left: Float, right: Float) {
        let x = input * 0.03
        var l: Float = 0, r: Float = 0
        for i in 0..<combsL.count {
            l += combsL[i].process(x, feedback: feedback, damp: damp)
            r += combsR[i].process(x, feedback: feedback, damp: damp)
        }
        for i in 0..<passL.count {
            l = passL[i].process(l)
            r = passR[i].process(r)
        }
        return (l, r)
    }
}
