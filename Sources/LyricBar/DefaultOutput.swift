// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import CoreAudio

/// Which output the Mac's music goes to. Apps play to the "default output device"; the "system output device"
/// (alerts and other sound effects) is a separate choice in System Settings that only usually matches it. Taking
/// the second made the sound effects, the sound bars and listening look at, and play to, a device the music
/// was not on whenever the two differed.
enum DefaultOutput {
    /// The device the music plays on (the system output device when the Mac names no default).
    static func device() -> AudioObjectID? {
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var device = AudioObjectID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
            if status == noErr, device != kAudioObjectUnknown { return device }
        }
        return nil
    }

    /// The property to watch for the music's output changing.
    static var watchedSelector: AudioObjectPropertySelector { kAudioHardwarePropertyDefaultOutputDevice }
}
