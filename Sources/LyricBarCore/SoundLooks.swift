// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// One-tap starting points that set several effects at once, for the sounds people ask for by
/// name. Each is only a set of ordinary settings, so after picking one every slider can still be
/// moved; the look stays marked only while the settings are exactly what it set.
///
/// None of them changes the speed of a song. "Dreamy" is the reverb-heavy, softened-top sound of
/// "slowed + reverb" tracks without the slowing, which a live sound cannot be given.
public enum SoundLook: String, CaseIterable, Sendable {
    case cinema, home, voices, night, games
    case bass, dreamy, live, party, concert, club, lofi, karaoke, eightD

    /// The ones for films, shows and games, and the ones for music.
    public static let forWatching: [SoundLook] = [.cinema, .home, .voices, .night, .games]
    public static let forMusic: [SoundLook] = allCases.filter { !forWatching.contains($0) }

    /// Every effect, set the way this look wants it (and the ones it does not use, off).
    public var settings: AudioEffectSettings {
        var s = AudioEffectSettings()
        switch self {
        case .cinema:
            s.surroundOn = true
            s.surroundAmount = 0.9
            s.voiceOn = true
            s.voiceAmount = 0.9
            s.bassOn = true
            s.bassAmount = 0.3
            s.reverbOn = true
            s.reverbAmount = 0.1
            s.reverbSize = 0.2
        case .home:
            s.surroundOn = true
            s.surroundAmount = 0.6
            s.voiceOn = true
            s.voiceAmount = 0.75
            s.bassOn = true
            s.bassAmount = 0.2
        case .voices:
            s.voiceOn = true
            s.voiceAmount = 1
            s.nightOn = true
            s.nightAmount = 0.35
            s.equalizerOn = true
            s.gains = [-8, -6, -3, 0, 0, 0, 0, 0, 0, 0]
        case .night:
            s.nightOn = true
            s.nightAmount = 0.75
            s.voiceOn = true
            s.voiceAmount = 0.8
            s.equalizerOn = true
            s.gains = [-6, -4, -2, 0, 0, 0, 0, 0, 0, 0]
        case .games:
            s.surroundOn = true
            s.surroundAmount = 0.8
            s.equalizerOn = true
            s.gains = [0, 0, -1, -2, -1, 0, 2, 4, 3, 1]
        case .live:
            s.surroundOn = true
            s.surroundAmount = 0.7
            s.bassOn = true
            s.bassAmount = 0.3
            s.reverbOn = true
            s.reverbAmount = 0.28
            s.reverbSize = 0.55
        case .party:
            s.bassOn = true
            s.bassAmount = 0.55
            s.equalizerOn = true
            s.gains = [0, 0, 1, 0, -1.5, -0.5, 0, 1.5, 2.5, 2]
            s.reverbOn = true
            s.reverbAmount = 0.14
            s.reverbSize = 0.3
        case .bass:
            s.bassOn = true
        case .dreamy:
            s.equalizerOn = true
            s.gains = [2, 1.5, 1, 0, 0, -0.5, -1.5, -3, -4.5, -6]
            s.reverbOn = true
            s.reverbAmount = 0.55
            s.reverbSize = 0.8
        case .club:
            s.equalizerOn = true
            s.gains = [7, 6, 3, 0, 0, 0, 0, 0, 0, 0]
            s.muffleOn = true
            s.muffleAmount = 0.7
        case .lofi:
            s.lofiOn = true
            s.lofiAmount = 0.65
            s.reverbOn = true
            s.reverbAmount = 0.18
            s.reverbSize = 0.2
        case .karaoke:
            s.vocalCutOn = true
            s.vocalCutAmount = 1
        case .concert:
            s.reverbOn = true
            s.reverbAmount = 0.4
            s.reverbSize = 0.9
            s.wideOn = true
            s.wideAmount = 0.5
        case .eightD:
            s.eightDOn = true
        }
        return s.clamped()
    }

    public func matches(_ other: AudioEffectSettings) -> Bool {
        // Whether the volume is kept steady is the person's own choice, not part of a look.
        var other = other.clamped()
        other.keepVolume = settings.keepVolume
        other.paused = false
        return other == settings
    }

    /// The look the settings are exactly at, if any.
    public static func matching(_ other: AudioEffectSettings) -> SoundLook? {
        allCases.first { $0.matches(other) }
    }
}
