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
    case bass, dreamy, club, lofi, karaoke, concert, eightD

    /// Every effect, set the way this look wants it (and the ones it does not use, off).
    public var settings: AudioEffectSettings {
        var s = AudioEffectSettings()
        switch self {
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
