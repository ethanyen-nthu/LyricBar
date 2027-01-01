// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// What the sound effects are set to: a ten-band equalizer and "8D" (the sound circling your head).
public struct AudioEffectSettings: Equatable, Codable, Sendable {
    public static let bandCount = 10
    /// The middle of each band, in hertz: one every octave from bass to treble.
    public static let frequencies: [Double] = [31.25, 62.5, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    public static let gainRange = -12.0...12.0
    public static let secondsRange = 3.0...20.0
    public static let semitonesRange = -12.0...12.0

    public var equalizerOn = false
    /// Decibels for each band, bass first.
    public var gains = [Double](repeating: 0, count: AudioEffectSettings.bandCount)
    /// Stronger bass (`BassBoost`), and how strong, 0 to 1.
    public var bassOn = false
    public var bassAmount = 0.8
    public var eightDOn = false
    /// Seconds for the sound to go once around the head.
    public var eightDSeconds = 8.0
    /// How far to the sides it goes, 0 (nowhere) to 1 (all the way).
    public var eightDDepth = 1.0
    /// How much room echo is added, 0 to 1.
    public var eightDRoom = 0.3
    /// Reverb on its own, for everything the Mac plays, with or without 8D.
    public var reverbOn = false
    /// How much of the reverb is heard, 0 to 1.
    public var reverbAmount = 0.35
    /// How long it rings: 0 is a small room, 1 is a long hall (about three seconds).
    public var reverbSize = 0.5
    /// An old tape: band-limited, warm and a little unsteady.
    public var lofiOn = false
    /// How much of it, 0 to 1.
    public var lofiAmount = 0.6
    /// As if heard through a wall.
    public var muffleOn = false
    /// 0 is a soft roll-off of the highs; 1 is a closed door.
    public var muffleAmount = 0.6
    /// Takes the singer out of the middle of the picture, for singing along.
    public var vocalCutOn = false
    /// How much of the middle is taken out, 0 to 1.
    public var vocalCutAmount = 1.0
    /// A wider stereo picture.
    public var wideOn = false
    /// How much wider, 0 to 1.
    public var wideAmount = 0.5
    /// For films and games (`MovieEffects`): the sides of the sound played around you, speech brought forward, and quiet
    /// and loud scenes brought closer together. Each from 0 to 1.
    public var surroundOn = false
    public var surroundAmount = 0.7
    public var voiceOn = false
    public var voiceAmount = 0.6
    public var nightOn = false
    public var nightAmount = 0.7
    /// Pitch: the key of the sound lowered (negative) or raised by this many semitones, at the same speed.
    public var pitchOn = false
    public var pitchSemitones = -2.0
    /// Instead of a fixed number of steps, every song is moved to the major key `pitchKey` (0 is C). The app
    /// works out how far that is for the song playing and hands the sound `resolvingPitch(to:)`.
    public var pitchToKey = false
    public var pitchKey = 0
    /// A voice in harmony with the singer (`Harmonizer`), and how loud it is, 0 to 1.
    public var harmonyOn = false
    public var harmony = HarmonyVoice.thirdAbove
    public var harmonyAmount = 0.6
    /// The major key whose notes the song uses (0 is C). The app fills it in for the song playing; it is not saved.
    public var harmonyScale: Int?
    /// The sound comes from a Mac's own speakers, which cannot play deep bass. The app fills it in; it is not saved.
    public var onSmallSpeakers = false
    /// Covers up the noise around the listener (`NoiseBlocker`).
    public var blockNoiseOn = false
    /// How much the quiet parts of the music are lifted, 0 to 1.
    public var quietLift = 0.6
    /// The soft sound played underneath, if any, and how loud it is, 0 to 1.
    public var background = BackgroundSound.brown
    public var backgroundLevel = 0.6
    /// Raised when the defaults above change, so that a card never switched on gets the new ones.
    private var noiseDefaults = 2
    /// Gives back the loudness the effects take away (by up to 6 decibels, and never past what the
    /// music's own peaks allow), so switching an effect on does not just make everything quieter.
    public var keepVolume = true
    /// The one switch for all of it: every effect rests and keeps its settings.
    public var paused = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case equalizerOn, gains, bassOn, bassAmount, harmonyOn, harmony, harmonyAmount, eightDOn, eightDSeconds, eightDDepth, eightDRoom
        case reverbOn, reverbAmount, reverbSize
        case surroundOn, surroundAmount, voiceOn, voiceAmount, nightOn, nightAmount
        case lofiOn, lofiAmount, muffleOn, muffleAmount, vocalCutOn, vocalCutAmount, wideOn, wideAmount
        case pitchOn, pitchSemitones, pitchToKey, pitchKey, blockNoiseOn, quietLift, background, backgroundLevel, noiseDefaults
        case keepVolume, paused
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        equalizerOn = try c.decodeIfPresent(Bool.self, forKey: .equalizerOn) ?? false
        gains = try c.decodeIfPresent([Double].self, forKey: .gains) ?? gains
        bassOn = try c.decodeIfPresent(Bool.self, forKey: .bassOn) ?? false
        bassAmount = try c.decodeIfPresent(Double.self, forKey: .bassAmount) ?? 0.8
        // Up to 0.7.72 the bass boost was this curve, and hits came out 1 dB louder.
        if gains == [6, 5, 4, 2, 0, 0, 0, 0, 0, 0] {
            gains = EQPreset.flat.gains
            bassOn = equalizerOn
        }
        harmonyOn = try c.decodeIfPresent(Bool.self, forKey: .harmonyOn) ?? false
        harmony = (try c.decodeIfPresent(String.self, forKey: .harmony)).flatMap { HarmonyVoice(rawValue: $0) } ?? .thirdAbove
        harmonyAmount = try c.decodeIfPresent(Double.self, forKey: .harmonyAmount) ?? 0.6
        eightDOn = try c.decodeIfPresent(Bool.self, forKey: .eightDOn) ?? false
        eightDSeconds = try c.decodeIfPresent(Double.self, forKey: .eightDSeconds) ?? 8
        eightDDepth = try c.decodeIfPresent(Double.self, forKey: .eightDDepth) ?? 1
        eightDRoom = try c.decodeIfPresent(Double.self, forKey: .eightDRoom) ?? 0.3
        reverbOn = try c.decodeIfPresent(Bool.self, forKey: .reverbOn) ?? false
        reverbAmount = try c.decodeIfPresent(Double.self, forKey: .reverbAmount) ?? 0.35
        reverbSize = try c.decodeIfPresent(Double.self, forKey: .reverbSize) ?? 0.5
        lofiOn = try c.decodeIfPresent(Bool.self, forKey: .lofiOn) ?? false
        lofiAmount = try c.decodeIfPresent(Double.self, forKey: .lofiAmount) ?? 0.6
        muffleOn = try c.decodeIfPresent(Bool.self, forKey: .muffleOn) ?? false
        muffleAmount = try c.decodeIfPresent(Double.self, forKey: .muffleAmount) ?? 0.6
        vocalCutOn = try c.decodeIfPresent(Bool.self, forKey: .vocalCutOn) ?? false
        vocalCutAmount = try c.decodeIfPresent(Double.self, forKey: .vocalCutAmount) ?? 1
        wideOn = try c.decodeIfPresent(Bool.self, forKey: .wideOn) ?? false
        wideAmount = try c.decodeIfPresent(Double.self, forKey: .wideAmount) ?? 0.5
        surroundOn = try c.decodeIfPresent(Bool.self, forKey: .surroundOn) ?? false
        surroundAmount = try c.decodeIfPresent(Double.self, forKey: .surroundAmount) ?? 0.7
        voiceOn = try c.decodeIfPresent(Bool.self, forKey: .voiceOn) ?? false
        voiceAmount = try c.decodeIfPresent(Double.self, forKey: .voiceAmount) ?? 0.6
        nightOn = try c.decodeIfPresent(Bool.self, forKey: .nightOn) ?? false
        nightAmount = try c.decodeIfPresent(Double.self, forKey: .nightAmount) ?? 0.7
        pitchOn = try c.decodeIfPresent(Bool.self, forKey: .pitchOn) ?? false
        pitchSemitones = try c.decodeIfPresent(Double.self, forKey: .pitchSemitones) ?? -2
        pitchToKey = try c.decodeIfPresent(Bool.self, forKey: .pitchToKey) ?? false
        pitchKey = try c.decodeIfPresent(Int.self, forKey: .pitchKey) ?? 0
        blockNoiseOn = try c.decodeIfPresent(Bool.self, forKey: .blockNoiseOn) ?? false
        quietLift = try c.decodeIfPresent(Double.self, forKey: .quietLift) ?? 0.6
        // By name, so a sound this version does not know is only that and not an unreadable file.
        background = (try c.decodeIfPresent(String.self, forKey: .background)).map { BackgroundSound(rawValue: $0) ?? .off } ?? .brown
        backgroundLevel = try c.decodeIfPresent(Double.self, forKey: .backgroundLevel) ?? 0.6
        // Saved by 0.7.55 or 0.7.56, where switching it on played nothing underneath and was easy to miss.
        if !blockNoiseOn, try c.decodeIfPresent(Int.self, forKey: .noiseDefaults) == nil {
            background = .brown
            backgroundLevel = 0.6
        }
        keepVolume = try c.decodeIfPresent(Bool.self, forKey: .keepVolume) ?? true
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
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
        out.bassAmount = clean(bassAmount, 0...1, 0.8)
        out.harmonyAmount = clean(harmonyAmount, 0...1, 0.6)
        out.eightDSeconds = clean(eightDSeconds, Self.secondsRange, 8)
        out.eightDDepth = clean(eightDDepth, 0...1, 1)
        out.eightDRoom = clean(eightDRoom, 0...1, 0.3)
        out.reverbAmount = clean(reverbAmount, 0...1, 0.35)
        out.reverbSize = clean(reverbSize, 0...1, 0.5)
        out.lofiAmount = clean(lofiAmount, 0...1, 0.6)
        out.muffleAmount = clean(muffleAmount, 0...1, 0.6)
        out.vocalCutAmount = clean(vocalCutAmount, 0...1, 1)
        out.wideAmount = clean(wideAmount, 0...1, 0.5)
        out.surroundAmount = clean(surroundAmount, 0...1, 0.7)
        out.voiceAmount = clean(voiceAmount, 0...1, 0.6)
        out.nightAmount = clean(nightAmount, 0...1, 0.7)
        out.pitchKey = min(max(pitchKey, 0), 11)
        out.quietLift = clean(quietLift, 0...1, 0.6)
        out.backgroundLevel = clean(backgroundLevel, 0...1, 0.6)
        out.pitchSemitones = clean(pitchSemitones, Self.semitonesRange, -2)
        return out
    }

    /// Switches every effect off, keeping the equalizer curve and every slider where it was.
    public mutating func switchAllOff() {
        equalizerOn = false
        bassOn = false
        harmonyOn = false
        eightDOn = false
        reverbOn = false
        lofiOn = false
        muffleOn = false
        vocalCutOn = false
        wideOn = false
        surroundOn = false
        voiceOn = false
        nightOn = false
        pitchOn = false
        blockNoiseOn = false
        paused = false
    }

    /// Whether the effects are heard: something is switched on, and the one switch for all of it is too.
    public var isHeard: Bool { isOn && !paused }

    /// These settings as they are heard: with nothing on while the one switch is off.
    public var asHeard: AudioEffectSettings {
        guard paused else { return self }
        var out = self
        out.switchAllOff()
        return out
    }

    /// Whether an effect was switched on while all of them rested, which means wanting to hear it.
    public func resumes(after before: AudioEffectSettings) -> Bool {
        guard paused, before.paused else { return false }
        return zip(switches, before.switches).contains { $0 && !$1 }
    }

    private var switches: [Bool] {
        [equalizerOn, bassOn, harmonyOn, eightDOn, reverbOn, lofiOn, muffleOn, vocalCutOn, wideOn, pitchOn, blockNoiseOn,
         surroundOn, voiceOn, nightOn]
    }

    /// These settings with the pitch moved by exactly `semitones`, for a song whose key has been worked out.
    public func resolvingPitch(to semitones: Int) -> AudioEffectSettings {
        var out = self
        out.pitchToKey = false
        out.pitchSemitones = Double(semitones)
        return out
    }

    /// Whether a second voice is there now.
    var isHarmonyHeard: Bool { harmonyOn && harmonyAmount > 0 }

    /// Whether the noise cover changes anything.
    private var blocksNoise: Bool { blockNoiseOn && (quietLift > 0 || (background != .off && backgroundLevel > 0)) }

    /// Whether anything would change the sound. When not, the sound is left completely alone.
    public var isActive: Bool {
        (equalizerOn && gains.contains { abs($0) >= 0.05 }) || eightDOn || (reverbOn && reverbAmount > 0)
            || (lofiOn && lofiAmount > 0) || (muffleOn && muffleAmount > 0)
            || (vocalCutOn && vocalCutAmount > 0) || (wideOn && wideAmount > 0) || (pitchOn && abs(pitchSemitones) >= 0.05)
            || (surroundOn && surroundAmount > 0) || (voiceOn && voiceAmount > 0) || (nightOn && nightAmount > 0)
            || blocksNoise || (bassOn && bassAmount > 0) || isHarmonyHeard
    }

    /// Whether either effect is switched on, even if it does not change the sound yet. The sound
    /// stays routed through LyricBar while this is true, so moving a slider away from flat never
    /// has to rebuild the audio path (which is what made the sound glitch).
    public var isOn: Bool { switches.contains(true) }

    /// Which effects are switched on, so a change of them (not of a slider) starts the volume match afresh.
    var onSignature: [Bool] {
        [equalizerOn && gains.contains { abs($0) >= 0.05 }, eightDOn, reverbOn && reverbAmount > 0,
         lofiOn && lofiAmount > 0, muffleOn && muffleAmount > 0, vocalCutOn && vocalCutAmount > 0, wideOn && wideAmount > 0,
         pitchOn && abs(pitchSemitones) >= 0.05, blockNoiseOn && quietLift > 0,
         bassOn && bassAmount > 0, isHarmonyHeard,
         surroundOn && surroundAmount > 0, voiceOn && voiceAmount > 0, nightOn && nightAmount > 0]
    }

    /// How much the whole sound is turned down so that boosts do not make loud music clip, in
    /// decibels (zero or less). Music keeps most of its energy in the low and middle bands, so the
    /// average boost is weighted that way; a share of the biggest boost is added, and the limiter
    /// catches the rest.
    public var autoLevel: Double {
        guard equalizerOn else { return 0 }
        let weights = [0.06, 0.14, 0.2, 0.2, 0.16, 0.11, 0.06, 0.04, 0.02, 0.01]
        let biggest = max(0, gains.max() ?? 0)
        var power = 0.0
        for band in 0..<Self.bandCount { power += weights[band] * pow(10, gains[band] / 10) }
        let average = max(0, 10 * log10(power))
        let down = 0.35 * biggest + 0.65 * average
        // The weights add up to one only to within rounding, so a flat curve is not "down by 6e-16".
        return down < 1e-9 ? 0 : -down
    }

    /// How much the equalizer changes a tone of `frequency`, in decibels (the auto level not
    /// included). It is worked out from the same filter maths the sound goes through.
    public func equalizerResponse(at frequency: Double, sampleRate: Double = 48_000) -> Double {
        guard equalizerOn else { return 0 }
        var total = 0.0
        for band in 0..<Self.bandCount where abs(gains[band]) >= 0.02 {
            let design = AudioEffectsProcessor.design(band: band, gainDB: gains[band], sampleRate: sampleRate)
            total += 20 * log10(max(design.magnitude(at: frequency, sampleRate: sampleRate), 1e-9))
        }
        return total
    }
}

/// Starting points for the equalizer.
public enum EQPreset: String, CaseIterable, Codable, Sendable {
    case flat, treble, vocal, rock, electronic, loudness, pop, acoustic

    public var gains: [Double] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .treble: return [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]
        case .vocal: return [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]
        case .rock: return [5, 4, 2, -1, -2, -1, 2, 4, 5, 5]
        case .electronic: return [5, 4, 1, 0, -2, 2, 1, 2, 4, 5]
        case .loudness: return [5, 3, 0, 0, -1, 0, 0, 1, 3, 4]
        case .pop: return [-1, 1, 3, 4, 3, 0, -1, -1, -2, -2]
        case .acoustic: return [4, 4, 3, 1, 2, 2, 3, 3, 3, 2]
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

/// One equalizer band as a state-variable filter in the "zero-delay feedback" (trapezoidal) form.
/// Unlike the usual biquad, its memory stays meaningful when its settings are changed while sound
/// is passing through, so moving a slider or switching preset does not click or ring.
struct EQBandDesign {
    var g: Double, k: Double
    var a1: Double, a2: Double, a3: Double
    var m0: Double, m1: Double, m2: Double

    /// How strongly the band changes a tone of `frequency`: the filter's own transfer function,
    /// evaluated where the digital filter sits (so it matches what is heard, not an idealised curve).
    func magnitude(at frequency: Double, sampleRate: Double) -> Double {
        let f = min(max(frequency, 1), sampleRate * 0.499)
        let w = tan(Double.pi * f / sampleRate) / g
        let dr = 1 - w * w
        let di = k * w
        let d2 = max(dr * dr + di * di, 1e-30)
        let invR = dr / d2
        let invI = -di / d2
        let hr = m0 + m1 * (-w * invI) + m2 * invR
        let hi = m1 * (w * invR) + m2 * invI
        return (hr * hr + hi * hi).squareRoot()
    }
}

/// Applies the effects to sound as it goes by. One of these is owned by whatever is listening to the
/// sound; `configure` may be called from any thread, `process` from the audio thread, and neither
/// waits for the other.
///
/// The chain is: auto level, pitch, ten filter bands, harmony, the character effects, the effects for films, the 8D rotation (with a small
/// room), reverb, bass boost, then a look-ahead limiter that keeps the result from ever passing full scale without the harsh
/// distortion of plain clipping.
public final class AudioEffectsProcessor {
    public let sampleRate: Double

    private let lock = NSLock()
    private var pending: Prepared?

    /// What the audio thread is told to head for, worked out away from it.
    private struct Prepared {
        var settings: AudioEffectSettings
        var gains: [Double]
        var preampDB: Double
    }

    private static let bands = AudioEffectSettings.bandCount
    private static let bellQ = 1.41
    private static let shelfQ = 0.707
    private static let ceiling = 0.99

    private var settings = AudioEffectSettings()

    // Filter storage, kept as plain memory so the audio thread does no bookkeeping.
    private let coef: UnsafeMutablePointer<Double>      // per band: a1 a2 a3 m0 m1 m2
    private let state: UnsafeMutablePointer<Double>     // per band: left ic1 ic2, right ic1 ic2
    private let gainNow: UnsafeMutablePointer<Double>
    private let gainGoal: UnsafeMutablePointer<Double>
    private let used: UnsafeMutablePointer<Bool>
    private var anyUsed = false

    /// Where the level is now and is going, in decibels; it eases, so it never jumps.
    private var preampNowDB = 0.0
    private var preampGoalDB = 0.0
    private var preampGain = 1.0
    /// How much of the 8D sound is mixed in, 0 to 1, moving towards 0 or 1 when it is switched.
    private var eightMix = 0.0

    // The volume match: how loud the sound is going in and (before the match) coming out, averaged
    // over a few seconds, and the gain that gives back what the effects took away.
    private var signature: [Bool] = []
    private var inPower = 0.0
    private var wetPower = 0.0
    private var wetPeak = 0.0
    private var heardFrames = 0
    private var matchNowDB = 0.0
    private var matchGoalDB = 0.0
    private var matchGain = 1.0
    private var matchDrop = 0.0
    private var matchRise = 0.0
    private static let matchMaxDB = 6.0
    private static let matchWarmSeconds = 2.0
    private static let matchAverageSeconds = 3.0
    /// How many decibels the volume match is giving back now (zero or more).
    public var matchDB: Double { matchNowDB }

    /// Frames between one small step of the controls and the next, and how far each step goes.
    private let chunk: Int
    private let ease: Double

    // 8D
    private var phase = 0.0
    private let delayMask = 255
    private let delayLine: UnsafeMutablePointer<Double>
    private var delayPos = 0
    private var shadow = 0.0
    private var reverb: Reverb

    // Reverb on its own
    private var hall: Reverb
    /// Lo-fi, muffled, the vocal remover and the widener.
    private let character: CharacterEffects
    private let bass: BassBoost
    /// Surround, clear voices and late night.
    private let movie: MovieEffects
    private let harmony: Harmonizer
    /// Lowers or raises the pitch, ahead of everything else.
    private let pitch: PitchShifter
    /// Lifts the quiet parts and adds the background sound, after everything else.
    private let blocker: NoiseBlocker
    /// How much of the hall is mixed in, 0 to 1, moving towards 0 or 1 when it is switched.
    private var hallMix = 0.0
    /// The reverb's wet sound is about a fifth to two fifths as loud as the dry one at its most
    /// gentle; this brings the fullest setting up to about the level of the music itself.
    private static let hallScale = 2.4

    // The look-ahead limiter
    private let limN: Int
    private let limDelay: UnsafeMutablePointer<Double>  // left, right for each of the last limN frames
    private let limNeed: UnsafeMutablePointer<Double>
    private let limHs: UnsafeMutablePointer<Double>
    private var limPos = 0
    private var limSum: Double
    private var limHold = 1.0
    private let limRelease: Double

    private var wasRunning = false

    // A short fade at the start, so taking over the sound does not begin with a jump.
    private var fadeTotal = 1
    private var fadeLeft = 0

    public init(sampleRate: Double) {
        let rate = min(max(sampleRate, 8_000), 192_000)
        let n = AudioEffectSettings.bandCount
        let block = max(16, Int(rate / 1_500))
        let look = max(8, Int(rate * 0.001))

        let coefMemory = UnsafeMutablePointer<Double>.allocate(capacity: n * 6)
        coefMemory.initialize(repeating: 0, count: n * 6)
        for band in 0..<n { Self.store(Self.design(band: band, gainDB: 0, sampleRate: rate), into: coefMemory + band * 6) }
        let stateMemory = UnsafeMutablePointer<Double>.allocate(capacity: n * 4)
        stateMemory.initialize(repeating: 0, count: n * 4)
        let nowMemory = UnsafeMutablePointer<Double>.allocate(capacity: n)
        nowMemory.initialize(repeating: 0, count: n)
        let goalMemory = UnsafeMutablePointer<Double>.allocate(capacity: n)
        goalMemory.initialize(repeating: 0, count: n)
        let usedMemory = UnsafeMutablePointer<Bool>.allocate(capacity: n)
        usedMemory.initialize(repeating: false, count: n)
        let delayMemory = UnsafeMutablePointer<Double>.allocate(capacity: 256)
        delayMemory.initialize(repeating: 0, count: 256)
        let limDelayMemory = UnsafeMutablePointer<Double>.allocate(capacity: look * 2)
        limDelayMemory.initialize(repeating: 0, count: look * 2)
        let limNeedMemory = UnsafeMutablePointer<Double>.allocate(capacity: look)
        limNeedMemory.initialize(repeating: 1, count: look)
        let limHsMemory = UnsafeMutablePointer<Double>.allocate(capacity: look)
        limHsMemory.initialize(repeating: 1, count: look)

        self.sampleRate = rate
        reverb = Reverb(sampleRate: rate)
        hall = Reverb(sampleRate: rate)
        let easing = 1 - exp(-(Double(block) / rate) / 0.008)
        character = CharacterEffects(sampleRate: rate, ease: easing)
        pitch = PitchShifter(sampleRate: rate, ease: easing)
        bass = BassBoost(sampleRate: rate, ease: easing)
        movie = MovieEffects(sampleRate: rate, ease: easing)
        harmony = Harmonizer(sampleRate: rate, ease: easing)
        blocker = NoiseBlocker(sampleRate: rate, ease: easing)
        chunk = block
        ease = easing
        matchRise = 1 - exp(-(Double(block) / rate) / 1.0)
        matchDrop = 1 - exp(-(Double(block) / rate) / 0.15)
        coef = coefMemory
        state = stateMemory
        gainNow = nowMemory
        gainGoal = goalMemory
        used = usedMemory
        delayLine = delayMemory
        limN = look
        limDelay = limDelayMemory
        limNeed = limNeedMemory
        limHs = limHsMemory
        limSum = Double(look)
        limRelease = 1 - exp(-1 / (0.08 * rate))
    }

    deinit {
        coef.deallocate()
        state.deallocate()
        gainNow.deallocate()
        gainGoal.deallocate()
        used.deallocate()
        delayLine.deallocate()
        limDelay.deallocate()
        limNeed.deallocate()
        limHs.deallocate()
    }

    /// How late the sound comes out while the effects are on (the limiter looks ahead), in frames.
    public var latencyFrames: Int { limN - 1 }

    /// Starts the sound from silence and brings it up over `seconds`.
    public func fadeIn(seconds: Double) {
        fadeTotal = max(1, Int(seconds * sampleRate))
        fadeLeft = fadeTotal
    }

    /// Changes the settings; takes effect within a moment, without a click.
    public func configure(_ new: AudioEffectSettings) {
        let value = new.clamped()
        let prepared = Prepared(
            settings: value,
            gains: value.equalizerOn ? value.gains : [Double](repeating: 0, count: Self.bands),
            preampDB: value.autoLevel
        )
        lock.lock()
        pending = prepared
        lock.unlock()
    }

    // MARK: Filter design

    /// The filter for one band at a gain: a low shelf for the first band, a high shelf for the
    /// last, a bell for the rest.
    static func design(band: Int, gainDB: Double, sampleRate: Double) -> EQBandDesign {
        let f0 = min(AudioEffectSettings.frequencies[band], sampleRate * 0.45)
        let A = pow(10, gainDB / 40)
        let t = tan(Double.pi * f0 / sampleRate)
        let g: Double, k: Double, m0: Double, m1: Double, m2: Double
        if band == 0 {
            g = t / A.squareRoot()
            k = 1 / shelfQ
            m0 = 1; m1 = k * (A - 1); m2 = A * A - 1
        } else if band == bands - 1 {
            g = t * A.squareRoot()
            k = 1 / shelfQ
            m0 = A * A; m1 = k * (1 - A) * A; m2 = 1 - A * A
        } else {
            g = t
            k = 1 / (bellQ * A)
            m0 = 1; m1 = k * (A * A - 1); m2 = 0
        }
        let a1 = 1 / (1 + g * (g + k))
        let a2 = g * a1
        let a3 = g * a2
        return EQBandDesign(g: g, k: k, a1: a1, a2: a2, a3: a3, m0: m0, m1: m1, m2: m2)
    }

    private static func store(_ d: EQBandDesign, into c: UnsafeMutablePointer<Double>) {
        c[0] = d.a1; c[1] = d.a2; c[2] = d.a3; c[3] = d.m0; c[4] = d.m1; c[5] = d.m2
    }

    // MARK: Processing

    /// Changes the sound in place. `data` holds `frames` frames of `channels` interleaved floats; the
    /// first two channels are treated as left and right, any others are left alone.
    public func process(_ data: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        guard channels >= 2, frames > 0 else { return }
        if lock.try() {
            if let next = pending {
                pending = nil
                if next.settings.onSignature != signature {
                    signature = next.settings.onSignature
                    restartMatch()
                }
                settings = next.settings
                hall.tune(size: next.settings.reverbSize)
                character.apply(next.settings)
                pitch.apply(next.settings)
                bass.apply(next.settings)
                movie.apply(next.settings)
                harmony.apply(next.settings)
                blocker.apply(next.settings)
                for band in 0..<Self.bands { gainGoal[band] = next.gains[band] }
                preampGoalDB = next.preampDB
            }
            lock.unlock()
        }
        var done = 0
        while done < frames {
            let count = min(chunk, frames - done)
            stepControls()
            character.step(chunk: count)
            pitch.step(chunk: count)
            if bass.isRunning { bass.step(chunk: count) }
            if movie.isRunning || movie.isLevelling { movie.step(chunk: count) }
            if harmony.isRunning { harmony.step(chunk: count) }
            blocker.step(chunk: count)
            let running = settings.isOn || anyUsed || eightMix > 0 || hallMix > 0 || preampNowDB != 0 || character.isRunning || pitch.isRunning || bass.isRunning || movie.isRunning || movie.isLevelling || harmony.isRunning || blocker.isRunning || matchNowDB != 0
            if running {
                if !wasRunning { clearLimiter() }
                render(data + done * channels, frames: count, channels: channels)
            }
            wasRunning = running
            done += count
        }
        // Keep the limiter's running total honest over a long time.
        var sum = 0.0
        for i in 0..<limN { sum += limHs[i] }
        limSum = sum
    }

    /// Starts the volume match from nothing: the give-back falls away at once and is learnt again,
    /// so what was learnt for one set of effects is never applied to another.
    private func restartMatch() {
        inPower = 0
        wetPower = 0
        wetPeak = 0
        heardFrames = 0
        matchGoalDB = 0
    }

    /// Moves the give-back a little towards its goal: up slowly, down quickly.
    private func stepMatch() {
        // Late night makes loud scenes quieter on purpose: nothing is given back for that.
        let goal = (settings.keepVolume && !settings.nightOn && heardFrames >= Int(Self.matchWarmSeconds * sampleRate)) ? matchGoalDB : 0
        if matchNowDB != goal {
            let gap = goal - matchNowDB
            let ease = gap > 0 ? matchRise : matchDrop
            matchNowDB = abs(gap) < 0.01 ? goal : matchNowDB + gap * ease
            matchGain = pow(10, matchNowDB / 20)
        }
    }

    /// Takes what one chunk of sound contributed to the averages, and works out the new goal.
    private func learn(frames: Int, inSquares: Double, wetSquares: Double, peak: Double) {
        guard frames > 0 else { return }
        let n = Double(frames * 2)
        let inNow = inSquares / n
        // Silence between songs says nothing about the effects: the goal stays where it was.
        guard inNow > 1e-7 else { return }
        let step = Double(frames) / sampleRate
        let keep = exp(-step / Self.matchAverageSeconds)
        if heardFrames == 0 {
            inPower = inNow
            wetPower = wetSquares / n
        } else {
            inPower = inPower * keep + inNow * (1 - keep)
            wetPower = wetPower * keep + (wetSquares / n) * (1 - keep)
        }
        // The loudest the sound has lately been, falling away over the same few seconds.
        wetPeak = max(peak, wetPeak * exp(-step / Self.matchAverageSeconds))
        heardFrames += frames
        guard wetPower > inPower * 1e-4, wetPeak > 1e-6 else {
            matchGoalDB = 0
            return
        }
        let lost = 10 * log10(inPower / wetPower)
        // What can be given back without the peaks reaching the ceiling.
        let room = 20 * log10(0.97 / wetPeak)
        matchGoalDB = max(0, min(lost, room, Self.matchMaxDB))
    }

    /// Forgets whatever the limiter held, so old sound is not played when the effects come on.
    private func clearLimiter() {
        for i in 0..<(limN * 2) { limDelay[i] = 0 }
        for i in 0..<limN { limNeed[i] = 1; limHs[i] = 1 }
        limSum = Double(limN)
        limHold = 1
        limPos = 0
    }

    /// Moves every control a little towards where it is meant to be.
    private func stepControls() {
        stepMatch()
        var changed = false
        for band in 0..<Self.bands {
            let goal = gainGoal[band]
            let now = gainNow[band]
            if now == goal { continue }
            let gap = goal - now
            let next = abs(gap) < 0.01 ? goal : now + gap * ease
            gainNow[band] = next
            Self.store(Self.design(band: band, gainDB: next, sampleRate: sampleRate), into: coef + band * 6)
            let on = abs(next) >= 0.02
            if !on && used[band] {
                for i in 0..<4 { state[band * 4 + i] = 0 }
            }
            used[band] = on
            changed = true
        }
        if changed {
            var any = false
            for band in 0..<Self.bands where used[band] { any = true }
            anyUsed = any
        }
        if preampNowDB != preampGoalDB {
            let gap = preampGoalDB - preampNowDB
            preampNowDB = abs(gap) < 0.01 ? preampGoalDB : preampNowDB + gap * ease
            preampGain = pow(10, preampNowDB / 20)
        }
        let mixGoal = settings.eightDOn ? 1.0 : 0.0
        if eightMix != mixGoal {
            let step = Double(chunk) / (0.06 * sampleRate)
            let gap = mixGoal - eightMix
            eightMix = abs(gap) <= step ? mixGoal : eightMix + (gap > 0 ? step : -step)
            if eightMix == 0 {
                shadow = 0
                reverb.clear()
            }
        }
        let hallGoal = settings.reverbOn ? 1.0 : 0.0
        if hallMix != hallGoal {
            let step = Double(chunk) / (0.06 * sampleRate)
            let gap = hallGoal - hallMix
            hallMix = abs(gap) <= step ? hallGoal : hallMix + (gap > 0 ? step : -step)
            if hallMix == 0 { hall.clear() }
        }
    }

    private func render(_ data: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        let depth = settings.eightDDepth
        let room = settings.eightDRoom
        let mix = eightMix
        let eight = mix > 0
        let step = 2 * Double.pi / (settings.eightDSeconds * sampleRate)
        let maxDelay = 0.00066 * sampleRate
        let shadowAlphaFront = 1 - exp(-2 * Double.pi * 14_000 / sampleRate)
        let shadowAlphaBehind = 1 - exp(-2 * Double.pi * 2_500 / sampleRate)
        let bandCount = Self.bands
        let preamp = preampGain
        let ceiling = Self.ceiling
        let hallGain = settings.reverbAmount * hallMix * Self.hallScale
        let characterOn = character.isRunning
        let pitchOn = pitch.isRunning
        let bassOn = bass.isRunning
        let harmonyOn = harmony.isRunning
        let movieOn = movie.isRunning
        let nightOn = movie.isLevelling
        let lifting = blocker.isLifting
        let soundOn = blocker.isPlayingSound
        let match = matchGain
        var inSquares = 0.0
        var wetSquares = 0.0
        var wetPeakNow = 0.0

        for frame in 0..<frames {
            let at = frame * channels
            let dryL = Double(data[at])
            let dryR = Double(data[at + 1])
            inSquares += dryL * dryL + dryR * dryR
            var l = dryL * preamp
            var r = dryR * preamp
            if pitchOn { pitch.process(&l, &r) }

            if anyUsed {
                for band in 0..<bandCount where used[band] {
                    let c = coef + band * 6
                    let s = state + band * 4
                    var v3 = l - s[1]
                    var v1 = c[0] * s[0] + c[1] * v3
                    var v2 = s[1] + c[1] * s[0] + c[2] * v3
                    s[0] = 2 * v1 - s[0]
                    s[1] = 2 * v2 - s[1]
                    l = c[3] * l + c[4] * v1 + c[5] * v2
                    v3 = r - s[3]
                    v1 = c[0] * s[2] + c[1] * v3
                    v2 = s[3] + c[1] * s[2] + c[2] * v3
                    s[2] = 2 * v1 - s[2]
                    s[3] = 2 * v2 - s[3]
                    r = c[3] * r + c[4] * v1 + c[5] * v2
                }
            }

            if harmonyOn { harmony.process(&l, &r) }
            if characterOn { character.process(&l, &r) }
            if movieOn { movie.process(&l, &r) }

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
                let source = shadow * (1 - 0.2 * behind * depth)

                delayLine[delayPos & delayMask] = source
                // The far ear hears it a moment later.
                let lateL = max(0, sine) * maxDelay
                let lateR = max(0, -sine) * maxDelay
                let heardL = Self.read(delayLine, delayPos, lateL, delayMask)
                let heardR = Self.read(delayLine, delayPos, lateR, delayMask)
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

            if hallGain > 0 {
                let wet = hall.process(Float((l + r) * 0.5))
                l += Double(wet.left) * hallGain
                r += Double(wet.right) * hallGain
            }

            if bassOn { bass.process(&l, &r) }
            if lifting { blocker.liftQuiet(&l, &r) }
            if nightOn { movie.even(&l, &r) }

            wetSquares += l * l + r * r
            wetPeakNow = max(wetPeakNow, abs(l), abs(r))
            l *= match
            r *= match
            // After the volume match, which is about the music and must not count this.
            if soundOn { blocker.addSound(&l, &r) }

            // The limiter looks ahead by about a millisecond: it works out how much each frame
            // needs to come down, holds the lowest need over the window, lets go slowly, and
            // spreads each change over the window, so the sound is turned down before a peak
            // arrives and never clipped.
            let peak = max(abs(l), abs(r))
            let need = peak > ceiling ? ceiling / peak : 1
            limNeed[limPos] = need
            var lowest = need
            for i in 0..<limN where limNeed[i] < lowest { lowest = limNeed[i] }
            let eased = min(lowest, limHold + (1 - limHold) * limRelease)
            limHold = eased
            limSum += eased - limHs[limPos]
            limHs[limPos] = eased
            let gain = limSum / Double(limN)
            let oldest = (limPos + 1) % limN
            var outL = limDelay[oldest * 2] * gain
            var outR = limDelay[oldest * 2 + 1] * gain
            limDelay[limPos * 2] = l
            limDelay[limPos * 2 + 1] = r
            limPos = oldest

            if fadeLeft > 0 {
                let progress = 1 - Double(fadeLeft) / Double(fadeTotal)
                let g = 0.5 - 0.5 * cos(Double.pi * progress)
                outL *= g
                outR *= g
                fadeLeft -= 1
            }

            data[at] = Float(Self.limit(outL))
            data[at + 1] = Float(Self.limit(outR))
        }
        learn(frames: frames, inSquares: inSquares, wetSquares: wetSquares, peak: wetPeakNow)
    }

    /// The sample `delay` samples ago, between two when it falls between.
    private static func read(_ line: UnsafeMutablePointer<Double>, _ position: Int, _ delay: Double, _ mask: Int) -> Double {
        let whole = Int(delay)
        let fraction = delay - Double(whole)
        let a = line[(position - whole) & mask]
        let b = line[(position - whole - 1) & mask]
        return a + (b - a) * fraction
    }

    /// The last line of defence, never louder than full scale: below 0.9 the sound is untouched,
    /// above it eases to a ceiling. The limiter in front means this is almost never reached.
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

        mutating func clear() {
            for i in buffer.indices { buffer[i] = 0 }
            store = 0
        }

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

        mutating func clear() {
            for i in buffer.indices { buffer[i] = 0 }
        }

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
    private var feedback: Float = 0.82
    private var damp: Float = 0.25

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

    /// How long it rings, 0 (a small room, half a second) to 1 (a long hall, about three seconds).
    mutating func tune(size: Double) {
        feedback = Float(0.70 + 0.26 * min(max(size, 0), 1))
    }

    /// Forgets everything it was ringing with, without allocating.
    mutating func clear() {
        for i in combsL.indices { combsL[i].clear(); combsR[i].clear() }
        for i in passL.indices { passL[i].clear(); passR[i].clear() }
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
